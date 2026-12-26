//! Where a job reaches the server.
//!
//! Queued copies go over a channel of their own of the same connection. On
//! the browser's, all that a copy has on its way (up to
//! [`MAX_WINDOW`](crate::pipe::MAX_WINDOW)) would be ahead of the next folder
//! that someone opens. Both share the line, so while someone browses the
//! copies have little on their way ([`Link::browsed`]). The channel is opened
//! with the first copy and closed a little after the last, so that a browser
//! that only looks costs the server nothing more; one that gives no other has
//! everything on the one there is.
//!
//! A link is of one server, as one person: what is left on it was asked about
//! what there was in that one, and goes on by itself when it has a connection
//! again. Whoever connects sees that it is to the same one, and takes another
//! link if it is not ([`Link::is_of`]).

use std::any::Any;
use std::pin::Pin;
use std::ptr;
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use tokio::sync::OnceCell;

use super::lock;
use crate::Result;
use crate::remote::Remote;

/// How long the copies wait for a channel of their own.
const OPENING: Duration = Duration::from_secs(10);

/// Opens another SFTP session on the connection of the one a link has.
pub type Opener =
    Arc<dyn Fn() -> Pin<Box<dyn Future<Output = Result<Arc<Remote>>> + Send>> + Send + Sync>;

/// Where a job reaches the server: the SFTP session of a connection, which
/// is replaced when the connection comes back.
pub struct Link {
    label: String,
    connection: Mutex<Option<Connection>>,
    /// Its server, and as whom, once it has reached it.
    server: OnceLock<String>,
    /// How many it has had.
    had: AtomicU64,
    /// Those that would make it again ([`Link::watch`]).
    watchers: AtomicUsize,
    /// When the last of its queued jobs started, by the queue's own count.
    pub(super) turn: AtomicU64,
}

struct Connection {
    /// Which one of the link's it is.
    nth: u64,
    /// The browser's session, for what someone waits for.
    remote: Arc<Remote>,
    /// Whatever must live as long as it (the SSH connection it runs on).
    keep: Option<Arc<dyn Any + Send + Sync>>,
    /// Without it, there is no other session than the browser's.
    open: Option<Opener>,
    /// The session of the queued copies, once there has been one: the
    /// browser's, if there was no opening another.
    copies: Arc<OnceCell<Arc<Remote>>>,
}

/// A session to run a job on, and which connection of its link it is of.
pub(super) type Session = (u64, Arc<Remote>);

impl Link {
    pub fn new(label: impl Into<String>) -> Arc<Self> {
        Arc::new(Self {
            label: label.into(),
            connection: Mutex::new(None),
            server: OnceLock::new(),
            had: AtomicU64::new(0),
            watchers: AtomicUsize::new(0),
            turn: AtomicU64::new(0),
        })
    }

    pub fn label(&self) -> &str {
        &self.label
    }

    /// Whether `server` is its own: the first one it is asked about. At the
    /// same address there may be another now. What tells them apart is up to
    /// whoever connects: whatever it says of one never says of another.
    pub fn is_of(&self, server: &str) -> bool {
        self.server.get_or_init(|| server.to_owned()) == server
    }

    /// Its own, as [`is_of`](Self::is_of) was told; `None` until it has one.
    pub fn server(&self) -> Option<&str> {
        self.server.get().map(String::as_str)
    }

    /// The browser's session.
    pub fn get(&self) -> Option<Arc<Remote>> {
        (lock(&self.connection).as_ref()).map(|c| Arc::clone(&c.remote))
    }

    /// Sets the session, for everything there is to do.
    pub fn set(&self, remote: Option<Arc<Remote>>) {
        *lock(&self.connection) = remote.map(|remote| Connection {
            nth: self.next(),
            remote,
            keep: None,
            open: None,
            copies: Arc::default(),
        });
    }

    /// Sets the browser's session and keeps `keep` (its connection) alive
    /// with it. `open` makes another on that connection, for the copies.
    pub fn set_kept(&self, remote: Arc<Remote>, keep: Arc<dyn Any + Send + Sync>, open: Opener) {
        let mut connection = lock(&self.connection);
        // Of two browsers on one connection, the copies need one channel.
        let copies = (connection.as_ref())
            .filter(|c| c.runs_on(&keep))
            .map(|c| Arc::clone(&c.copies))
            .unwrap_or_default();
        *connection = Some(Connection {
            nth: self.next(),
            remote,
            keep: Some(keep),
            open: Some(open),
            copies,
        });
    }

    fn next(&self) -> u64 {
        self.had.fetch_add(1, Ordering::Relaxed) + 1
    }

    /// Takes the session away if it is of the connection `keep`, which is
    /// gone. Another browser may have made a new one by now.
    pub fn unset(&self, keep: &Arc<dyn Any + Send + Sync>) {
        let mut connection = lock(&self.connection);
        if connection.as_ref().is_some_and(|c| c.runs_on(keep)) {
            *connection = None;
        }
    }

    /// The value keeping the current session alive, when it has this type.
    pub fn kept<T: Any + Send + Sync>(&self) -> Option<Arc<T>> {
        let keep = lock(&self.connection).as_ref()?.keep.clone()?;
        keep.downcast().ok()
    }

    /// Says, for as long as what it returns lives, that someone makes the
    /// connection again whenever it drops.
    pub fn watch(self: &Arc<Self>) -> Watch {
        self.watchers.fetch_add(1, Ordering::Relaxed);
        Watch(Arc::clone(self))
    }

    pub(super) fn is_watched(&self) -> bool {
        self.watchers.load(Ordering::Relaxed) > 0
    }

    /// Which connection it has now.
    pub(super) fn nth(&self) -> Option<u64> {
        lock(&self.connection).as_ref().map(|c| c.nth)
    }

    /// The browser's session, for a copy that someone waits for: on the other
    /// one it would be behind all that the queue has on its way.
    pub(super) fn for_now(&self) -> Option<Session> {
        (lock(&self.connection).as_ref()).map(|c| (c.nth, Arc::clone(&c.remote)))
    }

    /// Whether someone browses at `now` while a copy goes on `on`: how long a
    /// round trip takes then. On the browser's own, what the copy asks would
    /// count too.
    pub(super) fn browsed(&self, on: &Arc<Remote>, now: Instant) -> Option<Duration> {
        let connection = lock(&self.connection);
        let browser = &connection.as_ref()?.remote;
        if Arc::ptr_eq(browser, on) {
            return None;
        }
        browser.raw.in_use(now)
    }

    /// The session of the queued copies, opened if there is none yet. If it
    /// does not open (a server that lets one in only once, a connection that
    /// has all the channels it may), it is the browser's until the next
    /// connection.
    pub(super) async fn for_copies(&self) -> Option<Session> {
        let (nth, remote, open, copies) = {
            let connection = lock(&self.connection);
            let c = connection.as_ref()?;
            let remote = Arc::clone(&c.remote);
            (c.nth, remote, c.open.clone(), Arc::clone(&c.copies))
        };
        let Some(open) = open else {
            return Some((nth, remote));
        };
        let own = copies.get_or_init(|| async move {
            match tokio::time::timeout(OPENING, open()).await {
                Ok(Ok(own)) => own,
                Ok(Err(_)) | Err(_) => remote,
            }
        });
        Some((nth, Arc::clone(own.await)))
    }

    /// `remote` answers no more: if it is the one of the copies, the next of
    /// them opens another. Only that channel may have closed.
    pub(super) fn forget_copies(&self, remote: &Arc<Remote>) {
        if let Some(c) = &mut *lock(&self.connection)
            && c.copies.get().is_some_and(|own| Arc::ptr_eq(own, remote))
        {
            c.copies = Arc::default();
        }
    }

    /// No copy has been queued for a while: their channel closes once nobody
    /// holds it, and the next of them opens another. If there was none but the
    /// browser's, it is not asked for again.
    pub(super) fn copies_ended(&self) {
        if let Some(c) = &mut *lock(&self.connection)
            && (c.copies.get()).is_some_and(|own| !Arc::ptr_eq(own, &c.remote))
        {
            c.copies = Arc::default();
        }
    }
}

impl Connection {
    fn runs_on(&self, keep: &Arc<dyn Any + Send + Sync>) -> bool {
        (self.keep.as_ref()).is_some_and(|own| ptr::addr_eq(Arc::as_ptr(own), Arc::as_ptr(keep)))
    }
}

/// What [`Link::watch`] returns.
pub struct Watch(Arc<Link>);

impl Drop for Watch {
    fn drop(&mut self) {
        self.0.watchers.fetch_sub(1, Ordering::Relaxed);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Error;
    use crate::fake::Fake;

    async fn remote() -> Arc<Remote> {
        Fake::default().remote(Duration::from_secs(5)).await
    }

    /// Opens a session each time, counted, unless told not to.
    fn opener(opened: &Arc<AtomicUsize>, works: bool) -> Opener {
        let opened = Arc::clone(opened);
        Arc::new(move || {
            opened.fetch_add(1, Ordering::Relaxed);
            Box::pin(async move {
                if !works {
                    return Err(Error::Other("no more sessions".into()));
                }
                Ok(remote().await)
            })
        })
    }

    /// The copies leave room for whoever browses, and only then.
    #[tokio::test]
    async fn someone_browses_until_a_little_after_the_last_answer() {
        let (link, fake) = (Link::new("a"), Fake::default());
        let (browser, other) = (fake.remote(Duration::from_secs(5)).await, remote().await);
        let later = || Instant::now() + Duration::from_secs(60);
        assert_eq!(link.browsed(&other, Instant::now()), None);
        link.set(Some(Arc::clone(&browser)));
        assert!(link.browsed(&other, Instant::now()).is_some());
        assert_eq!(link.browsed(&other, later()), None, "long ago");
        assert_eq!(link.browsed(&browser, Instant::now()), None, "its own");
        // The server takes its time to answer.
        let answer = Arc::new(tokio::sync::Semaphore::new(0));
        fake.state().hold_open = Some(Arc::clone(&answer));
        let asked = tokio::spawn({
            let browser = Arc::clone(&browser);
            async move { browser.open_write("/x", true, None).await }
        });
        while fake.state().opens == 0 {
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
        assert!(link.browsed(&other, later()).is_some());
        answer.add_permits(1);
        asked.await.unwrap().unwrap().close("/x").await.unwrap();
        assert_eq!(link.browsed(&other, later()), None);
    }

    #[tokio::test]
    async fn the_copies_open_one_channel_for_them_all() {
        let link = Link::new("a");
        assert!(link.for_copies().await.is_none());
        let opened = Arc::new(AtomicUsize::new(0));
        let count = || opened.load(Ordering::Relaxed);
        let (browser, keep) = (remote().await, Arc::new(()) as Arc<dyn Any + Send + Sync>);
        let open = opener(&opened, true);
        link.set_kept(Arc::clone(&browser), Arc::clone(&keep), Arc::clone(&open));
        assert_eq!(count(), 0, "browsing opens none");
        let (one, two) = tokio::join!(link.for_copies(), link.for_copies());
        let ((_, one), (_, two)) = (one.unwrap(), two.unwrap());
        assert!(Arc::ptr_eq(&one, &two) && !Arc::ptr_eq(&one, &browser));
        assert!(Arc::ptr_eq(&link.for_now().unwrap().1, &browser));
        assert!(Arc::ptr_eq(&link.get().unwrap(), &browser));
        // Another browser on the same connection.
        link.set_kept(remote().await, Arc::clone(&keep), Arc::clone(&open));
        assert!(Arc::ptr_eq(&link.for_copies().await.unwrap().1, &one));
        assert_eq!(count(), 1);
        // One that closed is opened again, whoever says so and how often.
        link.forget_copies(&browser);
        assert!(Arc::ptr_eq(&link.for_copies().await.unwrap().1, &one));
        link.forget_copies(&one);
        let again = link.for_copies().await.unwrap().1;
        link.forget_copies(&one);
        assert!(Arc::ptr_eq(&link.for_copies().await.unwrap().1, &again));
        assert_eq!(count(), 2);
        // With nothing left to copy it closes, until there is.
        let closed = Arc::downgrade(&again);
        drop(again);
        link.copies_ended();
        assert!(closed.upgrade().is_none());
        link.for_copies().await.unwrap();
        assert_eq!(count(), 3);
        // Another connection has its own.
        let before = link.nth();
        link.set_kept(browser, Arc::new(0_u8), open);
        assert_ne!(link.nth(), before);
        link.for_copies().await.unwrap();
        assert_eq!(count(), 4);
        // Only what ran on the one that is gone goes with it.
        link.unset(&keep);
        assert_eq!(link.kept::<u8>().as_deref(), Some(&0));
        let keep = link.kept::<u8>().unwrap() as Arc<dyn Any + Send + Sync>;
        link.unset(&keep);
        assert!(link.get().is_none() && link.nth().is_none());
    }

    #[test]
    fn it_is_of_the_first_server_it_reaches() {
        let link = Link::new("a");
        assert_eq!(link.server(), None);
        assert!(link.is_of("one") && link.is_of("one"));
        assert!(!link.is_of("another") && link.is_of("one"));
        assert_eq!(link.server(), Some("one"));
    }

    #[tokio::test]
    async fn without_another_channel_the_copies_go_on_the_browsers() {
        let link = Link::new("a");
        let opened = Arc::new(AtomicUsize::new(0));
        let browser = remote().await;
        link.set_kept(Arc::clone(&browser), Arc::new(()), opener(&opened, false));
        for _ in 0..3 {
            assert!(Arc::ptr_eq(&link.for_copies().await.unwrap().1, &browser));
            link.copies_ended();
        }
        assert_eq!(opened.load(Ordering::Relaxed), 1, "asked once");
    }
}
