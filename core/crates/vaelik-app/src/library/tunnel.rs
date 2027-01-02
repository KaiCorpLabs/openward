//! Tunnels: creating and editing.

use vaelik_vault::proto::{Data, ForwardKind, ItemId, PortForward};
use vaelik_vault::{Result, Vault};

use crate::App;

/// What an editor says of a tunnel.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TunnelEdit {
    pub label: String,
    pub host: ItemId,
    pub kind: ForwardKind,
    pub listen_port: u16,
    pub listen_address: Option<String>,
    /// For local and remote ones.
    pub dest_host: Option<String>,
    pub dest_port: Option<u16>,
    /// Whether it does open on connect ([`PortForward::autostarts`]);
    /// saving it is the user's word for an imported one.
    pub autostart: bool,
}

impl TunnelEdit {
    pub fn of(f: &PortForward) -> Self {
        Self {
            label: f.label.clone(),
            host: f.host,
            kind: f.kind,
            listen_port: f.listen_port,
            listen_address: f.listen_address.clone(),
            dest_host: f.dest_host.clone(),
            dest_port: f.dest_port,
            autostart: f.autostarts(),
        }
    }

    fn apply(self, f: &mut PortForward) {
        let dynamic = self.kind == ForwardKind::Dynamic;
        f.label = self.label.trim().to_owned();
        f.host = self.host;
        f.kind = self.kind;
        f.listen_port = self.listen_port;
        f.listen_address = self.listen_address.filter(|a| !a.trim().is_empty());
        f.dest_host = self.dest_host.filter(|h| !dynamic && !h.trim().is_empty());
        f.dest_port = self.dest_port.filter(|_| !dynamic);
        f.set_autostart(self.autostart);
    }
}

/// Whether both forward the same, whatever their names and when they open.
fn same_forward(a: &PortForward, b: &PortForward) -> bool {
    a.host == b.host
        && a.kind == b.kind
        && a.listen_port == b.listen_port
        && a.listen_address == b.listen_address
        && a.dest_host == b.dest_host
        && a.dest_port == b.dest_port
}

pub fn create_tunnel(vault: &mut Vault, edit: TunnelEdit) -> Result<ItemId> {
    let mut f = PortForward {
        label: String::new(),
        host: edit.host,
        kind: edit.kind,
        listen_port: 0,
        listen_address: None,
        dest_host: None,
        dest_port: None,
        autostart: false,
        source: None,
        imported: None,
        extra: Default::default(),
    };
    edit.apply(&mut f);
    vault.create(Data::PortForward(f))
}

impl App {
    /// Saves `edit` over tunnel `id` as read at `rev`, and returns its new
    /// revision. An open one whose forward changed closes, to open again as
    /// it is now; a new name or "open on connect" leaves it open. Not a
    /// function of the vault, so that nobody saves one and forgets that.
    pub fn update_tunnel(&self, id: ItemId, rev: u64, edit: TunnelEdit) -> Result<u64> {
        let mut vault = self.vault();
        let before = vault.port_forward(id)?.clone();
        let mut f = before.clone();
        edit.apply(&mut f);
        let same = same_forward(&before, &f);
        let rev = vault.update(id, rev, Data::PortForward(f))?;
        drop(vault);
        if !same {
            self.close_tunnel(id);
        }
        Ok(rev)
    }
}

#[cfg(test)]
mod tests {
    use std::path::Path;
    use std::sync::Arc;
    use std::time::Duration;

    use tokio::sync::Notify;
    use vaelik_ssh::russh::{self, server};
    use vaelik_vault::Error;
    use vaelik_vault::proto::{Body, Extra, Host, Imported};

    use super::super::revision;
    use super::*;
    use crate::connect;
    use crate::events::{Event, EventSink};
    use crate::live::Live;
    use crate::local::Local;
    use crate::test_host::reach;
    use crate::tunnels::TunnelState;

    fn to_database(host: ItemId) -> TunnelEdit {
        TunnelEdit {
            label: "Database".into(),
            host,
            kind: ForwardKind::Local,
            listen_port: 5433,
            listen_address: None,
            dest_host: Some("127.0.0.1".into()),
            dest_port: Some(5432),
            autostart: false,
        }
    }

    fn host(vault: &mut Vault, label: &str) -> ItemId {
        let host = Host {
            label: label.into(),
            address: format!("{label}.example.com"),
            ..Host::default()
        };
        vault.create(Data::Host(host)).unwrap()
    }

    /// An app with nothing of this computer's.
    fn app_in(dir: &Path) -> App {
        let local = Local {
            home: dir.into(),
            user: "fixture".into(),
            ssh_dir: dir.join("ssh"),
            system_ssh_dir: dir.join("system"),
            agent: None,
        };
        App::open_as(dir, local).unwrap()
    }

    #[test]
    fn legacy_imports_need_editor_approval_but_manual_tunnels_keep_autostart() {
        for kind in [
            ForwardKind::Local,
            ForwardKind::Remote,
            ForwardKind::Dynamic,
        ] {
            let mut f = PortForward {
                label: "Database".into(),
                host: ItemId::new(),
                kind,
                listen_port: 5433,
                listen_address: None,
                dest_host: Some("127.0.0.1".into()),
                dest_port: Some(5432),
                autostart: true,
                source: None,
                imported: None,
                extra: Default::default(),
            };
            assert!(
                TunnelEdit::of(&f).autostart,
                "manual tunnels keep their setting"
            );
            f.imported = Some(Imported {
                from: "termius".into(),
                id: "legacy-tunnel".into(),
                extra: Default::default(),
            });
            assert!(!f.autostarts());
            assert!(
                !TunnelEdit::of(&f).autostart,
                "the editor must show the effective state"
            );

            let mut edit = TunnelEdit::of(&f);
            edit.autostart = true;
            edit.clone().apply(&mut f);
            assert!(f.autostarts(), "explicit editor approval enables it");
            let body = Body {
                created: 1,
                modified: 2,
                data: Data::PortForward(f),
            };
            let Data::PortForward(mut restored) = Body::from_cbor(&body.to_cbor()).unwrap().data
            else {
                panic!("expected a tunnel");
            };
            assert!(restored.autostarts(), "approval must survive storage");
            edit.autostart = false;
            edit.apply(&mut restored);
            assert!(!restored.autostarts());
            // Setting only the old bit cannot resurrect a revoked approval.
            restored.autostart = true;
            assert!(!restored.autostarts());
        }
    }

    #[test]
    fn a_tunnel_is_saved_tidied_up() {
        let mut vault = Vault::open_in_memory().unwrap();
        let host = host(&mut vault, "db");
        let edit = TunnelEdit {
            label: " Database ".into(),
            listen_address: Some(" ".into()),
            autostart: true,
            ..to_database(host)
        };
        let id = create_tunnel(&mut vault, edit).unwrap();
        let expected = TunnelEdit {
            autostart: true,
            ..to_database(host)
        };
        assert_eq!(TunnelEdit::of(vault.port_forward(id).unwrap()), expected);

        // A dynamic one leads nowhere in particular.
        let edit = TunnelEdit {
            kind: ForwardKind::Dynamic,
            ..to_database(host)
        };
        let id = create_tunnel(&mut vault, edit).unwrap();
        let f = vault.port_forward(id).unwrap();
        assert_eq!((&f.dest_host, f.dest_port), (&None, None));
    }

    #[test]
    fn saving_a_tunnel_keeps_what_the_editor_does_not_know() {
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        let host = host(&mut app.vault(), "db");
        let mut extra = Extra::new();
        extra.insert("future".into(), true.into());
        let stored = PortForward {
            label: "Database".into(),
            host,
            kind: ForwardKind::Local,
            listen_port: 5433,
            listen_address: None,
            dest_host: Some("127.0.0.1".into()),
            dest_port: Some(5432),
            autostart: false,
            source: None,
            imported: Some(Imported {
                from: "putty".into(),
                id: "db".into(),
                extra: extra.clone(),
            }),
            extra: extra.clone(),
        };
        let id = app.vault().create(Data::PortForward(stored)).unwrap();
        let rev = revision(&app.vault(), id);
        let edit = TunnelEdit {
            dest_port: Some(5444),
            ..to_database(host)
        };
        app.update_tunnel(id, rev, edit).unwrap();

        let f = app.vault().port_forward(id).unwrap().clone();
        assert_eq!(f.dest_port, Some(5444));
        assert_eq!(f.extra, extra);
        // Two imports are equal by what they came from: look inside.
        let imported = f.imported.unwrap();
        assert_eq!(
            (imported.from.as_str(), imported.id.as_str()),
            ("putty", "db")
        );
        assert_eq!(imported.extra.get("future"), Some(&true.into()));
    }

    /// A server that lets anyone in.
    struct Welcoming;

    impl server::Handler for Welcoming {
        type Error = russh::Error;

        async fn auth_none(&mut self, _: &str) -> std::result::Result<server::Auth, Self::Error> {
            Ok(server::Auth::Accept)
        }
    }

    struct Nobody;

    impl EventSink for Nobody {
        fn send(&self, _: Event) {}
    }

    fn is_open(app: &App, id: ItemId) -> bool {
        matches!(
            app.tunnels.states().get(&id),
            Some(TunnelState::Open { .. })
        )
    }

    /// Opens over `live` the tunnel as it is saved, at any port: the one it
    /// says may be taken here.
    async fn open(app: &App, live: &Arc<Live>, changed: &Notify, id: ItemId) {
        let saved = app.vault().port_forward(id).unwrap().clone();
        let spec = PortForward {
            listen_port: 0,
            autostart: true,
            ..saved
        };
        app.tunnels.autostart(live, vec![(id, spec)]);
        let opens = async {
            while !is_open(app, id) {
                changed.notified().await;
            }
        };
        tokio::time::timeout(Duration::from_secs(20), opens)
            .await
            .expect("it never opened");
    }

    #[test]
    fn an_open_tunnel_closes_if_its_forward_changes_and_not_if_its_name_does() {
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        let (db, other) = {
            let mut vault = app.vault();
            (host(&mut vault, "db"), host(&mut vault, "other"))
        };
        let id = create_tunnel(&mut app.vault(), to_database(db)).unwrap();
        let rev = || revision(&app.vault(), id);
        app.runtime.block_on(async {
            let (plan, _server) = reach(app.local(), Welcoming).await;
            let sink: Arc<dyn EventSink> = Arc::new(Nobody);
            let sessions = connect::run(&plan, &app.ctx(&sink)).await.unwrap();
            let live = Live::new(&plan, sessions, app.runtime.handle().clone(), false);
            let changed = Arc::new(Notify::new());
            let tell = Arc::clone(&changed);
            app.watch_tunnels(Arc::new(move || tell.notify_one()));

            open(&app, &live, &changed, id).await;
            let mut edit = to_database(db);
            edit.label = "Accounts".into();
            edit.autostart = true;
            let before = rev();
            let saved = app.update_tunnel(id, before, edit.clone()).unwrap();
            assert_eq!((saved, rev()), (before + 1, before + 1));
            assert!(is_open(&app, id), "only its name and when it opens");

            // What is not saved closes nothing.
            let mut late = edit.clone();
            late.dest_port = Some(1);
            let e = app.update_tunnel(id, before, late).unwrap_err();
            assert!(matches!(e, Error::Conflict { .. }), "{e}");
            let mut nowhere = edit.clone();
            nowhere.dest_host = None;
            let e = app.update_tunnel(id, saved, nowhere).unwrap_err();
            assert!(matches!(e, Error::Invalid(_)), "{e}");
            assert!(is_open(&app, id));

            let changes: [fn(&mut TunnelEdit); 5] = [
                |e| e.dest_host = Some("10.0.0.5".into()),
                |e| e.dest_port = Some(5444),
                |e| e.listen_port = 5434,
                |e| e.listen_address = Some("127.0.0.1".into()),
                |e| e.kind = ForwardKind::Dynamic,
            ];
            for change in changes {
                change(&mut edit);
                app.update_tunnel(id, rev(), edit.clone()).unwrap();
                assert_eq!(
                    app.tunnels.states().get(&id),
                    Some(&TunnelState::Closed),
                    "{edit:?}"
                );
                open(&app, &live, &changed, id).await;
            }
            edit.host = other;
            app.update_tunnel(id, rev(), edit).unwrap();
            assert!(!is_open(&app, id), "it goes over another host now");
        });
    }
}
