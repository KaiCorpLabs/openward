//! What a job copies: each thing chosen, and all it holds.

use std::collections::HashSet;
use std::path::Path;
use std::sync::Arc;

use super::names::namable;
use super::{ASKS_AT_ONCE, Direction, Item, OnConflict, Request, dest_exists};
use crate::entry::{Entry, Kind};
use crate::flight::in_order;
use crate::remote::Remote;
use crate::transfer_local::{LocalId, LocalRoot, LocalWalk};
use crate::{Error, Result};

/// Folders of a selection walked at once; each asks for several of what it
/// holds.
const WALKS_AT_ONCE: usize = 4;

#[derive(Default)]
pub(super) struct Expanded {
    /// Each source, with all it holds after it: folders before what is in
    /// them.
    pub(super) items: Vec<Item>,
    /// What cannot be copied, and why.
    pub(super) left_out: Vec<Error>,
    /// Files of folders that stay as they are, by the conflict choice: they
    /// are not among the items.
    pub(super) skipped: u32,
    /// It is one folder.
    pub(super) is_dir: bool,
    /// The sources here, as they were.
    pub(super) ids: Vec<(usize, LocalId)>,
}

/// What was found of one source: itself, what it holds, and what of it cannot
/// be copied.
struct Found {
    top: usize,
    items: Vec<Item>,
    left_out: Vec<Error>,
}

fn item(top: usize, rel: String, e: &Entry) -> Item {
    Item {
        top,
        rel,
        dir: e.kind == Kind::Dir,
        size: if e.kind == Kind::Dir { 0 } else { e.size },
        modified: e.modified,
        mode: e.mode,
    }
}

/// Everything `req` copies. What is wrong with one of several things chosen
/// leaves it out, and with the only one fails. `local` is what the job holds
/// here: the folder a download goes to, or the only source of an upload.
pub(super) async fn expand(
    remote: &Remote,
    req: &Arc<Request>,
    local: Option<&Arc<LocalRoot>>,
) -> Result<Expanded> {
    let mut all = Expanded::default();
    let found = match req.direction {
        Direction::Upload => {
            // A big folder takes a while to walk: off the runtime's threads,
            // which every connection shares.
            let (req, local) = (Arc::clone(req), local.cloned());
            let walked = tokio::task::spawn_blocking(move || walk_here(&req, local.as_deref()));
            let (found, left_out, ids) =
                walked.await.map_err(|e| Error::Other(e.to_string()))??;
            (all.left_out, all.ids) = (left_out, ids);
            found
        }
        Direction::Download => walk_there(remote, req, &mut all.left_out).await?,
    };
    all.is_dir = req.sources.len() == 1 && found.first().is_some_and(|f| f.items[0].dir);
    let stay = staying(remote, req, local.map(Arc::as_ref), &found).await?;
    for found in found {
        if stay.contains(&found.top) {
            all.skipped += found.items.iter().filter(|i| !i.dir).count() as u32;
        } else {
            all.items.extend(found.items);
            all.left_out.extend(found.left_out);
        }
    }
    Ok(all)
}

/// The folders that are already there, of those to be skipped whole.
async fn staying(
    remote: &Remote,
    req: &Request,
    local: Option<&LocalRoot>,
    found: &[Found],
) -> Result<HashSet<usize>> {
    let skipping: Vec<usize> = (found.iter())
        .filter(|f| f.items[0].dir && req.sources[f.top].on_conflict == OnConflict::Skip)
        .map(|f| f.top)
        .collect();
    let skipping = &skipping;
    let there = in_order(skipping.len(), ASKS_AT_ONCE, |k| async move {
        dest_exists(remote, req, &req.name(skipping[k]), local).await
    });
    let there = there.await?;
    Ok((skipping.iter().zip(there))
        .filter_map(|(&top, there)| there.then_some(top))
        .collect())
}

type Here = (Vec<Found>, Vec<Error>, Vec<(usize, LocalId)>);

fn walk_here(req: &Request, held: Option<&LocalRoot>) -> Result<Here> {
    let (mut all, mut left_out, mut ids) = (Vec::new(), Vec::new(), Vec::new());
    for (top, source) in req.sources.iter().enumerate() {
        let walk = |root: &LocalRoot| {
            let there = root.top()?;
            let below = (there.kind == Kind::Dir).then(|| root.walk()).transpose()?;
            Ok((root.id()?, there, below))
        };
        let walked = match held {
            Some(root) => walk(root),
            None => LocalRoot::source(Path::new(&source.path)).and_then(|root| walk(&root)),
        };
        let (id, there, below) = match walked {
            Ok(walked) => walked,
            Err(e) if req.sources.len() > 1 && e.is_of_one() => {
                left_out.push(e);
                continue;
            }
            Err(e) => return Err(e),
        };
        ids.push((top, id));
        let below = below.unwrap_or(LocalWalk {
            found: Vec::new(),
            left_out: Vec::new(),
        });
        let mut items = vec![item(top, String::new(), &there)];
        for (rel, e) in below.found {
            let rel = rel
                .components()
                .map(|c| c.as_os_str().to_string_lossy())
                .collect::<Vec<_>>()
                .join("/");
            items.push(item(top, rel, &e));
        }
        all.push(Found {
            top,
            items,
            left_out: below.left_out,
        });
    }
    Ok((all, left_out, ids))
}

async fn walk_there(
    remote: &Remote,
    req: &Request,
    left_out: &mut Vec<Error>,
) -> Result<Vec<Found>> {
    let sources = &req.sources;
    let mut leave_out = |e: Error| {
        if sources.len() == 1 || !e.is_of_one() {
            return Err(e);
        }
        left_out.push(e);
        Ok(())
    };
    let there = in_order(sources.len(), ASKS_AT_ONCE, |k| async move {
        let path = &sources[k].path;
        let there = remote.stat(path).await;
        let there = there.and_then(|e| e.ok_or_else(|| Error::NotFound(path.clone())));
        Ok(there.map_err(Error::of_listed))
    });
    let mut tops = Vec::new();
    for (top, there) in there.await?.into_iter().enumerate() {
        match there {
            Ok(there) => tops.push((top, there)),
            Err(e) => leave_out(e)?,
        }
    }
    let tops = &tops;
    let walked = in_order(tops.len(), WALKS_AT_ONCE, |k| async move {
        let (top, there) = &tops[k];
        if there.kind != Kind::Dir {
            return Ok(None);
        }
        // An error is looked at once all of them end: they close what they
        // opened.
        Ok(Some(remote.walk(&sources[*top].path).await))
    });
    let mut all = Vec::new();
    for (&(top, ref there), below) in tops.iter().zip(walked.await?) {
        let mut found = Found {
            top,
            items: vec![item(top, String::new(), there)],
            left_out: Vec::new(),
        };
        match below.transpose() {
            Ok(below) => {
                if let Some(below) = below {
                    found.left_out = below.left_out;
                    let path = &sources[top].path;
                    let below = namable(path, below.found, cfg!(windows), &mut found.left_out);
                    (found.items).extend(below.into_iter().map(|(rel, e)| item(top, rel, &e)));
                }
                all.push(found);
            }
            Err(e) => leave_out(e)?,
        }
    }
    Ok(all)
}
