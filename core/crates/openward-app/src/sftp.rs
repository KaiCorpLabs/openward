//! SFTP browsers. A browser goes over the connection of a terminal open to
//! the same host when there is one; otherwise it connects on its own,
//! asking what it needs like a terminal does, and comes back the same way
//! when the connection drops.
//!
//! Transfers are the app's, not the browser's: closing a browser leaves
//! them running, on the connection they had. If it drops, they go on once a
//! browser has made it again: the one that was open, or the next to the same
//! host.

use std::any::Any;
use std::future::Future;
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;

use openward_sftp::{Batch, Conflict, Direction, Entry, Link, Opener, Remote, Work};
use openward_ssh::client::NoSftp;
use tokio::runtime::Handle;
use tokio::task::JoinHandle;

use crate::alive::{self, Timing};
use crate::connect::{self, Ctx, lock};
use crate::events::{Event, Failure, Stage};
use crate::live::Live;
use crate::plan::{Plan, ReuseProfile};
use crate::reconnect::{Ended, Reconnect};
use openward_vault::Vault;

pub use openward_sftp::Error as SftpError;

/// How often a browser checks that its connection is still there.
const WATCH: Duration = Duration::from_secs(1);

pub struct Sftp {
    runtime: Handle,
    link: Mutex<Arc<Link>>,
    task: Mutex<Option<JoinHandle<()>>>,
}

/// The links in use, by security profile: a browser opened again for the
/// same host and authority takes up the link its transfers were left on.
#[derive(Default)]
pub(crate) struct Links(Mutex<Vec<(ReuseProfile, Weak<Link>)>>);

impl Links {
    pub fn get(
        &self,
        plan: &Plan,
        label: &str,
        still_trusted: impl Fn(&Live) -> bool,
    ) -> Arc<Link> {
        let mut links = lock(&self.0);
        links.retain(|(_, weak)| weak.strong_count() > 0);
        let profile = plan.reuse_profile();
        if let Some(index) = links
            .iter()
            .position(|(candidate, _)| candidate == &profile)
        {
            if let Some(link) = links[index].1.upgrade() {
                match link.kept::<Live>() {
                    Some(live) if still_trusted(&live) => return link,
                    // It dropped, and what was left on it goes on once this
                    // browser connects: to the same server, as the same
                    // person and checking its key again, as the profile says.
                    Some(live) if live.is_closed() => {
                        link.unset(&(live as Arc<dyn Any + Send + Sync>));
                        return link;
                    }
                    // A connection for this profile is still being made.
                    None if link.get().is_none() => return link,
                    _ => {
                        links.remove(index);
                    }
                }
            } else {
                links.remove(index);
            }
        }
        let link = Link::new(label);
        links.push((profile, Arc::downgrade(&link)));
        link
    }
}

impl Sftp {
    pub(crate) fn new(runtime: Handle) -> Arc<Self> {
        Arc::new(Self {
            runtime,
            link: Mutex::new(Link::new("")),
            task: Mutex::new(None),
        })
    }

    /// Where its transfers reach the server.
    pub fn link(&self) -> Arc<Link> {
        Arc::clone(&lock(&self.link))
    }

    fn remote(&self) -> Result<Arc<Remote>, SftpError> {
        self.link().get().ok_or(SftpError::Lost)
    }

    /// Runs `f` on the app's runtime, where SFTP lives, from any caller.
    async fn on_remote<T, F, Fut>(&self, f: F) -> Result<T, SftpError>
    where
        F: FnOnce(Arc<Remote>) -> Fut,
        Fut: Future<Output = Result<T, SftpError>> + Send + 'static,
        T: Send + 'static,
    {
        let remote = self.remote()?;
        self.runtime
            .spawn(f(remote))
            .await
            .map_err(|e| SftpError::Other(e.to_string()))?
    }

    /// The folder the server starts in.
    pub async fn home(&self) -> Result<String, SftpError> {
        self.remote().map(|r| r.home().to_owned())
    }

    pub async fn realpath(&self, path: String) -> Result<String, SftpError> {
        self.on_remote(|r| async move { r.realpath(&path).await })
            .await
    }

    pub async fn list(&self, dir: String) -> Result<Vec<Entry>, SftpError> {
        self.on_remote(|r| async move { r.list(&dir).await }).await
    }

    /// [`list`](Self::list), handed to `give` as it comes, until it says that
    /// nobody wants more or `work` is cancelled.
    pub async fn list_batches(
        &self,
        dir: String,
        work: Arc<Work>,
        give: impl FnMut(Batch) -> bool + Send + 'static,
    ) -> Result<(), SftpError> {
        self.on_remote(|r| async move { r.list_batches(&dir, &work, give).await })
            .await
    }

    pub async fn stat(&self, path: String) -> Result<Option<Entry>, SftpError> {
        self.on_remote(|r| async move { r.stat(&path).await }).await
    }

    pub async fn mkdir(&self, path: String) -> Result<(), SftpError> {
        self.on_remote(|r| async move { r.mkdir(&path).await })
            .await
    }

    /// Never over something that exists.
    pub async fn rename(&self, from: String, to: String) -> Result<(), SftpError> {
        self.on_remote(|r| async move { r.rename(&from, &to, false).await.map(|_| ()) })
            .await
    }

    /// Files, links and folders with all they hold.
    pub async fn remove(&self, paths: Vec<String>) -> Result<(), SftpError> {
        self.remove_all(paths, Arc::default()).await
    }

    /// [`remove`](Self::remove), followed and stopped by `work`. Nothing else
    /// stops it: it goes on if whoever waits for it does not.
    pub async fn remove_all(&self, paths: Vec<String>, work: Arc<Work>) -> Result<(), SftpError> {
        self.on_remote(|r| async move { r.remove_all(&paths, &work).await })
            .await
    }

    /// Returns how many entries changed.
    pub async fn chmod(&self, path: String, mode: u32, recursive: bool) -> Result<u64, SftpError> {
        self.on_remote(|r| async move { r.chmod(&path, mode, recursive).await })
            .await
    }

    /// [`chmod`](Self::chmod), followed and stopped by `work`.
    pub async fn chmod_all(
        &self,
        path: String,
        mode: u32,
        recursive: bool,
        preserve_special: bool,
        work: Arc<Work>,
    ) -> Result<u64, SftpError> {
        self.on_remote(|r| async move {
            r.chmod_all(&path, mode, recursive, preserve_special, &work)
                .await
        })
        .await
    }

    pub async fn conflicts(
        &self,
        direction: Direction,
        sources: Vec<String>,
        dest_dir: String,
        work: Arc<Work>,
    ) -> Result<Vec<Conflict>, SftpError> {
        self.on_remote(|r| async move {
            openward_sftp::conflicts(&r, direction, &sources, &dest_dir, &work).await
        })
        .await
    }

    /// Puts a public key in the server's `~/.ssh/authorized_keys`, as
    /// `ssh-copy-id` does: `~/.ssh` made (700) if missing, the line added
    /// once, the file written whole and then put in place (600). False
    /// when the key was there already.
    pub async fn install_public_key(&self, line: String) -> Result<bool, SftpError> {
        let line =
            crate::keychain::authorized_line(&line).map_err(|e| SftpError::Other(e.to_string()))?;
        self.on_remote(|r| async move {
            let dir = openward_sftp::join(r.home(), ".ssh");
            if r.stat(&dir).await?.is_none() {
                r.mkdir(&dir).await?;
                r.chmod(&dir, 0o700, false).await?;
            }
            let path = openward_sftp::join(&dir, "authorized_keys");
            let existing = r.read_small(&path, 1 << 20).await?;
            let Some(bytes) = crate::keychain::with_authorized(existing.as_deref(), &line)
                .map_err(|e| SftpError::Other(e.to_string()))?
            else {
                return Ok(false);
            };
            let next = format!("{path}.openward");
            r.write_all(&next, &bytes, 0o600).await?;
            r.rename(&next, &path, true).await?;
            Ok(true)
        })
        .await
    }

    pub(crate) fn set_task(&self, task: JoinHandle<()>) {
        if let Some(old) = lock(&self.task).replace(task) {
            old.abort();
        }
    }

    /// Stops connecting or watching. Transfers on its link go on.
    pub fn close(&self) {
        if let Some(task) = lock(&self.task).take() {
            task.abort();
        }
    }
}

impl Drop for Sftp {
    fn drop(&mut self) {
        self.close();
    }
}

/// Connects `sftp` by `plan`, made with that access to the vault, again
/// after a drop (by what `plan_of` says then), until it gives up or the
/// browser goes away. Runs on the app's runtime.
pub(crate) fn start(
    sftp: &Arc<Sftp>,
    (mut plan, mut epoch): (Plan, u64),
    plan_of: impl Fn(&Vault) -> Result<Plan, Failure> + Send + Sync + 'static,
    link: Arc<Link>,
    ctx: Ctx,
) {
    *lock(&sftp.link) = Arc::clone(&link);
    let weak = Arc::downgrade(sftp);
    let task = sftp.runtime.spawn(async move {
        // Until it gives up, or the browser goes away and this with it.
        let watch = link.watch();
        let mut reconnect = Reconnect::new(false);
        loop {
            let (failure, connected) = session(&plan, &ctx, &link).await;
            let ended = Ended {
                failure,
                connected,
                epoch,
            };
            let again = reconnect.next(&ctx, ended, || weak.strong_count() > 0, &plan_of);
            match again.await {
                Ok(next) => (plan, epoch) = next,
                Err(failure) => {
                    drop(watch);
                    return ctx.sink.send(Event::Closed {
                        exit_code: None,
                        failure,
                    });
                }
            }
        }
    });
    sftp.set_task(task);
}

/// One connection: reused or made, SFTP started on it, then watched until
/// it drops. Returns why it ended and whether SFTP got going.
async fn session(plan: &Plan, ctx: &Ctx, link: &Arc<Link>) -> (Option<Failure>, bool) {
    let sink = &ctx.sink;
    sink.send(Event::Route {
        hops: plan.hops.iter().map(|h| h.label.clone()).collect(),
    });
    let live = match ctx.reusable(plan) {
        Some(live) => live,
        None => match connect::run(plan, ctx).await {
            Ok(sessions) => {
                let live = Live::new(plan, sessions, ctx.runtime.clone());
                ctx.live.add(&live);
                ctx.learn_systems(plan, &live);
                ctx.autostart(plan, &live).await;
                live
            }
            Err(failure) => return (Some(failure), false),
        },
    };
    let last = plan.hops.len() - 1;
    let label = plan.hops[last].label.clone();
    ctx.stage(plan, last, Stage::OpeningSftp);
    let stream = match live.target().sftp().await {
        Ok(stream) => stream,
        Err(e) if e.is::<NoSftp>() => return (Some(Failure::NoSftp { label }), false),
        Err(e) => {
            let failure = Failure::network(label, &e);
            return (Some(failure), false);
        }
    };
    let remote = match Remote::open(stream).await {
        Ok(remote) => remote,
        Err(e) => return (Some(Failure::Other(format!("starting SFTP: {e}"))), false),
    };
    let keep: Arc<dyn Any + Send + Sync> = live.clone();
    link.set_kept(remote, Arc::clone(&keep), another(&live));
    ctx.transfers.link_is_back(link);
    sink.send(Event::Connected(live.connected.clone()));
    // Closed under it (by the terminal's watcher, say), or not answering.
    let closed = async {
        while !live.is_closed() {
            tokio::time::sleep(WATCH).await;
        }
    };
    let watching = async {
        match Timing::from_keepalive(plan.hops[last].keepalive) {
            Some(t) => {
                alive::watch(
                    || live.target().ping(),
                    None,
                    t,
                    |h| sink.send(Event::Health(h)),
                )
                .await
            }
            None => std::future::pending().await,
        }
    };
    let failure = tokio::select! {
        () = closed => Failure::lost(label),
        silent = watching => {
            live.mark_lost();
            Failure::silent(label, silent)
        }
    };
    link.unset(&keep);
    (Some(failure), true)
}

/// Opens other SFTP sessions on `live`, for the copies.
fn another(live: &Arc<Live>) -> Opener {
    let live = Arc::clone(live);
    Arc::new(move || {
        let live = Arc::clone(&live);
        Box::pin(async move {
            let stream =
                (live.target().sftp().await).map_err(|e| SftpError::Other(e.to_string()))?;
            Remote::open(stream).await
        })
    })
}
