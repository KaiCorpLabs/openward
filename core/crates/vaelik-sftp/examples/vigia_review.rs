//! Optional, offline exercise for the macOS review copy. This example is
//! never linked into the distributed app. Only the parent receives a path
//! to a disposable identity and the public host key, via its private pipe.
//! No shell, forwarding, writes or access to real files over SSH/SFTP.
use russh_sftp::protocol::{
    Attrs, Data, File, FileAttributes, Handle, Name, OpenFlags, Status, StatusCode, Version,
};
use std::{
    collections::{HashMap, HashSet},
    io::{self, Read, Write},
    net::SocketAddr,
    path::PathBuf,
    sync::Arc,
    time::Duration,
};
use vaelik_ssh::russh::{
    self, Channel, ChannelId, Pty,
    keys::{Algorithm, PrivateKey, PublicKey, ssh_key::LineEnding},
    server::{self, Auth, Msg, Server as _, Session},
};

type R<T> = Result<T, russh::Error>;
type S<T> = Result<T, StatusCode>;
const USERS: [(&str, &str); 5] = [
    ("deploy", "atlas"),
    ("ana", "norte"),
    ("dev", "lumen"),
    ("ops", "brisa"),
    ("demo", "archivo"),
];
const WELCOME: &str = "\x1b[1;36mVaelik\x1b[0m · Laboratorio local · Respuestas simuladas\r\n\
     Prueba \x1b[1muptime\x1b[0m, ls, df -h, cat status.json o abre SFTP.";
const LIST: &str = "\x1b[1;34mreports/\x1b[0m    readme.txt    status.json";
const README: &str = "Vaelik · Vigía\nArchivo de muestra. Solo existe en este laboratorio local.\n";
const STATUS: &str = "{\n  \"status\": \"ok\",\n  \"latency_ms\": 12,\n  \"replicas\": 3\n}\n";
const SUMMARY: &str = "Resumen de la prueba\n3 servicios disponibles · 0 incidencias\n";

fn response(line: &[u8]) -> &'static str {
    match line {
        b"" | b"clear" => "",
        b"uptime" => "09:41:06 up 12 days, 4:31, 1 user, load average: 0.21, 0.18, 0.14",
        b"ls" | b"ls -la" => LIST,
        b"pwd" => "/srv/vaelik",
        b"df -h" => {
            "Filesystem   Size  Used  Avail  Use%  Mounted on\n/dev/vda1    120G   38G    82G   32%  /"
        }
        b"cat readme.txt" => README,
        b"cat status.json" => STATUS,
        _ => WELCOME,
    }
}

struct Lab(PublicKey);
struct Client {
    allowed: PublicKey,
    prompt: String,
    channels: HashMap<ChannelId, Channel<Msg>>,
    lines: HashMap<ChannelId, Vec<u8>>,
}
impl server::Server for Lab {
    type Handler = Client;
    fn new_client(&mut self, _: Option<SocketAddr>) -> Client {
        Client {
            allowed: self.0.clone(),
            prompt: String::new(),
            channels: HashMap::new(),
            lines: HashMap::new(),
        }
    }
}
impl server::Handler for Client {
    type Error = russh::Error;
    async fn auth_publickey(&mut self, user: &str, key: &PublicKey) -> R<Auth> {
        if key.key_data() == self.allowed.key_data()
            && let Some((login, host)) = USERS.into_iter().find(|(u, _)| *u == user)
        {
            self.prompt = format!("\x1b[1;36m{login}@{host}\x1b[0m \x1b[34m~\x1b[0m > ");
            return Ok(Auth::Accept);
        }
        Ok(Auth::reject())
    }
    async fn channel_open_session(
        &mut self,
        c: Channel<Msg>,
        reply: server::ChannelOpenHandle,
        _: &mut Session,
    ) -> R<()> {
        if self.channels.len() < 32 {
            self.channels.insert(c.id(), c);
            reply.accept().await;
        }
        Ok(())
    }
    async fn pty_request(
        &mut self,
        c: ChannelId,
        _: &str,
        _: u32,
        _: u32,
        _: u32,
        _: u32,
        _: &[(Pty, u32)],
        s: &mut Session,
    ) -> R<()> {
        s.channel_success(c)
    }
    async fn exec_request(&mut self, c: ChannelId, _: &[u8], s: &mut Session) -> R<()> {
        s.channel_failure(c)
    }
    async fn shell_request(&mut self, c: ChannelId, s: &mut Session) -> R<()> {
        if !self.channels.contains_key(&c) || self.prompt.is_empty() {
            return s.channel_failure(c);
        }
        self.lines.insert(c, Vec::new());
        s.channel_success(c)?;
        s.data(c, format!("{WELCOME}\r\n{}", self.prompt).into_bytes())
    }
    async fn data(&mut self, c: ChannelId, data: &[u8], s: &mut Session) -> R<()> {
        let Some(buf) = self.lines.get_mut(&c) else {
            return Ok(());
        };
        let mut out = String::new();
        for &b in data {
            match b {
                b'\r' | b'\n' => {
                    if buf == b"exit" {
                        s.exit_status_request(c, 0)?;
                        s.eof(c)?;
                        return s.close(c);
                    }
                    if buf == b"clear" {
                        out.push_str("\x1b[2J\x1b[H");
                    } else {
                        out.push_str("\r\n");
                        let reply = response(buf);
                        if !reply.is_empty() {
                            out.push_str(&reply.trim_end().replace('\n', "\r\n"));
                            out.push_str("\r\n");
                        }
                    }
                    buf.clear();
                    out.push_str(&self.prompt);
                }
                3 => {
                    buf.clear();
                    out.push_str("^C\r\n");
                    out.push_str(&self.prompt);
                }
                8 | 127 if buf.pop().is_some() => out.push_str("\x08 \x08"),
                32..=126 if buf.len() < 128 => {
                    buf.push(b);
                    out.push(char::from(b));
                }
                _ => {}
            }
            if out.len() > 65536 {
                return s.close(c);
            }
        }
        if !out.is_empty() {
            s.data(c, out.into_bytes())?;
        }
        Ok(())
    }
    async fn channel_close(&mut self, c: ChannelId, _: &mut Session) -> R<()> {
        self.lines.remove(&c);
        self.channels.remove(&c);
        Ok(())
    }
    async fn channel_eof(&mut self, c: ChannelId, s: &mut Session) -> R<()> {
        s.close(c)
    }
    async fn subsystem_request(&mut self, c: ChannelId, name: &str, s: &mut Session) -> R<()> {
        if name == "sftp"
            && !self.lines.contains_key(&c)
            && let Some(channel) = self.channels.remove(&c)
        {
            s.channel_success(c)?;
            tokio::spawn(russh_sftp::server::run(
                channel.into_stream(),
                Files::default(),
            ));
            Ok(())
        } else {
            s.channel_failure(c)
        }
    }
}

// Paths are names in this fixed tree, never paths on the computer.
#[derive(Default)]
struct Files {
    listed: HashSet<String>,
}
const ROOT: &str = "/srv/vaelik";
fn content(path: &str) -> S<&'static [u8]> {
    match path {
        "/srv/vaelik/readme.txt" => Ok(README.as_bytes()),
        "/srv/vaelik/status.json" => Ok(STATUS.as_bytes()),
        "/srv/vaelik/reports/summary.txt" => Ok(SUMMARY.as_bytes()),
        _ => Err(StatusCode::NoSuchFile),
    }
}
fn children(path: &str) -> S<&'static [&'static str]> {
    match path {
        "/" => Ok(&["srv"]),
        "/srv" => Ok(&["vaelik"]),
        ROOT => Ok(&["reports", "readme.txt", "status.json"]),
        "/srv/vaelik/reports" => Ok(&["summary.txt"]),
        _ => Err(StatusCode::NoSuchFile),
    }
}
fn attributes(path: &str) -> S<FileAttributes> {
    let dir = children(path).is_ok();
    Ok(FileAttributes {
        permissions: Some(if dir { 0o040555 } else { 0o100444 }),
        size: Some(if dir { 0 } else { content(path)?.len() as u64 }),
        mtime: Some(1798891200),
        atime: Some(1798891200),
        uid: Some(1000),
        gid: Some(1000),
        ..Default::default()
    })
}
impl russh_sftp::server::Handler for Files {
    type Error = StatusCode;
    fn unimplemented(&self) -> StatusCode {
        StatusCode::OpUnsupported
    }
    async fn init(&mut self, _: u32, _: HashMap<String, String>) -> S<Version> {
        Ok(Version::new())
    }
    async fn realpath(&mut self, id: u32, path: String) -> S<Name> {
        let path = match path.as_str() {
            "." | "" => ROOT,
            "/" => "/",
            p => p.trim_end_matches('/'),
        };
        attributes(path)?;
        Ok(Name {
            id,
            files: vec![File::dummy(path)],
        })
    }
    async fn stat(&mut self, id: u32, path: String) -> S<Attrs> {
        Ok(Attrs {
            id,
            attrs: attributes(&path)?,
        })
    }
    async fn lstat(&mut self, id: u32, path: String) -> S<Attrs> {
        self.stat(id, path).await
    }
    async fn fstat(&mut self, id: u32, path: String) -> S<Attrs> {
        self.stat(id, path).await
    }
    async fn opendir(&mut self, id: u32, path: String) -> S<Handle> {
        children(&path)?;
        Ok(Handle { id, handle: path })
    }
    async fn readdir(&mut self, id: u32, h: String) -> S<Name> {
        let names = children(&h)?;
        if !self.listed.insert(h.clone()) {
            return Err(StatusCode::Eof);
        }
        let mut files = vec![];
        for &name in names {
            let path = format!("{}/{name}", h.trim_end_matches('/'));
            files.push(File::new(name, attributes(&path)?));
        }
        Ok(Name { id, files })
    }
    async fn open(
        &mut self,
        id: u32,
        path: String,
        flags: OpenFlags,
        _: FileAttributes,
    ) -> S<Handle> {
        if flags.bits() != OpenFlags::READ.bits() {
            return Err(StatusCode::PermissionDenied);
        }
        content(&path)?;
        Ok(Handle { id, handle: path })
    }
    async fn read(&mut self, id: u32, h: String, offset: u64, len: u32) -> S<Data> {
        let body = content(&h)?;
        if offset >= body.len() as u64 {
            return Err(StatusCode::Eof);
        }
        let start = offset as usize;
        let end = body.len().min(start.saturating_add(len as usize));
        Ok(Data {
            id,
            data: body[start..end].to_vec(),
        })
    }
    async fn close(&mut self, id: u32, h: String) -> S<Status> {
        self.listed.remove(&h);
        Ok(Status {
            id,
            status_code: StatusCode::Ok,
            error_message: "OK".into(),
            language_tag: "en".into(),
        })
    }
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let root = PathBuf::from(std::env::var("VAELIK_REVIEW_ROOT")?);
    let tmp = root.join("tmp");
    if !root.is_absolute()
        || !root
            .file_name()
            .is_some_and(|n| n.to_string_lossy().starts_with("Vaelik-Vigia-"))
        || tmp != std::path::Path::new(&std::env::var("TMPDIR")?)
        || root.join("home") != std::path::Path::new(&std::env::var("HOME")?)
        || std::env::args().nth(1).as_deref() != Some("--review")
    {
        return Err("Only available from the review profile".into());
    }
    let host = PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519)?;
    let client = PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519)?;
    let mut identity = tempfile::Builder::new().prefix("vigia-").tempfile_in(tmp)?;
    identity.write_all(client.to_openssh(LineEnding::LF)?.as_bytes())?;
    identity.flush()?;

    // The lifetime is bound to the parent pipe. Also stop on crashes when
    // AppKit has no opportunity to send an application termination event.
    let (exit, closed) = tokio::sync::oneshot::channel();
    std::thread::spawn(move || {
        let _ = io::stdin().read(&mut [0]);
        let _ = exit.send(());
    });
    let listener = tokio::net::TcpListener::bind(("127.0.0.1", 0)).await?;
    println!(
        "{} {} {}",
        listener.local_addr()?.port(),
        identity
            .path()
            .file_name()
            .ok_or("missing path")?
            .to_string_lossy(),
        host.public_key().to_openssh()?
    );
    io::stdout().flush()?;
    let config = server::Config {
        keys: vec![host],
        inactivity_timeout: Some(Duration::from_secs(600)),
        ..Default::default()
    };
    let mut lab = Lab(client.public_key().clone());
    tokio::select! {
        _ = closed => {},
        result = lab.run_on_socket(Arc::new(config), &listener) => result?,
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use russh_sftp::server::Handler;

    #[tokio::test]
    async fn read_only_fixture() {
        let mut files = Files::default();
        let listing = files.readdir(1, ROOT.into()).await.unwrap();
        assert_eq!(listing.files.len(), 3);
        let path = "/srv/vaelik/status.json";
        assert!(
            files
                .open(2, path.into(), OpenFlags::WRITE, FileAttributes::default())
                .await
                .is_err()
        );
        assert!(files.readdir(3, "/etc".into()).await.is_err());
        assert!(files.read(4, "../readme.txt".into(), 0, 256).await.is_err());
        let result = files.read(5, path.into(), 0, u32::MAX).await.unwrap();
        assert_eq!(result.data, STATUS.as_bytes());
        assert!(files.read(6, path.into(), u64::MAX, 10).await.is_err());
        assert_eq!(response(b"cat status.json"), STATUS);
        assert_eq!(response(b"unknown"), WELCOME);
    }
}
