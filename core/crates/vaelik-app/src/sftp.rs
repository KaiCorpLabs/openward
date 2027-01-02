//! SFTP browsers. A browser goes over the connection of a terminal open to
//! the same host when there is one; otherwise it connects on its own,
//! asking what it needs like a terminal does, and comes back the same way
//! when the connection drops.
//!
//! Transfers are the app's, not the browser's: closing a browser leaves
//! them running, on the connection they had, which closes with the last of
//! them if nothing else uses it. If it drops, they go on once a browser has
//! made it again: the one that was open, or the next to the same host. Only
//! on the same server and as the same person: with the host edited meanwhile,
//! or another key on the server, they stay where they were, and the browser
//! takes another link.
//!
//! So a browser may be on another server from one moment to the next, before
//! whoever looks at it is told. What the user answers is about what was on
//! view, and says of which server that was ([`Sftp::on`]): it is done there or
//! not at all.

use std::any::Any;
use std::future::Future;
use std::sync::{Arc, Mutex, Weak};

use tokio::runtime::Handle;
use tokio::sync::Notify;
use tokio::task::JoinHandle;
use vaelik_sftp::{
    Batch, Conflict, Direction, Entry, Link, Opener, Remote, Request, Transfers, Watch, Work,
};
use vaelik_vault::proto::{ItemId, Protocol};

use crate::App;
use crate::alive::Timing;
use crate::connect::{self, Ctx, For, lock};
use crate::events::{Connected, Event, EventSink, Failure, Stage};
use crate::live::Live;
use crate::login::{NoRoom, Visit};
use crate::plan::{Plan, PlanError, ReuseProfile};
use crate::reconnect::{Ended, Reconnect, unplannable};
use crate::session::Target;
use vaelik_vault::Vault;

pub use vaelik_sftp::Error as SftpError;

pub struct Sftp {
    runtime: Handle,
    link: Mutex<Arc<Link>>,
    task: Mutex<Option<JoinHandle<()>>>,
    /// Someone wants the next try to connect now.
    hurry: Arc<Notify>,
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

    /// The link of `profile` for `server`: `link`, if it has not reached
    /// another one before.
    fn of_server(&self, profile: ReuseProfile, link: &Arc<Link>, server: &str) -> Arc<Link> {
        if link.is_of(server) {
            return Arc::clone(link);
        }
        let mut links = lock(&self.0);
        let known = (links.iter())
            .filter(|(theirs, _)| *theirs == profile)
            .filter_map(|(_, link)| link.upgrade())
            .find(|link| link.is_of(server));
        known.unwrap_or_else(|| Self::one_more(&mut links, profile, link.label(), server))
    }

    /// A link of its own for `server`, next to `link`: another browser is on
    /// that one, over a connection that is still up.
    fn beside(&self, profile: ReuseProfile, link: &Arc<Link>, server: &str) -> Arc<Link> {
        Self::one_more(&mut lock(&self.0), profile, link.label(), server)
    }

    fn one_more(
        links: &mut Vec<(ReuseProfile, Weak<Link>)>,
        profile: ReuseProfile,
        label: &str,
        server: &str,
    ) -> Arc<Link> {
        let link = Link::new(label);
        link.is_of(server);
        links.push((profile, Arc::downgrade(&link)));
        link
    }
}

/// Where an open browser, and the copies it asks for, reach the server.
pub(crate) struct Place {
    sftp: Weak<Sftp>,
    links: Arc<Links>,
    link: Arc<Link>,
    /// Until the browser gives up, or goes away and this with it.
    _watch: Watch,
}

impl Place {
    pub fn new(sftp: &Arc<Sftp>, links: Arc<Links>, link: Arc<Link>) -> Self {
        *lock(&sftp.link) = Arc::clone(&link);
        Self {
            sftp: Arc::downgrade(sftp),
            links,
            _watch: link.watch(),
            link,
        }
    }

    /// Leaves what was asked for on the link it had, for whoever goes back to
    /// that server.
    fn move_to(&mut self, link: Arc<Link>) {
        if Arc::ptr_eq(&link, &self.link) {
            return;
        }
        if let Some(sftp) = self.sftp.upgrade() {
            *lock(&sftp.link) = Arc::clone(&link);
        }
        self._watch = link.watch();
        self.link = link;
    }
}

impl Sftp {
    pub(crate) fn new(runtime: Handle) -> Arc<Self> {
        Arc::new(Self {
            runtime,
            link: Mutex::new(Link::new("")),
            task: Mutex::new(None),
            hurry: Arc::default(),
        })
    }

    /// Where its transfers reach the server.
    pub fn link(&self) -> Arc<Link> {
        Arc::clone(&lock(&self.link))
    }

    /// Which server it is on, and as whom; `None` until it has connected.
    pub fn server(&self) -> Option<String> {
        self.link().server().map(str::to_owned)
    }

    /// The server it is on now, whichever it is.
    pub fn site(&self) -> Site {
        Site {
            runtime: self.runtime.clone(),
            link: self.link(),
        }
    }

    /// `server`, if it is the one it is on: [`server`](Self::server) said so
    /// before, and it may be on another by now.
    pub fn on(&self, server: &str) -> Result<Site, SftpError> {
        let site = self.site();
        match site.link.server() {
            Some(its) if its == server => Ok(site),
            Some(_) => Err(SftpError::Elsewhere),
            // Which one it will be is not known.
            None => Err(SftpError::Lost),
        }
    }

    pub(crate) fn set_task(&self, task: JoinHandle<()>) {
        if let Some(old) = lock(&self.task).replace(task) {
            old.abort();
        }
    }

    /// Tries to connect again now, if it is waiting to.
    pub fn retry_now(&self) {
        self.hurry.notify_waiters();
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

/// One server, as one person: what is asked of it is asked there, wherever the
/// browser it came from goes meanwhile.
pub struct Site {
    runtime: Handle,
    link: Arc<Link>,
}

impl Site {
    pub(crate) fn link(&self) -> Arc<Link> {
        Arc::clone(&self.link)
    }

    fn remote(&self) -> Result<Arc<Remote>, SftpError> {
        self.link.get().ok_or(SftpError::Lost)
    }

    /// Runs `f` on the app's runtime, where SFTP lives, from any caller. What
    /// it is given keeps its connection, be the browser closed meanwhile.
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
            vaelik_sftp::conflicts(&r, direction, &sources, &dest_dir, &work).await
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
            let dir = vaelik_sftp::join(r.home(), ".ssh");
            if r.stat(&dir).await?.is_none() {
                r.mkdir(&dir).await?;
                r.chmod(&dir, 0o700, false).await?;
            }
            let path = vaelik_sftp::join(&dir, "authorized_keys");
            let existing = r.read_small(&path, 1 << 20).await?;
            let Some(bytes) = crate::keychain::with_authorized(existing.as_deref(), &line)
                .map_err(|e| SftpError::Other(e.to_string()))?
            else {
                return Ok(false);
            };
            let next = format!("{path}.vaelik");
            r.write_all(&next, &bytes, 0o600).await?;
            r.rename(&next, &path, true).await?;
            Ok(true)
        })
        .await
    }
}

/// What tells a server, and whoever is on it, from any other.
fn who_and_where(to: &Connected) -> String {
    format!("{:?}", (&to.user, &to.host, to.port, &to.fingerprint))
}

/// Connects `sftp`, which is at `place`, by `plan`, made with that access to
/// the vault, again after a drop (by what `plan_of` says then), until it gives
/// up or the browser goes away. Runs on the app's runtime.
pub(crate) fn start(
    sftp: &Arc<Sftp>,
    (mut plan, mut epoch): (Plan, u64),
    plan_of: impl Fn(&Vault) -> Result<Plan, Failure> + Send + Sync + 'static,
    mut place: Place,
    mut ctx: Ctx,
) {
    ctx.hurry = Arc::clone(&sftp.hurry);
    let task = sftp.runtime.spawn(async move {
        let mut reconnect = Reconnect::behind(false);
        let mut made = ctx.live.watch();
        loop {
            made.mark_unchanged();
            let (failure, connected) = session(&plan, &ctx, &mut place).await;
            let profile = plan.reuse_profile();
            let ended = Ended {
                failure,
                connected,
                epoch,
            };
            let wanted = || place.sftp.strong_count() > 0;
            // A terminal of the host got there: it goes over that one.
            let up = ctx.comes_up(&mut made, &plan, For::Session);
            match reconnect.next(&ctx, ended, wanted, &plan_of, up).await {
                Ok(next) => {
                    (plan, epoch) = next;
                    // The host may have been edited.
                    if plan.reuse_profile() != profile {
                        let label = plan.hops.last().map_or("", |hop| hop.label.as_str());
                        place.move_to(place.links.get(&plan, label, |live| {
                            connect::reusable_live(&plan, live, &ctx.vault, &ctx.security)
                        }));
                    }
                }
                Err(failure) => {
                    drop(place);
                    return ctx.sink.send(Event::Closed {
                        exit_code: None,
                        signal: None,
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
async fn session(plan: &Plan, ctx: &Ctx, place: &mut Place) -> (Option<Failure>, bool) {
    let sink = &ctx.sink;
    sink.send(Event::Route {
        hops: plan.hops.iter().map(|h| h.label.clone()).collect(),
    });
    let last = plan.hops.len() - 1;
    let label = plan.hops[last].label.clone();
    let mut round = 0;
    let (visit, remote) = loop {
        round += 1;
        let (live, new) = match connect::over(plan, ctx, For::Session).await {
            Ok(made) => made,
            Err(failure) => return (Some(failure), false),
        };
        if new {
            ctx.learn_systems(plan, &live);
            ctx.autostart(plan, &live);
        }
        let visit = Visit::new(plan, ctx, (live, new), round);
        ctx.stage(plan, last, Stage::OpeningSftp);
        match open(&visit, &label).await {
            Ok(Ok(remote)) => break (visit, remote),
            Ok(Err(failure)) => return (Some(failure), false),
            Err(NoRoom) => {}
        }
    };
    let live = visit.live();
    let keep: Arc<dyn Any + Send + Sync> = live.clone();
    let server = who_and_where(&live.connected);
    let profile = plan.reuse_profile();
    place.move_to((place.links).of_server(profile.clone(), &place.link, &server));
    let other = (place.link.kept::<Live>()).filter(|other| !Arc::ptr_eq(other, live));
    if other.is_some_and(|other| !other.is_closed()) {
        place.move_to(place.links.beside(profile, &place.link, &server));
    }
    let link = &place.link;
    link.set_kept(remote, Arc::clone(&keep), another(live));
    ctx.transfers.link_is_back(link);
    ctx.progress.connected(plan.hops[last].keepalive);
    sink.send(Event::Connected(visit.connected()));
    let watching = async {
        match Timing::from_keepalive(plan.hops[last].keepalive) {
            Some(t) => live.watch(None, t, |h| sink.send(Event::Health(h))).await,
            None => std::future::pending().await,
        }
    };
    // Closed under it (by the terminal's watcher, say), or not answering.
    let failure = tokio::select! {
        () = live.closed() => Failure::lost(label),
        silent = watching => {
            live.mark_lost();
            Failure::silent(label, silent)
        }
    };
    link.unset(&keep);
    (Some(failure), true)
}

/// Starts SFTP over the connection of `visit`.
async fn open(visit: &Visit, label: &str) -> Result<Result<Arc<Remote>, Failure>, NoRoom> {
    let (live, label) = (visit.live(), label.to_owned());
    let stream = match live.target().sftp().await {
        Ok(stream) => stream,
        Err(vaelik_ssh::Error::NoSftp) => {
            // Cut as it was asked, it says nothing of its SFTP. One that
            // does not answer to being asked has said that it has none.
            let cut = live.answers().await == Some(false);
            if cut && visit.was_hung_up() {
                return Err(NoRoom);
            }
            return Ok(Err(if cut {
                Failure::lost(label)
            } else {
                Failure::NoSftp { label }
            }));
        }
        Err(e) if visit.was_refused(&e) || visit.was_hung_up() => return Err(NoRoom),
        Err(e) => return Ok(Err(Failure::network(label, &e))),
    };
    match Remote::open(stream).await {
        Ok(remote) => Ok(Ok(remote)),
        // Cut in between: the next try may well get there.
        Err(_) if live.is_gone().await => {
            if visit.was_hung_up() {
                return Err(NoRoom);
            }
            Ok(Err(Failure::lost(label)))
        }
        Err(e) => Ok(Err(Failure::Other(format!("starting SFTP: {e}")))),
    }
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

impl App {
    /// A new SFTP browser, not connected yet.
    pub fn sftp(&self) -> Arc<Sftp> {
        Sftp::new(self.runtime.handle().clone())
    }

    /// Connects an SFTP browser to a saved host: over a terminal's
    /// connection to it if one is up, otherwise on its own. Events as for
    /// [`App::connect`]; `Connected` means it can browse.
    pub fn connect_sftp(
        &self,
        sftp: &Arc<Sftp>,
        host: ItemId,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        self.connect_sftp_to(sftp, Target::Host(host), sink)
    }

    /// As [`App::connect_sftp`], to an address that is not saved.
    pub fn connect_sftp_address(
        &self,
        sftp: &Arc<Sftp>,
        address: String,
        user: Option<String>,
        port: Option<u16>,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        let target = Target::Address {
            address,
            user,
            port,
            protocol: Protocol::Ssh,
        };
        self.connect_sftp_to(sftp, target, sink)
    }

    fn connect_sftp_to(
        &self,
        sftp: &Arc<Sftp>,
        target: Target,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        let gate = self.security.gate();
        let permission = gate.read()?;

        let plan = target.plan(&self.vault(), &self.local)?.ssh()?;
        let epoch = permission.epoch();
        drop(permission);
        let label = plan.hops.last().map_or("", |h| h.label.as_str());
        let link = self.links.get(&plan, label, |live| {
            connect::reusable_live(&plan, live, &self.vault, &self.security)
        });
        let (label, local) = (label.to_owned(), self.local.clone());
        let plan_of = move |vault: &Vault| {
            target
                .plan(vault, &local)
                .and_then(Plan::ssh)
                .map_err(|e| unplannable(e, target.host(), &label))
        };
        let place = Place::new(sftp, Arc::clone(&self.links), link);
        start(sftp, (plan, epoch), plan_of, place, self.ctx(&sink));
        Ok(())
    }

    /// The transfer queue, every browser's.
    pub fn transfers(&self) -> &Transfers {
        &self.transfers
    }

    /// Queues a copy from or to the server at `site`; it goes on if the browser
    /// closes, and on no other server.
    pub fn transfer(&self, site: &Site, request: Request) -> u64 {
        self.transfers.add(site.link(), request)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::local::Local;
    use crate::test_host::{cut, in_a_minute, polled, reach};
    use std::time::Duration;
    use vaelik_ssh::russh::{self, Channel, ChannelId, server};

    /// A server that begins an SFTP session, and knows nothing else of it.
    struct Server;

    impl server::Handler for Server {
        type Error = russh::Error;

        async fn auth_none(&mut self, _: &str) -> Result<server::Auth, Self::Error> {
            Ok(server::Auth::Accept)
        }

        async fn channel_open_session(
            &mut self,
            _: Channel<server::Msg>,
            reply: server::ChannelOpenHandle,
            _: &mut server::Session,
        ) -> Result<(), Self::Error> {
            reply.accept().await;
            Ok(())
        }

        async fn subsystem_request(
            &mut self,
            channel: ChannelId,
            _: &str,
            session: &mut server::Session,
        ) -> Result<(), Self::Error> {
            session.channel_success(channel)
        }

        /// Each request comes whole, as the client waits for its answer: its
        /// length, its type and, but for the first, its number.
        async fn data(
            &mut self,
            channel: ChannelId,
            asked: &[u8],
            session: &mut server::Session,
        ) -> Result<(), Self::Error> {
            let answer = if asked[4] == 1 {
                // Version 3, without extensions.
                vec![0, 0, 0, 5, 2, 0, 0, 0, 3]
            } else {
                // Not supported.
                let mut status = vec![0, 0, 0, 17, 101];
                status.extend_from_slice(&asked[5..9]);
                status.extend_from_slice(&[0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0]);
                status
            };
            session.data(channel, answer)
        }
    }

    /// Tells when the browser is connected.
    #[derive(Default)]
    struct Up(Notify);

    impl EventSink for Up {
        fn send(&self, event: Event) {
            if matches!(event, Event::Connected(_)) {
                self.0.notify_one();
            }
        }
    }

    async fn in_time<T>(wait: impl Future<Output = T>) -> T {
        tokio::time::timeout(Duration::from_secs(20), wait)
            .await
            .expect("it never came")
    }

    /// CX-132: an SFTP browser that nobody uses sleeps until its connection
    /// goes.
    #[test]
    fn an_idle_browser_sleeps_until_its_connection_goes() {
        let dir = tempfile::tempdir().unwrap();
        let local = Local {
            home: dir.path().into(),
            user: "fixture".into(),
            ssh_dir: dir.path().join("ssh"),
            system_ssh_dir: dir.path().join("system"),
            agent: None,
        };
        let app = crate::App::open_as(dir.path(), local).unwrap();
        // One thread: the time can be made to go by.
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        runtime.block_on(async {
            let (plan, server) = reach(app.local(), Server).await;
            let up = Arc::new(Up::default());
            let sink: Arc<dyn EventSink> = up.clone();
            let mut ctx = app.ctx(&sink);
            ctx.runtime = Handle::current();
            let sftp = Sftp::new(Handle::current());
            let mut place = Place::new(&sftp, Arc::default(), Link::new("web"));
            let (wakes, browsing) = polled(async move { session(&plan, &ctx, &mut place).await });
            let browsing = tokio::spawn(browsing);
            in_time(up.0.notified()).await;
            let woken = in_a_minute(&wakes).await;
            vaelik_measure::measured("CX-132", "idle SFTP browser for 60 s, wakeups", woken);
            assert_eq!(woken, 0);
            assert!(!browsing.is_finished());
            cut(server.await.unwrap()).await;
            let lost = Failure::lost("127.0.0.1".into());
            assert_eq!(in_time(browsing).await.unwrap(), (Some(lost), true));
        });
    }

    /// At one address there may be another server after a while: what was left
    /// on the first one waits for it.
    #[tokio::test]
    async fn a_link_is_of_one_server() {
        let links = Arc::new(Links::default());
        let sftp = Sftp::new(Handle::current());
        let profile = ReuseProfile::default;
        let mut place = Place::new(&sftp, Arc::clone(&links), Link::new("web"));
        let first = sftp.link();
        lock(&links.0).push((profile(), Arc::downgrade(&first)));
        let mut connects = |server: &str| {
            place.move_to((place.links).of_server(profile(), &place.link, server));
            assert!(Arc::ptr_eq(&place.link, &sftp.link()));
            sftp.link()
        };
        assert!(Arc::ptr_eq(&connects("one"), &first));
        assert!(Arc::ptr_eq(&connects("one"), &first));
        let second = connects("another");
        assert!(!Arc::ptr_eq(&second, &first));
        assert_eq!(second.label(), "web");
        assert!(Arc::ptr_eq(&connects("one"), &first), "it is back");
        assert!(Arc::ptr_eq(&connects("another"), &second));
        assert_eq!(lock(&links.0).len(), 2);
    }

    /// What was asked about one server is not done on another (enlaces-1..3),
    /// and is once the first is back (panel-1).
    #[tokio::test]
    async fn what_is_said_of_a_server_is_for_that_one() {
        let links = Arc::new(Links::default());
        let sftp = Sftp::new(Handle::current());
        let mut place = Place::new(&sftp, Arc::clone(&links), Link::new("web"));
        let first = sftp.link();
        lock(&links.0).push((ReuseProfile::default(), Arc::downgrade(&first)));
        let of = |server: &str| sftp.on(server).map(|site| site.link());
        assert_eq!(sftp.server(), None);
        assert_eq!(of("one").err(), Some(SftpError::Lost), "not known yet");
        let mut connects = |server: &str| {
            let profile = ReuseProfile::default();
            place.move_to((place.links).of_server(profile, &place.link, server));
        };
        connects("one");
        assert_eq!(sftp.server().as_deref(), Some("one"));
        assert!(Arc::ptr_eq(&of("one").unwrap(), &first));
        let before = sftp.site();
        connects("another");
        assert_eq!(of("one").err(), Some(SftpError::Elsewhere));
        assert!(!Arc::ptr_eq(&of("another").unwrap(), &first));
        assert!(Arc::ptr_eq(&before.link(), &first), "it stays there");
        connects("one");
        assert!(Arc::ptr_eq(&of("one").unwrap(), &first));
        assert_eq!(of("another").err(), Some(SftpError::Elsewhere));
    }

    #[test]
    fn a_server_is_told_by_its_key_its_place_and_who_goes_in() {
        let to = |user: &str, host: &str, port, key: &str| {
            who_and_where(&Connected {
                user: Some(user.into()),
                protocol: crate::events::Protocol::Ssh,
                mosh: false,
                agent_forward: false,
                host: host.into(),
                port,
                kex: String::new(),
                post_quantum: true,
                cipher: String::new(),
                host_key_algorithm: String::new(),
                fingerprint: key.into(),
                trust: crate::events::Trust::Known,
                hops: 1,
                connect_ms: 0.0,
                shared: false,
            })
        };
        let one = to("demo", "web", 22, "SHA256:x");
        assert_eq!(one, to("demo", "web", 22, "SHA256:x"));
        for other in [
            to("root", "web", 22, "SHA256:x"),
            to("demo", "db", 22, "SHA256:x"),
            to("demo", "web", 2222, "SHA256:x"),
            to("demo", "web", 22, "SHA256:y"),
        ] {
            assert_ne!(one, other);
        }
    }
}
