//! SSH for Vaelik on `russh` (ADR-003): a generic transport (TCP,
//! ProxyCommand, or a `direct-tcpip` channel of another session, so jumps
//! and proxies compose), authentication, host trust decided in the core, and
//! forwarding. Validated against real servers in spike S2
//! (`spikes/s2-ssh/sshprobe`, run in CI).

mod agent;
pub mod client;
mod error;
pub mod forward;
pub mod keyfile;
pub mod known_hosts;
mod net;
pub mod proxy;
#[cfg(feature = "test-auth")]
pub mod totp;

pub use error::Error;

/// The `russh` version these pieces are built on, for callers that need its
/// channel types.
pub use russh;
