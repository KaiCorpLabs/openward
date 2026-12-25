//! A proxy between the client and a real server's SFTP that makes it do what
//! some servers do and the ones of the matrix do not: refuse to change
//! permissions, keep an answer back, take writes out of order.
//!
//! It works on whole packets: four bytes of length, the type and, in all but
//! the first of each side, the number of the request.

use std::collections::VecDeque;
use std::sync::Arc;
use std::time::Duration;

use openward_sftp::Remote;
use openward_ssh::client::Session;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::sync::{mpsc, oneshot};
use tokio::task::AbortHandle;

const VERSION: u8 = 2;
const WRITE: u8 = 6;
const LSTAT: u8 = 7;
const SETSTAT: u8 = 9;
const FSETSTAT: u8 = 10;
const REMOVE: u8 = 13;
const MKDIR: u8 = 14;
const RMDIR: u8 = 15;
const REALPATH: u8 = 16;
const RENAME: u8 = 18;
const STATUS: u8 = 101;
const NAME: u8 = 104;
const ATTRS: u8 = 105;

/// In the flags of a file's attributes: which come.
const HAS_SIZE: u32 = 1;
const HAS_OWNER: u32 = 2;
const HAS_MODE: u32 = 4;
const HAS_TIMES: u32 = 8;
const HAS_MORE: u32 = 0x8000_0000;

/// What becomes of the requests that change a file's attributes.
#[derive(Clone, Copy, Default)]
pub enum SetStat {
    #[default]
    Pass,
    /// Answered with this status, and nothing changes.
    Refuse(u32),
    /// Answered as done, and nothing changes.
    Ignore,
}

/// Keeps a request of type `kind` about `path` until it is let go.
pub struct Hold {
    pub kind: u8,
    pub path: String,
    pub entered: oneshot::Sender<()>,
    pub release: oneshot::Receiver<()>,
}

impl Hold {
    pub fn mkdir(path: String) -> (Self, oneshot::Receiver<()>, oneshot::Sender<()>) {
        Self::of(MKDIR, path)
    }

    pub fn lstat(path: String) -> (Self, oneshot::Receiver<()>, oneshot::Sender<()>) {
        Self::of(LSTAT, path)
    }

    /// The rename that would take `path` somewhere else.
    pub fn rename(path: String) -> (Self, oneshot::Receiver<()>, oneshot::Sender<()>) {
        Self::of(RENAME, path)
    }

    /// With it, what says that the request came and what lets it go.
    fn of(kind: u8, path: String) -> (Self, oneshot::Receiver<()>, oneshot::Sender<()>) {
        let (entered, came) = oneshot::channel();
        let (go, release) = oneshot::channel();
        let hold = Self {
            kind,
            path,
            entered,
            release,
        };
        (hold, came, go)
    }
}

#[derive(Default)]
pub struct Faults {
    pub setstat: SetStat,
    /// The first change of this path to this mode fails.
    pub fail_mode_once: Option<(String, u32)>,
    /// What the server says of its files comes without their permissions.
    pub hide_modes: bool,
    pub no_posix_rename: bool,
    /// Asked where an absolute path leads, it says that path: a link in it
    /// stays, which the protocol lets a server do.
    pub plain_realpath: bool,
    /// No folder can be deleted.
    pub refuse_rmdir: bool,
    /// The first folder made after one was deleted fails.
    pub fail_mkdir_after_rmdir: bool,
    /// What was moved out of its place to replace it cannot be deleted.
    pub keep_old: bool,
    /// Up to this many writes are kept and sent on last first; 0, none.
    pub reverse_writes: usize,
    /// The first write that covers this offset is lost: the server never
    /// sees it, and nobody answers.
    pub swallow_write_at: Option<u64>,
    pub hold: Option<Hold>,
}

/// SFTP through the proxy.
pub struct Faulty {
    pub remote: Arc<Remote>,
    tasks: Vec<AbortHandle>,
}

impl Faulty {
    /// Drops the stream, as a lost connection does.
    pub fn cut(&self) {
        for task in &self.tasks {
            task.abort();
        }
    }
}

pub async fn faulty(ssh: &Session, faults: Faults) -> Faulty {
    let stream = ssh.sftp().await.unwrap();
    let (client, proxy) = tokio::io::duplex(256 << 10);
    let (from_client, mut to_client) = tokio::io::split(proxy);
    let (from_server, to_server) = tokio::io::split(stream);
    // One task alone writes to the client: an answer of the proxy's never
    // lands inside one of the server's.
    let (answers, mut answered) = mpsc::channel::<Vec<u8>>(64);
    let (requests, requested) = mpsc::channel::<Vec<u8>>(64);
    let (hide_modes, no_posix_rename) = (faults.hide_modes, faults.no_posix_rename);
    let theirs = answers.clone();
    let tasks = vec![
        tokio::spawn(read_packets(from_client, requests)).abort_handle(),
        tokio::spawn(pass_on(requested, to_server, answers, faults)).abort_handle(),
        tokio::spawn(async move {
            let mut from_server = from_server;
            while let Some(mut packet) = read_packet(&mut from_server).await {
                if hide_modes {
                    packet = without_modes(packet);
                }
                if no_posix_rename && packet[0] == VERSION {
                    packet = without_extension(&packet, "posix-rename@openssh.com");
                }
                if theirs.send(packet).await.is_err() {
                    break;
                }
            }
        })
        .abort_handle(),
        tokio::spawn(async move {
            while let Some(packet) = answered.recv().await {
                if write_packet(&mut to_client, &packet).await.is_err() {
                    break;
                }
            }
        })
        .abort_handle(),
    ];
    Faulty {
        remote: Remote::open(client).await.unwrap(),
        tasks,
    }
}

async fn read_packet(from: &mut (impl AsyncRead + Unpin)) -> Option<Vec<u8>> {
    let len = from.read_u32().await.ok()?;
    let mut packet = vec![0; len as usize];
    from.read_exact(&mut packet).await.ok()?;
    Some(packet)
}

async fn write_packet(to: &mut (impl AsyncWrite + Unpin), packet: &[u8]) -> std::io::Result<()> {
    to.write_u32(packet.len() as u32).await?;
    to.write_all(packet).await?;
    to.flush().await
}

async fn read_packets(mut from: impl AsyncRead + Unpin, to: mpsc::Sender<Vec<u8>>) {
    while let Some(packet) = read_packet(&mut from).await {
        if to.send(packet).await.is_err() {
            break;
        }
    }
}

/// Takes the client's requests to the server, with the faults.
async fn pass_on(
    mut from: mpsc::Receiver<Vec<u8>>,
    mut to: impl AsyncWrite + Unpin,
    answers: mpsc::Sender<Vec<u8>>,
    mut faults: Faults,
) {
    // Writes kept to send on last first.
    let mut kept: VecDeque<Vec<u8>> = VecDeque::new();
    let mut deleted = false;
    loop {
        let next = if kept.is_empty() {
            from.recv().await
        } else {
            match tokio::time::timeout(Duration::from_millis(20), from.recv()).await {
                Ok(next) => next,
                // No more come: what is kept has waited enough.
                Err(_) => {
                    if flush(&mut kept, &mut to).await.is_err() {
                        return;
                    }
                    continue;
                }
            }
        };
        let Some(mut packet) = next else { break };
        let kind = packet[0];
        if faults.hold.as_ref().is_some_and(|hold| {
            hold.kind == kind && string(&packet, 5) == Some(hold.path.as_bytes())
        }) {
            let hold = faults.hold.take().unwrap();
            let _ = hold.entered.send(());
            let _ = hold.release.await;
        }
        let old = |path: &[u8]| path.ends_with(b".old");
        if faults.keep_old && kind == REMOVE && string(&packet, 5).is_some_and(old) {
            // A plain "failure".
            if answers.send(status(&packet, 4)).await.is_err() {
                return;
            }
            continue;
        }
        let refused = match kind {
            // "Permission denied", and a plain "failure".
            RMDIR if faults.refuse_rmdir => Some(3),
            MKDIR if deleted && std::mem::take(&mut faults.fail_mkdir_after_rmdir) => Some(4),
            _ => None,
        };
        if let Some(code) = refused {
            if answers.send(status(&packet, code)).await.is_err() {
                return;
            }
            continue;
        }
        let asked = || string(&packet, 5).filter(|path| path.starts_with(b"/"));
        if let (true, REALPATH, Some(path)) = (faults.plain_realpath, kind, asked()) {
            if answers.send(name(&packet, path)).await.is_err() {
                return;
            }
            continue;
        }
        deleted |= kind == RMDIR;
        if matches!(kind, SETSTAT | FSETSTAT) {
            let code = match faults.setstat {
                SetStat::Pass => None,
                SetStat::Refuse(code) => Some(code),
                SetStat::Ignore => Some(0),
            };
            if let Some(code) = code {
                if answers.send(status(&packet, code)).await.is_err() {
                    return;
                }
                continue;
            }
            if let Some((path, mode)) = &faults.fail_mode_once
                && string(&packet, 5) == Some(path.as_bytes())
                && mode_in(&packet, 9 + path.len()) == Some(*mode)
            {
                // Of a path that does not exist: the server refuses it.
                packet[8 + path.len()] = b'!';
                faults.fail_mode_once = None;
            }
        }
        if kind == WRITE {
            let (offset, len) = write_range(&packet);
            if (faults.swallow_write_at).is_some_and(|at| (offset..offset + len).contains(&at)) {
                faults.swallow_write_at = None;
                continue;
            }
            if faults.reverse_writes > 0 {
                kept.push_front(packet);
                if kept.len() >= faults.reverse_writes && flush(&mut kept, &mut to).await.is_err() {
                    return;
                }
                continue;
            }
        }
        if flush(&mut kept, &mut to).await.is_err() || write_packet(&mut to, &packet).await.is_err()
        {
            return;
        }
    }
    let _ = flush(&mut kept, &mut to).await;
}

async fn flush(
    kept: &mut VecDeque<Vec<u8>>,
    to: &mut (impl AsyncWrite + Unpin),
) -> std::io::Result<()> {
    while let Some(packet) = kept.pop_front() {
        write_packet(to, &packet).await?;
    }
    Ok(())
}

fn number(bytes: &[u8], at: usize) -> u32 {
    u32::from_be_bytes(bytes[at..at + 4].try_into().unwrap())
}

/// The text whose length is at `at`.
fn string(bytes: &[u8], at: usize) -> Option<&[u8]> {
    let len = u32::from_be_bytes(bytes.get(at..at + 4)?.try_into().unwrap()) as usize;
    bytes.get(at + 4..at + 4 + len)
}

/// The mode in the attributes at `at`.
fn mode_in(packet: &[u8], at: usize) -> Option<u32> {
    let flags = number(packet, at);
    let mut at = at + 4;
    for flag in [HAS_SIZE, HAS_OWNER] {
        if flags & flag != 0 {
            at += 8;
        }
    }
    (flags & HAS_MODE != 0).then(|| number(packet, at))
}

/// Where a write goes, and how much it has.
fn write_range(packet: &[u8]) -> (u64, u64) {
    let at = 9 + string(packet, 5).unwrap().len();
    let offset = u64::from_be_bytes(packet[at..at + 8].try_into().unwrap());
    (offset, u64::from(number(packet, at + 8)))
}

/// The answer to `request` with `code`, without a message.
fn status(request: &[u8], code: u32) -> Vec<u8> {
    let mut out = vec![STATUS];
    out.extend(&request[1..5]);
    out.extend(code.to_be_bytes());
    out.extend([0u8; 8]);
    out
}

/// The answer to `request` that names `path`, with nothing known of it.
fn name(request: &[u8], path: &[u8]) -> Vec<u8> {
    let mut out = vec![NAME];
    out.extend(&request[1..5]);
    out.extend(1u32.to_be_bytes());
    // The name, and the line `ls -l` would give.
    for _ in 0..2 {
        out.extend((path.len() as u32).to_be_bytes());
        out.extend(path);
    }
    out.extend(0u32.to_be_bytes());
    out
}

/// The first packet of a server without the extension `name`.
fn without_extension(packet: &[u8], name: &str) -> Vec<u8> {
    let mut out = packet[..5].to_vec();
    let mut at = 5;
    while let Some(key) = string(packet, at) {
        let start = at;
        at += 4 + key.len();
        at += 4 + string(packet, at).unwrap().len();
        if key != name.as_bytes() {
            out.extend(&packet[start..at]);
        }
    }
    out
}

fn without_modes(packet: Vec<u8>) -> Vec<u8> {
    let mut out = packet[..5].to_vec();
    match packet[0] {
        ATTRS => {
            copy_attributes(&packet, 5, &mut out);
        }
        NAME => {
            let count = number(&packet, 5);
            out.extend(count.to_be_bytes());
            let mut at = 9;
            for _ in 0..count {
                let start = at;
                // The name, and the line `ls -l` would give.
                for _ in 0..2 {
                    at += 4 + string(&packet, at).unwrap().len();
                }
                out.extend(&packet[start..at]);
                at = copy_attributes(&packet, at, &mut out);
            }
        }
        _ => return packet,
    }
    out
}

/// Copies the attributes at `at` without the mode; where they end.
fn copy_attributes(packet: &[u8], at: usize, out: &mut Vec<u8>) -> usize {
    let flags = number(packet, at);
    out.extend((flags & !HAS_MODE).to_be_bytes());
    let mut at = at + 4;
    for (flag, len) in [(HAS_SIZE, 8), (HAS_OWNER, 8), (HAS_MODE, 4), (HAS_TIMES, 8)] {
        if flags & flag != 0 {
            if flag != HAS_MODE {
                out.extend(&packet[at..at + len]);
            }
            at += len;
        }
    }
    if flags & HAS_MORE != 0 {
        let start = at;
        let pairs = number(packet, at);
        at += 4;
        for _ in 0..2 * pairs {
            at += 4 + string(packet, at).unwrap().len();
        }
        out.extend(&packet[start..at]);
    }
    at
}
