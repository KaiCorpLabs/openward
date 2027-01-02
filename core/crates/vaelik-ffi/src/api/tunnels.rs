//! Saved tunnels as Dart sees them: what each is and how it stands.

use flutter_rust_bridge::frb;
use vaelik_app::library::{self, TunnelEdit};
use vaelik_app::vault::proto::ForwardKind;
use vaelik_app::{ListenScope, Refused, RefusedWhy, TunnelError, TunnelInfo, TunnelState};

use super::app::Vaelik;
use super::session::{FailureView, SessionEvent, failure_view};
use super::vault::VaultError;
use super::vault::id;
use crate::frb_generated::StreamSink;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TunnelKind {
    /// `-L`: a port here that reaches a service the server sees.
    Local,
    /// `-R`: a port on the server that reaches a service here.
    Remote,
    /// `-D`: a SOCKS5 proxy here; connections leave from the server.
    Dynamic,
}

/// Who a tunnel lets in, by the address it listens at.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TunnelScope {
    /// Only the machine that listens: this one, or the server for a remote
    /// tunnel.
    Loopback,
    /// All its addresses: anyone on its networks.
    Network,
    /// The one address in `listen_address`: whoever reaches it.
    Address,
}

/// What a tunnel is, to create or edit.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TunnelSpec {
    pub label: String,
    pub host_id: String,
    pub kind: TunnelKind,
    pub listen_port: u16,
    /// `None`: this machine only (loopback). `0.0.0.0`: the local network.
    /// An edit that does not change who it lets in keeps the one it had.
    pub listen_address: Option<String>,
    /// For local and remote ones.
    pub dest_host: Option<String>,
    pub dest_port: Option<u16>,
    pub autostart: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TunnelStateKind {
    Closed,
    Opening,
    Open,
    /// Its connection was lost, and it is trying to open again.
    Reconnecting,
    /// It opens again once something connects to its host: logging in takes
    /// an answer, that it does not ask for by itself.
    Waiting,
    Failed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TunnelErrorKind {
    /// The port is taken (or, on the server, not allowed).
    PortInUse,
    /// The system does not let it be used here.
    PortNotAllowed,
    BadAddress,
    /// No connection to the host: see `failure`.
    Connection,
    Lost,
    Other,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TunnelErrorView {
    pub kind: TunnelErrorKind,
    pub port: u16,
    /// The port was on the server.
    pub remote: bool,
    pub failure: Option<FailureView>,
    /// In English, for logs.
    pub message: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TunnelRefusalKind {
    /// The server does not allow going there, or so it says.
    NotAllowed,
    /// Nothing answered there.
    Unreachable,
    Other,
}

/// The last connection that did not get to where the tunnel leads.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TunnelRefusalView {
    pub kind: TunnelRefusalKind,
    /// `host:port`. To show, never to log.
    pub destination: String,
    pub at_ms: i64,
    /// How many, this one included.
    pub count: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TunnelView {
    pub id: String,
    pub rev: u64,
    pub spec: TunnelSpec,
    /// Who it lets in: the core's reading of `spec.listen_address`, which
    /// may well be an explicit `127.0.0.1`.
    pub scope: TunnelScope,
    pub host_label: String,
    /// It came from `~/.ssh/config`.
    pub imported: bool,
    pub state: TunnelStateKind,
    /// While open: where it listens and how many connections go through.
    pub port: u16,
    pub connections: u32,
    /// Until a connection gets through; for a dynamic one, while it is open.
    pub refused: Option<TunnelRefusalView>,
    /// While open: it listens here and no more files can be open. What comes
    /// waits until something closes, or is cut.
    pub out_of_files: bool,
    pub error: Option<TunnelErrorView>,
    /// The failure happened as its host connected.
    pub on_connect: bool,
}

fn kind_view(k: ForwardKind) -> TunnelKind {
    match k {
        ForwardKind::Local => TunnelKind::Local,
        ForwardKind::Remote => TunnelKind::Remote,
        ForwardKind::Dynamic => TunnelKind::Dynamic,
    }
}

fn scope_view(s: ListenScope) -> TunnelScope {
    match s {
        ListenScope::Loopback => TunnelScope::Loopback,
        ListenScope::Network => TunnelScope::Network,
        ListenScope::Address => TunnelScope::Address,
    }
}

impl TunnelSpec {
    fn of(edit: TunnelEdit) -> Self {
        Self {
            label: edit.label,
            host_id: edit.host.to_string(),
            kind: kind_view(edit.kind),
            listen_port: edit.listen_port,
            listen_address: edit.listen_address,
            dest_host: edit.dest_host,
            dest_port: edit.dest_port,
            autostart: edit.autostart,
        }
    }

    fn into_edit(self) -> anyhow::Result<TunnelEdit> {
        Ok(TunnelEdit {
            label: self.label,
            host: id(&self.host_id)?,
            kind: match self.kind {
                TunnelKind::Local => ForwardKind::Local,
                TunnelKind::Remote => ForwardKind::Remote,
                TunnelKind::Dynamic => ForwardKind::Dynamic,
            },
            listen_port: self.listen_port,
            listen_address: self.listen_address,
            dest_host: self.dest_host,
            dest_port: self.dest_port,
            autostart: self.autostart,
        })
    }
}

fn error_view(e: &TunnelError) -> TunnelErrorView {
    let mut v = TunnelErrorView {
        kind: TunnelErrorKind::Other,
        port: 0,
        remote: false,
        failure: None,
        message: e.to_string(),
    };
    match e {
        TunnelError::PortInUse { port, remote } => {
            v.kind = TunnelErrorKind::PortInUse;
            v.port = *port;
            v.remote = *remote;
        }
        TunnelError::PortNotAllowed { port } => {
            v.kind = TunnelErrorKind::PortNotAllowed;
            v.port = *port;
        }
        TunnelError::BadAddress(_) => v.kind = TunnelErrorKind::BadAddress,
        TunnelError::Connection(f) => {
            v.kind = TunnelErrorKind::Connection;
            v.failure = Some(failure_view(f.clone()));
        }
        TunnelError::Lost => v.kind = TunnelErrorKind::Lost,
        TunnelError::Other(_) => {}
    }
    v
}

fn refusal_view(r: &Refused) -> TunnelRefusalView {
    TunnelRefusalView {
        kind: match r.why {
            RefusedWhy::NotAllowed => TunnelRefusalKind::NotAllowed,
            RefusedWhy::Unreachable => TunnelRefusalKind::Unreachable,
            RefusedWhy::Other => TunnelRefusalKind::Other,
        },
        destination: r.destination.clone(),
        at_ms: r
            .at
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |d| d.as_millis() as i64),
        count: r.count,
    }
}

fn view(t: TunnelInfo) -> TunnelView {
    let refused = match &t.state {
        TunnelState::Open { refused, .. } => refused.as_ref().map(refusal_view),
        _ => None,
    };
    let out_of_files = matches!(
        &t.state,
        TunnelState::Open {
            out_of_files: true,
            ..
        }
    );
    let (state, port, connections, error, on_connect) = match &t.state {
        TunnelState::Closed => (TunnelStateKind::Closed, 0, 0, None, false),
        TunnelState::Opening => (TunnelStateKind::Opening, 0, 0, None, false),
        TunnelState::Open {
            port, connections, ..
        } => (TunnelStateKind::Open, *port, *connections, None, false),
        TunnelState::Reconnecting { waiting: false } => {
            (TunnelStateKind::Reconnecting, 0, 0, None, false)
        }
        TunnelState::Reconnecting { waiting: true } => {
            (TunnelStateKind::Waiting, 0, 0, None, false)
        }
        TunnelState::Failed { error, on_connect } => (
            TunnelStateKind::Failed,
            0,
            0,
            Some(error_view(error)),
            *on_connect,
        ),
    };
    TunnelView {
        id: t.id.to_string(),
        rev: t.rev,
        spec: TunnelSpec::of(TunnelEdit::of(&t.spec)),
        scope: scope_view(t.scope),
        host_label: t.host_label,
        imported: t.spec.source.is_some(),
        state,
        port,
        connections,
        refused,
        out_of_files,
        error,
        on_connect,
    }
}

impl Vaelik {
    /// Every saved tunnel with its state now, by name.
    /// An event each time a tunnel opens, closes or fails, or its
    /// connections change: ask [`Vaelik::tunnels`] then.
    pub fn watch_tunnels(&self, changes: StreamSink<bool>) {
        self.app.watch_tunnels(std::sync::Arc::new(move || {
            let _ = changes.add(true);
        }));
    }

    /// An event each time the vault changes, whoever changed it: read
    /// hosts, tunnels, identities, snippets and workspaces again then.
    pub fn watch_vault(&self, changes: StreamSink<bool>) {
        self.app.watch_vault(std::sync::Arc::new(move || {
            let _ = changes.add(true);
        }));
    }

    #[frb(sync)]
    pub fn tunnels(&self) -> Vec<TunnelView> {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            self.app.tunnels().into_iter().map(view).collect()
        })
        .unwrap_or_default()
    }

    pub fn create_tunnel(&self, spec: TunnelSpec) -> Result<String, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let edit = spec.into_edit()?;
            let tid = library::create_tunnel(&mut self.app.vault(), edit)?;
            Ok(tid.to_string())
        })?
    }

    /// Returns the new revision. Over one that changed since `rev`, `base`
    /// (the spec as it was read) does what it does in `update_host`. An open
    /// tunnel whose forward changed closes, to open again as it is now; a
    /// new name or "open on connect" leaves it open.
    pub fn update_tunnel(
        &self,
        id: String,
        rev: u64,
        spec: TunnelSpec,
        base: Option<TunnelSpec>,
    ) -> Result<u64, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let tid = super::vault::id(&id)?;
            let edit = spec.into_edit()?;
            let base = base.map(TunnelSpec::into_edit).transpose()?;
            Ok(self.app.update_tunnel(tid, rev, edit, base)?)
        })?
    }

    /// Opens a tunnel, connecting to its host if needed. The stream is that
    /// connection's events (questions, and `connected` once it listens). If
    /// it is cut later it opens again by itself, without a word here.
    pub fn open_tunnel(&self, id: String, events: StreamSink<SessionEvent>) {
        let gate = self.app.security().gate();
        super::security::connection(&gate, None, events, |sink| {
            self.app.open_tunnel(super::vault::id(&id)?, sink)?;
            Ok(())
        })
    }

    /// Closes it (and forgets an error it had).
    #[frb(sync)]
    pub fn close_tunnel(&self, id: String) -> Result<(), VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            self.app.close_tunnel(super::vault::id(&id)?);
            Ok(())
        })?
    }

    /// A free port here near `port`, to offer to a tunnel that cannot listen
    /// on that one at `listen_address`.
    #[frb(sync)]
    pub fn free_port_near(&self, listen_address: Option<String>, port: u16) -> Option<u16> {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            self.app.free_port_near(listen_address.as_deref(), port)
        })
        .unwrap_or_default()
    }

    /// What would keep a tunnel from listening there right now, if anything:
    /// to say it as it is written.
    pub fn listen_problem(
        &self,
        listen_address: Option<String>,
        port: u16,
    ) -> Option<TunnelErrorView> {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            let problem = self.app.listen_problem(listen_address.as_deref(), port);
            problem.as_ref().map(error_view)
        })
        .unwrap_or_default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use vaelik_app::vault::proto::ItemId;

    #[test]
    fn a_refused_connection_is_shown_as_it_was() {
        let refused = Refused {
            count: 3,
            why: RefusedWhy::NotAllowed,
            destination: "db.test:5432".into(),
            at: std::time::UNIX_EPOCH + std::time::Duration::from_millis(1_500),
        };
        assert_eq!(
            refusal_view(&refused),
            TunnelRefusalView {
                kind: TunnelRefusalKind::NotAllowed,
                destination: "db.test:5432".into(),
                at_ms: 1_500,
                count: 3,
            }
        );
    }

    #[test]
    fn a_port_that_is_not_allowed_is_not_one_in_use() {
        let v = error_view(&TunnelError::PortNotAllowed { port: 443 });
        assert_eq!(
            (v.kind, v.port, v.remote),
            (TunnelErrorKind::PortNotAllowed, 443, false)
        );
    }

    #[test]
    fn a_tunnel_goes_through_its_edit_and_back() {
        for kind in [TunnelKind::Local, TunnelKind::Remote, TunnelKind::Dynamic] {
            let spec = TunnelSpec {
                label: "Database".into(),
                host_id: ItemId::new().to_string(),
                kind,
                listen_port: 5433,
                listen_address: Some("0.0.0.0".into()),
                dest_host: Some("127.0.0.1".into()),
                dest_port: Some(5432),
                autostart: true,
            };
            let edit = spec.clone().into_edit().unwrap();
            assert_eq!(TunnelSpec::of(edit), spec);
        }
    }
}
