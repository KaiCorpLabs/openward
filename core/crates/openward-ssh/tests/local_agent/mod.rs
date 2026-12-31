//! Where a local agent is, as this system has it: a Unix socket, or a named
//! pipe on Windows.

use std::io::Result;
use std::path::{Path, PathBuf};

#[cfg(windows)]
use tokio::net::windows::named_pipe::{NamedPipeServer, ServerOptions};

#[cfg(unix)]
pub type Stream = tokio::net::UnixStream;
#[cfg(windows)]
pub type Stream = NamedPipeServer;

/// One that no other test has. `dir` keeps it.
pub fn place(dir: &tempfile::TempDir) -> PathBuf {
    if cfg!(windows) {
        // Pipes are not on the disk: only the name is the folder's.
        let name = dir.path().file_name().unwrap().to_string_lossy();
        PathBuf::from(format!(r"\\.\pipe\openward-test-{name}"))
    } else {
        dir.path().join("agent.sock")
    }
}

#[cfg(unix)]
pub struct Listener(tokio::net::UnixListener);

#[cfg(unix)]
impl Listener {
    pub fn bind(place: &Path) -> Result<Self> {
        tokio::net::UnixListener::bind(place).map(Self)
    }

    pub async fn accept(&mut self) -> Result<Stream> {
        Ok(self.0.accept().await?.0)
    }
}

/// Whoever comes in takes the pipe, and the next one needs another.
#[cfg(windows)]
pub struct Listener {
    place: PathBuf,
    next: NamedPipeServer,
}

#[cfg(windows)]
impl Listener {
    pub fn bind(place: &Path) -> Result<Self> {
        Ok(Self {
            place: place.to_owned(),
            next: ServerOptions::new()
                .first_pipe_instance(true)
                .create(place)?,
        })
    }

    pub async fn accept(&mut self) -> Result<Stream> {
        self.next.connect().await?;
        let next = ServerOptions::new().create(&self.place)?;
        Ok(std::mem::replace(&mut self.next, next))
    }
}
