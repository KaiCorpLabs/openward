//! What is already where a copy goes, to ask about before it starts.

use std::path::Path;

use super::names::local_join;
use super::{ASKS_AT_ONCE, Direction};
use crate::entry::Entry;
use crate::flight::in_order;
use crate::remote::Remote;
use crate::transfer_local::LocalRoot;
use crate::work::Work;
use crate::{Error, Result, join, local};

/// A name the copy would take that the destination already has.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Conflict {
    pub source: String,
    /// What is copied.
    pub ours: Entry,
    /// What is there now.
    pub theirs: Entry,
}

/// Which of `sources` already exist in `dest_dir`, for the UI to ask about
/// before queueing them. Each is asked for by its name, and not looked for in
/// a listing: whether two names are the same is for whoever has them to say.
/// Cancelled, or without all the answers, it fails: that nothing was found
/// then does not mean that nothing is there.
pub async fn conflicts(
    remote: &Remote,
    direction: Direction,
    sources: &[String],
    dest_dir: &str,
    work: &Work,
) -> Result<Vec<Conflict>> {
    work.found(sources.len());
    let found = match direction {
        Direction::Upload => {
            // Off the runtime's threads: a slow disk may take a while.
            let paths = sources.to_vec();
            let ours = tokio::task::spawn_blocking(move || {
                (paths.iter().map(|path| local::stat(Path::new(path)))).collect::<Result<Vec<_>>>()
            });
            let ours = ours.await.map_err(|e| Error::Other(e.to_string()))??;
            let ours = &ours;
            in_order(sources.len(), ASKS_AT_ONCE, |k| async move {
                work.check()?;
                let theirs = match &ours[k] {
                    Some(ours) => remote.stat(&join(dest_dir, &ours.name)).await?,
                    None => None,
                };
                work.did(1);
                Ok(ours[k].clone().zip(theirs))
            })
            .await?
        }
        Direction::Download => {
            let root = &LocalRoot::destination(Path::new(dest_dir))?;
            in_order(sources.len(), ASKS_AT_ONCE, |k| async move {
                work.check()?;
                let ours = remote.stat(&sources[k]).await?;
                // A name that cannot be here is in nobody's way.
                let there = local_join(Path::new(""), crate::file_name(&sources[k]));
                let theirs = there.map_or(Ok(None), |there| root.lstat(&there))?;
                work.did(1);
                Ok(ours.zip(theirs))
            })
            .await?
        }
    };
    work.check()?;
    Ok((sources.iter().zip(found))
        .filter_map(|(source, found)| {
            found.map(|(ours, theirs)| Conflict {
                source: source.clone(),
                ours,
                theirs,
            })
        })
        .collect())
}
