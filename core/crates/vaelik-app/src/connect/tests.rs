use super::auth::*;
use super::trust::*;
use super::*;
use crate::App;
use crate::events::KeySource;
#[cfg(unix)]
use crate::events::NetCause;
use std::path::{Path, PathBuf};
use vaelik_ssh::client::{AgentIdentity, HostKeyQuery};
use vaelik_ssh::known_hosts::{KnownHosts, Unknown, Verdict};
use vaelik_ssh::russh::MethodKind;
use vaelik_ssh::russh::keys::ssh_key::private::Ed25519Keypair;
use vaelik_ssh::russh::keys::{Certificate, PrivateKey, PublicKey, PublicKeyOrCertificate};
use vaelik_vault::Doubt;
use vaelik_vault::proto::{HostKeyPolicy, KnownHost};

fn key(seed: u8) -> PublicKey {
    PrivateKey::from(Ed25519Keypair::from_seed(&[seed; 32]))
        .public_key()
        .clone()
}
fn offered(key: PublicKey) -> PublicKeyOrCertificate {
    PublicKeyOrCertificate::PublicKey {
        key,
        hash_alg: None,
    }
}

/// The agent's own certificates go to every host: that one ran out only
/// matters where nothing but a key would do.
#[test]
fn an_expired_certificate_of_the_agent_is_said_only_where_keys_are_needed() {
    let mut why = Why {
        expired_in_agent: Some("of the agent".into()),
        ..Why::default()
    };
    let both = [MethodKind::PublicKey, MethodKind::Password];
    assert_eq!(why.expired_for(&both), None);
    assert_eq!(why.expired_for(&both[..1]).as_deref(), Some("of the agent"));
    why.expired = Some("of the host".into());
    for methods in [&both[..], &both[..1]] {
        assert_eq!(why.expired_for(methods).as_deref(), Some("of the host"));
    }
}

/// A certificate of `key`, called `name`, that runs out at `end`.
fn certificate(key: &PublicKey, name: &str, end: u64) -> Certificate {
    use vaelik_ssh::russh::keys::ssh_key::certificate::Builder;
    let mut cert = Builder::new([7; 16], key.key_data().clone(), 0, end).unwrap();
    cert.key_id(name).unwrap();
    cert.valid_principal("demo").unwrap();
    cert.sign(&PrivateKey::from(Ed25519Keypair::from_seed(&[1; 32])))
        .unwrap()
}

/// The host's keys go before the others, and each certificate once, with
/// its key behind; the certificates of the others wait.
#[test]
fn what_the_agent_has_is_offered_in_order() {
    const END: u64 = u64::MAX;
    let keys: Vec<PublicKey> = (2..6).map(key).collect();
    let name = |identity: &AgentIdentity| match identity {
        AgentIdentity::Certificate { certificate, .. } => certificate.key_id().to_owned(),
        AgentIdentity::PublicKey { key, .. } => {
            let at = keys.iter().position(|k| k.key_data() == key.key_data());
            format!("key{}", at.unwrap())
        }
    };
    let names = |offers: Vec<Offer>| -> Vec<String> {
        offers
            .iter()
            .map(|(offer, signer)| format!("{} by {}", name(offer), name(signer)))
            .collect()
    };
    let held = held_keys(vec![
        keys[0].clone().into(),
        certificate(&keys[0], "both", END).into(),
        keys[1].clone().into(),
        certificate(&keys[2], "alone", END).into(),
        certificate(&keys[3], "old", 1).into(),
        keys[3].clone().into(),
    ]);
    assert_eq!(held.len(), 4);

    // As `ssh-keygen` leaves it: with the key's comment.
    let dir = tempfile::tempdir().unwrap();
    let in_file = |cert: Certificate| {
        let path = dir.path().join(format!("{}-cert.pub", cert.key_id()));
        let mut commented = cert;
        commented.set_comment("demo@laptop");
        std::fs::write(&path, commented.to_openssh().unwrap()).unwrap();
        user_certificate(&path).unwrap()
    };
    let files = [
        vec![in_file(certificate(&keys[0], "both", END))],
        vec![in_file(certificate(&keys[1], "file", END))],
        vec![in_file(certificate(&keys[2], "file2", END))],
        vec![],
    ];
    let mut why = Why::default();
    let (first, later) = agent_offers(held.into_iter().zip(files).collect(), vec![], &mut why);
    assert_eq!(
        names(first),
        [
            "both by both",
            "key0 by key0",
            "file by key1",
            "key1 by key1",
            "alone by alone",
            "file2 by alone",
            "key3 by key3",
        ]
    );
    assert!(later.is_empty());
    assert_eq!(why.expired.as_deref(), Some("old"));
    assert_eq!(why.expired_in_agent, None);

    let others = held_keys(vec![
        keys[0].clone().into(),
        certificate(&keys[0], "both", END).into(),
        keys[1].clone().into(),
        certificate(&keys[3], "old", 1).into(),
    ]);
    let mut why = Why::default();
    let (first, later) = agent_offers(vec![], others, &mut why);
    assert_eq!(names(first), ["key0 by key0", "key1 by key1"]);
    assert_eq!(names(later), ["both by both"]);
    assert_eq!(why.expired, None);
    assert_eq!(why.expired_in_agent.as_deref(), Some("old"));
}

#[test]
fn a_reused_server_key_must_remain_trusted() {
    let accepted = key(10);
    let accepted_line = accepted.to_openssh().unwrap();
    let replacement_line = key(11).to_openssh().unwrap();
    let offered = offered(accepted);
    let trusts = |text: &str| {
        server_key_is_trusted(
            KnownHosts::parse(text, Unknown::Reject),
            "host.example",
            22,
            &offered,
        )
    };

    assert!(trusts(&format!("host.example {accepted_line}\n")));
    assert!(!trusts(""));
    assert!(!trusts(&format!("host.example {replacement_line}\n")));
    assert!(!trusts(&format!(
        "host.example {accepted_line}\n@revoked * {accepted_line}\n"
    )));
}

struct Sink;
impl EventSink for Sink {
    fn send(&self, _: Event) {}
}

/// One that goes silent as it comes up is gone before it counts as one
/// that works, where it is watched and where only russh looks.
#[test]
fn a_connection_that_never_answers_does_not_count_as_working() {
    for seconds in [1, 5, 10, 60] {
        let every = Duration::from_secs(seconds);
        let timing = crate::alive::Timing::from_keepalive(Some(every)).unwrap();
        let works = works_after(Some(every));
        assert!(works > timing.lost_after && works > every * 4, "{seconds}");
    }
    assert_eq!(works_after(None), Duration::from_secs(10));
}

#[test]
fn a_lock_unlock_cycle_revokes_pending_credential_saving() {
    let d = tempfile::tempdir().unwrap();
    let app = App::open_as(d.path(), Local::from_env()).unwrap();
    let password = "Meteor-7-Parchment-Unfurl-Quartz-92!";
    let setup = app
        .security()
        .prepare_setup(Zeroizing::new(password.into()))
        .unwrap();
    let groups: Vec<_> = setup.kit.split('-').collect();
    app.security()
        .complete_setup(groups[3], groups[12])
        .unwrap();
    let sink: Arc<dyn EventSink> = Arc::new(Sink);
    let ctx = app.ctx(&sink);
    let old = ctx.security.gate().ticket().ok();
    app.lock_vault().unwrap();
    app.security().unlock(password.as_bytes()).unwrap();
    ctx.remember(
        old,
        vaelik_vault::SecretKind::Password,
        "fixture",
        "binding",
        "private-TEST",
    );
    assert!(app.vault().secret_infos().unwrap().is_empty());
    ctx.remember(
        ctx.security.gate().ticket().ok(),
        vaelik_vault::SecretKind::Password,
        "fixture",
        "binding",
        "private-TEST",
    );
    assert_eq!(app.vault().secret_infos().unwrap().len(), 1);
}

#[test]
fn saved_pam_passwords_bind_the_complete_challenge_and_exclude_otp_pin_and_echo() {
    let local = Local::from_env();
    let mut hop = Plan::for_address(
        "host.example",
        Some("demo".into()),
        Some(22),
        vaelik_vault::proto::Protocol::Ssh,
        &local,
    )
    .hops
    .remove(0);
    let questions = vec![("Password: ".into(), false)];
    let binding = kbd_password_binding(&hop, "SHA256:fixture", "PAM", "", &questions).unwrap();
    for q in ["OTP:", "PIN:", "Verification code:", "New password:"] {
        assert!(
            kbd_password_binding(&hop, "SHA256:fixture", "PAM", "", &[(q.into(), false)]).is_none()
        );
    }
    assert!(kbd_password_binding(&hop, "", "PAM", "", &questions).is_none());
    assert!(
        kbd_password_binding(
            &hop,
            "SHA256:fixture",
            "PAM",
            "",
            &[("Password:".into(), true)]
        )
        .is_none()
    );
    assert_ne!(
        Some(binding.clone()),
        kbd_password_binding(&hop, "SHA256:other", "PAM", "", &questions)
    );
    assert_ne!(
        Some(binding.clone()),
        kbd_password_binding(&hop, "SHA256:fixture", "PAM", "changed", &questions)
    );
    hop.port = 2222;
    assert_ne!(
        Some(binding),
        kbd_password_binding(&hop, "SHA256:fixture", "PAM", "", &questions)
    );
}

#[test]
fn failed_key_persistence_refuses_the_connection() {
    let temp = tempfile::tempdir().unwrap();
    let app = App::open_as(temp.path(), Local::from_env()).unwrap();
    let conn = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
    conn.execute_batch("CREATE TRIGGER reject_key BEFORE INSERT ON items BEGIN SELECT RAISE(FAIL, 'injected storage failure'); END;").unwrap();
    let sink: Arc<dyn EventSink> = Arc::new(Sink);
    let ctx = app.ctx(&sink);
    let mut hop = Plan::for_address(
        "host.example",
        None,
        None,
        vaelik_vault::proto::Protocol::Ssh,
        app.local(),
    )
    .hops
    .remove(0);
    hop.host_key_policy = HostKeyPolicy::AcceptNew;
    hop.known_hosts.clear();
    let refused = Arc::new(Mutex::new(None));
    let query = HostKeyQuery {
        host: hop.address.clone(),
        port: hop.port,
        key: key(20),
        verdict: Verdict::Unknown,
        known_types: vec![],
    };
    let (_opener, here) = watch::channel(());
    let hook = host_key_hook(&hop, &ctx, Arc::clone(&refused), here);
    assert!(!app.runtime.block_on(hook(query)));
    assert!(app.vault().known_hosts_text().is_empty());
    let error = vaelik_ssh::Error::UntrustedHost(Verdict::Unknown);
    let failure = open_failure(
        &hop,
        &error,
        &refused,
        &KnownTexts {
            vaelik: String::new(),
            openssh: String::new(),
            ..KnownTexts::default()
        },
    );
    assert!(
        matches!(failure, Failure::Other(message) if message.contains("save the host key") && message.contains("injected storage failure"))
    );
}

/// Answers every question about a host key, and keeps them.
struct Asked {
    app: std::sync::Weak<App>,
    accept: bool,
    seen: Mutex<Vec<Prompt>>,
}
impl EventSink for Asked {
    fn send(&self, event: Event) {
        let Event::Prompt { id, prompt } = event else {
            return;
        };
        lock(&self.seen).push(prompt);
        let answer = if self.accept {
            Answer::Accept
        } else {
            Answer::Cancel
        };
        let app = self.app.upgrade().unwrap();
        // Not from here: the asker is not waiting yet.
        app.runtime.spawn({
            let prompts = Arc::clone(&app.prompts);
            async move { prompts.answer(id, answer) }
        });
    }
}

/// What connecting to `host.example` offering `key` ends in, with the
/// questions it took.
fn offer(
    app: &Arc<App>,
    policy: HostKeyPolicy,
    file: &str,
    key: &PublicKey,
    accept: bool,
) -> (bool, Vec<Prompt>) {
    let asked = Arc::new(Asked {
        app: Arc::downgrade(app),
        accept,
        seen: Mutex::default(),
    });
    let sink: Arc<dyn EventSink> = Arc::clone(&asked) as _;
    let ctx = app.ctx(&sink);
    let mut hop = Plan::for_address(
        "host.example",
        None,
        None,
        vaelik_vault::proto::Protocol::Ssh,
        app.local(),
    )
    .hops
    .remove(0);
    let known = app.local().ssh_dir.join("known_hosts");
    std::fs::create_dir_all(&app.local().ssh_dir).unwrap();
    std::fs::write(&known, file).unwrap();
    hop.known_hosts = vec![known];
    hop.host_key_policy = policy;
    let texts = ctx.known_hosts(&hop).unwrap();
    let verdict = texts
        .known()
        .check(&hop.address, hop.port, &offered(key.clone()));
    let trusted = verdict.trusted() || {
        let query = HostKeyQuery {
            host: hop.address.clone(),
            port: hop.port,
            key: key.clone(),
            verdict,
            known_types: vec![],
        };
        let (_opener, here) = watch::channel(());
        let hook = host_key_hook(&hop, &ctx, Arc::default(), here);
        app.runtime.block_on(hook(query))
    };
    let seen = std::mem::take(&mut *lock(&asked.seen));
    (trusted, seen)
}

/// The row that said a key was trusted, or revoked, does not open: the
/// host may look new, and is not taken for one.
#[test]
fn a_damaged_row_never_turns_a_changed_or_revoked_host_into_a_new_one() {
    let temp = tempfile::tempdir().unwrap();
    let local = || Local {
        home: temp.path().into(),
        user: "fixture".into(),
        ssh_dir: temp.path().join("ssh"),
        system_ssh_dir: temp.path().join("system"),
        agent: None,
    };
    let open = || Arc::new(App::open_as(temp.path(), local()).unwrap());
    let (first, second, attacker) = (key(1), key(2), key(3));
    let line = |k: &PublicKey| format!("host.example {}\n", k.to_openssh().unwrap());
    use HostKeyPolicy::{AcceptNew, Ask, Strict};
    {
        // `first` was replaced by `second`: pinned, and the old revoked.
        let app = open();
        app.trust_host_key("host.example", 22, &first.to_openssh().unwrap())
            .unwrap();
        app.trust_host_key("host.example", 22, &second.to_openssh().unwrap())
            .unwrap();
        assert_eq!(app.vault().known_hosts().len(), 2);
        for policy in [Ask, AcceptNew, Strict] {
            for bad in [&first, &attacker] {
                assert_eq!(offer(&app, policy, "", bad, true), (false, vec![]));
            }
            assert_eq!(offer(&app, policy, "", &second, true), (true, vec![]));
        }
    }
    let db = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
    db.execute_batch("CREATE TABLE kept AS SELECT item_id, envelope FROM items")
        .unwrap();
    let damage = |marker: Option<vaelik_vault::proto::Marker>| {
        db.execute_batch(
            "UPDATE items SET envelope =
                 (SELECT envelope FROM kept WHERE kept.item_id = items.item_id)",
        )
        .unwrap();
        let id = open()
            .vault()
            .known_hosts()
            .into_iter()
            .find(|(_, k)| k.marker == marker)
            .unwrap()
            .0;
        db.execute(
            "UPDATE items SET envelope = x'00' WHERE item_id = ?1",
            [id.as_bytes().as_slice()],
        )
        .unwrap();
    };
    let in_doubt = |(trusted, asked): (bool, Vec<Prompt>)| {
        assert!(
            matches!(
                &asked[..],
                [Prompt::HostKey {
                    in_doubt: Some(Doubt::Damage),
                    ..
                }]
            ),
            "{asked:?}"
        );
        trusted
    };

    // The pin is lost: the host looks new.
    damage(None);
    let app = open();
    assert_eq!(app.vault().host_keys_in_doubt(), Some(Doubt::Damage));
    for policy in [Ask, AcceptNew] {
        assert!(!in_doubt(offer(&app, policy, "", &attacker, false)));
    }
    // A strict host takes no new key, asked or not.
    assert_eq!(offer(&app, Strict, "", &attacker, true), (false, vec![]));
    // What is known to be revoked still is.
    for policy in [Ask, AcceptNew, Strict] {
        assert_eq!(offer(&app, policy, "", &first, true), (false, vec![]));
    }
    assert_eq!(app.vault().known_hosts().len(), 1);
    drop(app);

    // The revocation is lost, and the old key is still in OpenSSH's
    // file: the pin that replaced it refuses it.
    damage(Some(vaelik_vault::proto::Marker::Revoked));
    let app = open();
    for policy in [Ask, AcceptNew, Strict] {
        let file = line(&first);
        assert_eq!(offer(&app, policy, &file, &first, true), (false, vec![]));
        // The pinned one connects as always.
        assert_eq!(offer(&app, policy, &file, &second, true), (true, vec![]));
    }
    // Both are lost: only OpenSSH's file speaks for the old key, and
    // that is no longer enough.
    db.execute_batch("UPDATE items SET envelope = x'00'")
        .unwrap();
    drop(app);
    let app = open();
    let file = line(&first);
    for policy in [Ask, AcceptNew, Strict] {
        assert!(!in_doubt(offer(&app, policy, &file, &first, false)));
        // Another key where the file has one: a change, as always.
        assert_eq!(offer(&app, policy, &file, &attacker, true), (false, vec![]));
    }
    // Confirmed once, it is pinned: not asked again.
    assert!(in_doubt(offer(&app, Strict, &file, &first, true)));
    assert_eq!(offer(&app, Ask, &file, &first, false), (true, vec![]));
}

#[test]
fn learning_revalidates_stale_queries_instead_of_rotating_them() {
    let mut vault = Vault::open_in_memory().unwrap();
    let query = |seed| HostKeyQuery {
        host: "host.example".into(),
        port: 2222,
        key: key(seed),
        verdict: Verdict::Unknown,
        known_types: vec![],
    };
    learn_key(&mut vault, "", query(21)).unwrap();
    let saved = vault.known_hosts_text();
    learn_key(&mut vault, "", query(21)).unwrap(); // another connection, same key
    assert_eq!(vault.known_hosts_text(), saved);
    let Err(KeyRefusal::Changed(changed, previous)) = learn_key(&mut vault, "", query(22)) else {
        panic!("a stale query must be refused as a change");
    };
    assert_eq!(changed.verdict, Verdict::Changed);
    assert_eq!(previous.len(), 1);
    assert_eq!(previous[0].key, key(21).to_openssh().unwrap());
    assert_eq!(vault.known_hosts_text(), saved);
    let revoke = format!(
        "@revoked [host.example]:2222 {}",
        key(21).to_openssh().unwrap()
    );
    assert!(
        matches!(learn_key(&mut vault, &revoke, query(21)), Err(KeyRefusal::Query(q)) if q.verdict == Verdict::Revoked)
    );
}

#[test]
fn persistence_failure_stops_real_ssh_before_authentication() {
    use std::sync::atomic::{AtomicUsize, Ordering};
    use vaelik_ssh::russh::{self, server};
    struct Server(Arc<AtomicUsize>);
    impl server::Handler for Server {
        type Error = russh::Error;
        async fn auth_none(&mut self, _: &str) -> Result<server::Auth, Self::Error> {
            self.0.fetch_add(1, Ordering::SeqCst);
            Ok(server::Auth::Accept)
        }
    }
    let temp = tempfile::tempdir().unwrap();
    let app = App::open_as(temp.path(), Local::from_env()).unwrap();
    let conn = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
    conn.execute_batch("CREATE TRIGGER reject_key BEFORE INSERT ON items BEGIN SELECT RAISE(FAIL, 'injected storage failure'); END;").unwrap();
    let sink: Arc<dyn EventSink> = Arc::new(Sink);
    let ctx = app.ctx(&sink);
    for fail in [true, false] {
        if !fail {
            conn.execute_batch("DROP TRIGGER reject_key").unwrap();
        }
        let attempts = Arc::new(AtomicUsize::new(0));
        app.runtime.block_on(async {
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let mut plan = Plan::for_address("127.0.0.1", None, Some(listener.local_addr().unwrap().port()), vaelik_vault::proto::Protocol::Ssh, app.local());
            plan.hops[0].host_key_policy = HostKeyPolicy::AcceptNew;
            plan.hops[0].known_hosts.clear();
            let mut config = server::Config::default();
            config.keys.push(PrivateKey::from(Ed25519Keypair::from_seed(&[55; 32])));
            let server_attempts = Arc::clone(&attempts);
            let task = tokio::spawn(async move {
                let (socket, _) = listener.accept().await.unwrap();
                if let Ok(session) = server::run_stream(Arc::new(config), socket, Server(server_attempts)).await { let _ = session.await; }
            });
            let result = tokio::time::timeout(std::time::Duration::from_secs(10), ssh_hops(&plan, &ctx, 1)).await.unwrap();
            if fail {
                assert!(matches!(result, Err(Failure::Other(message)) if message.contains("injected storage failure")));
                assert_eq!(attempts.load(Ordering::SeqCst), 0);
                assert!(app.vault().known_hosts_text().is_empty());
            } else {
                let sessions = result.unwrap();
                assert_eq!(attempts.load(Ordering::SeqCst), 1);
                assert!(!app.vault().known_hosts_text().is_empty());
                sessions[0].disconnect().await;
            }
            task.abort();
            let _ = task.await;
        });
    }
}

/// CX-127: an agent that is there and says nothing is done without.
#[cfg(unix)]
#[tokio::test]
async fn an_agent_that_does_not_answer_is_given_up_on() {
    let dir = tempfile::tempdir().unwrap();
    let socket = dir.path().join("agent.sock");
    let _mute = std::os::unix::net::UnixListener::bind(&socket).unwrap();
    let given_up = agent_and_keys(&socket, Duration::from_millis(50));
    let (agent, held) = tokio::time::timeout(Duration::from_secs(60), given_up)
        .await
        .expect("it does not wait for ever");
    assert!(agent.is_none() && held.is_empty());
}

/// CX-130: a server that says why and then lets nobody in: what it said
/// comes with its host's name, before the failure.
#[test]
fn what_a_server_says_before_refusing_is_told() {
    use vaelik_ssh::russh::{self, server};
    struct Server;
    impl server::Handler for Server {
        type Error = russh::Error;
        async fn authentication_banner(&mut self) -> Result<Option<String>, Self::Error> {
            Ok(Some("Closed until Monday.\r\n".into()))
        }
    }
    #[derive(Default)]
    struct Said(Mutex<Vec<(String, String)>>);
    impl EventSink for Said {
        fn send(&self, event: Event) {
            if let Event::Banner { label, text } = event {
                lock(&self.0).push((label, text));
            }
        }
    }
    let temp = tempfile::tempdir().unwrap();
    let app = App::open_as(temp.path(), Local::from_env()).unwrap();
    let said = Arc::new(Said::default());
    let sink: Arc<dyn EventSink> = Arc::clone(&said) as _;
    let ctx = app.ctx(&sink);
    let failure = app.runtime.block_on(async {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let mut plan = Plan::for_address(
            "127.0.0.1",
            Some("demo".into()),
            Some(listener.local_addr().unwrap().port()),
            vaelik_vault::proto::Protocol::Ssh,
            app.local(),
        );
        let hop = &mut plan.hops[0];
        hop.label = "bastion".into();
        hop.host_key_policy = HostKeyPolicy::AcceptNew;
        hop.known_hosts.clear();
        hop.agent = None;
        hop.identity_files.clear();
        let config = server::Config {
            auth_rejection_time: Duration::ZERO,
            methods: (&[MethodKind::PublicKey][..]).into(),
            keys: vec![PrivateKey::from(Ed25519Keypair::from_seed(&[55; 32]))],
            ..server::Config::default()
        };
        tokio::spawn(async move {
            let (socket, _) = listener.accept().await.unwrap();
            if let Ok(session) = server::run_stream(Arc::new(config), socket, Server).await {
                let _ = session.await;
            }
        });
        tokio::time::timeout(Duration::from_secs(60), ssh_hops(&plan, &ctx, 1))
            .await
            .unwrap()
            .err()
    });
    assert!(
        matches!(&failure, Some(Failure::AuthFailed { .. })),
        "{failure:?}"
    );
    assert_eq!(
        *lock(&said.0),
        [("bastion".to_owned(), "Closed until Monday.".to_owned())]
    );
}

/// A server that takes `good` and nothing else, and what logging in to
/// it with `files` ends in: the failure, the questions asked (but for
/// its host key, in doubt while a row does not open) and the keys it was
/// shown.
fn log_in(
    app: &Arc<App>,
    good: &PublicKey,
    files: &[&str],
) -> (Option<Failure>, Vec<Prompt>, usize) {
    log_in_with(app, good, None, |hop, _| {
        hop.identity_files = files.iter().map(PathBuf::from).collect();
    })
}

/// The same, with what `set` changes of the host, which has no key, and
/// of the server, which asks for `second` too once it has the key.
fn log_in_with(
    app: &Arc<App>,
    good: &PublicKey,
    second: Option<MethodKind>,
    set: impl FnOnce(&mut Hop, &mut vaelik_ssh::russh::server::Config),
) -> (Option<Failure>, Vec<Prompt>, usize) {
    use std::sync::atomic::{AtomicUsize, Ordering};
    use vaelik_ssh::russh::{self, server};
    struct Server(PublicKey, Arc<AtomicUsize>, Option<MethodKind>);
    impl server::Handler for Server {
        type Error = russh::Error;
        async fn auth_publickey_offered(
            &mut self,
            _: &str,
            key: &PublicKey,
        ) -> Result<server::Auth, Self::Error> {
            self.1.fetch_add(1, Ordering::SeqCst);
            Ok(if key.key_data() == self.0.key_data() {
                server::Auth::Accept
            } else {
                server::Auth::reject()
            })
        }
        async fn auth_publickey(
            &mut self,
            _: &str,
            key: &PublicKey,
        ) -> Result<server::Auth, Self::Error> {
            assert_eq!(key.key_data(), self.0.key_data());
            Ok(match self.2 {
                Some(second) => server::Auth::Reject {
                    proceed_with_methods: Some((&[second][..]).into()),
                    partial_success: true,
                },
                None => server::Auth::Accept,
            })
        }
    }
    let asked = Arc::new(Asked {
        app: Arc::downgrade(app),
        accept: true,
        seen: Mutex::default(),
    });
    let sink: Arc<dyn EventSink> = Arc::clone(&asked) as _;
    let ctx = app.ctx(&sink);
    let shown = Arc::new(AtomicUsize::new(0));
    let server = Server(good.clone(), Arc::clone(&shown), second);
    let failure = app.runtime.block_on(async {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let mut plan = Plan::for_address(
            "127.0.0.1",
            Some("demo".into()),
            Some(listener.local_addr().unwrap().port()),
            vaelik_vault::proto::Protocol::Ssh,
            app.local(),
        );
        let hop = &mut plan.hops[0];
        hop.host_key_policy = HostKeyPolicy::AcceptNew;
        hop.known_hosts.clear();
        hop.agent = None;
        hop.identity_files.clear();
        let mut config = server::Config {
            auth_rejection_time: std::time::Duration::ZERO,
            ..server::Config::default()
        };
        config
            .keys
            .push(PrivateKey::from(Ed25519Keypair::from_seed(&[55; 32])));
        set(hop, &mut config);
        let task = tokio::spawn(async move {
            let (socket, _) = listener.accept().await.unwrap();
            if let Ok(session) = server::run_stream(Arc::new(config), socket, server).await {
                let _ = session.await;
            }
        });
        let result =
            tokio::time::timeout(std::time::Duration::from_secs(20), ssh_hops(&plan, &ctx, 1))
                .await
                .unwrap();
        task.abort();
        let _ = task.await;
        result.err()
    });
    let mut seen = std::mem::take(&mut *lock(&asked.seen));
    seen.retain(|p| !matches!(p, Prompt::HostKey { .. }));
    (failure, seen, shown.load(Ordering::SeqCst))
}

/// An agent at `socket` that signs with `key` for anyone.
#[cfg(unix)]
fn agent_with(app: &App, socket: &Path, key: &PrivateKey) {
    use vaelik_ssh::russh::keys::agent::{client::AgentClient, server};
    #[derive(Clone)]
    struct Willing;
    impl server::Agent for Willing {}
    app.runtime.block_on(async {
        let listener = tokio::net::UnixListener::bind(socket).unwrap();
        let incoming = futures::stream::unfold(listener, |l| async move {
            Some((l.accept().await.map(|(s, _)| s), l))
        });
        tokio::spawn(server::serve(Box::pin(incoming), Willing));
        let mut client = AgentClient::connect_uds(socket).await.unwrap();
        client.add_identity(key, &[]).await.unwrap();
    });
}

/// CX-126: a server that only takes RSA keys signed with SHA-1 is not
/// offered one, of a file or of the agent, unless its host allows that.
/// What is asked next says why, and so does the failure. One that takes
/// no RSA key is not taken for an old one.
#[test]
fn an_rsa_key_is_not_offered_where_only_sha1_would_do() {
    use vaelik_ssh::russh::keys::Algorithm;
    let temp = tempfile::tempdir().unwrap();
    let app = Arc::new(App::open_as(temp.path(), Local::from_env()).unwrap());
    let formats =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../vaelik-ssh/tests/fixtures/formats");
    let good = PublicKey::read_openssh_file(formats.join("rsa.pub")).unwrap();
    let key = formats.join("rsa.openssl");
    // The same one, protected: its `.pub` tells what it is without asking,
    // or itself.
    let locked = temp.path().join("id_rsa");
    std::fs::copy(formats.join("rsa-aes256.openssl"), &locked).unwrap();
    std::fs::copy(formats.join("rsa.pub"), with_suffix(&locked, ".pub")).unwrap();
    let alone = temp.path().join("copied");
    std::fs::copy(formats.join("rsa-aes256.openssl"), &alone).unwrap();
    let in_a_file = (None, vec![key.clone()]);
    #[cfg(not(unix))]
    let ways = [in_a_file];
    #[cfg(unix)]
    let ways = {
        let socket = temp.path().join("agent.sock");
        let text = std::fs::read_to_string(&key).unwrap();
        let key = vaelik_ssh::keyfile::decode_secret_key(&text, None).unwrap();
        agent_with(&app, &socket, &key);
        [in_a_file, (Some(socket), vec![])]
    };

    let (password, only_keys) = (
        [MethodKind::PublicKey, MethodKind::Password],
        [MethodKind::PublicKey],
    );
    let all = vaelik_ssh::russh::server::Config::default()
        .preferred
        .key
        .into_owned();
    let old = vec![Algorithm::Ed25519, Algorithm::Rsa { hash: None }];
    let none = vec![Algorithm::Ed25519];
    for (agent, files) in ways {
        let try_it = |takes: &[Algorithm], allowed, methods: &[MethodKind], files: &[PathBuf]| {
            log_in_with(&app, &good, None, |hop, config| {
                hop.legacy_host_keys = allowed;
                hop.agent.clone_from(&agent);
                hop.identity_files = files.to_vec();
                config.preferred.key = takes.to_vec().into();
                config.methods = methods.into();
            })
        };
        for (takes, allowed) in [(&all, false), (&all, true), (&old, true)] {
            let (failure, asked, shown) = try_it(takes, allowed, &password, &files);
            assert!(failure.is_none(), "{takes:?}, {allowed}: {failure:?}");
            assert_eq!((asked, shown), (vec![], 1), "{takes:?}, {allowed}");
        }
        let files = [files, vec![locked.clone(), alone.clone()]].concat();
        for (takes, allowed, said) in [
            (&old, false, true),
            (&none, false, false),
            (&none, true, false),
        ] {
            let (_, asked, shown) = try_it(takes, allowed, &password, &files);
            assert!(
                matches!(asked[..], [Prompt::Password { old_rsa, .. }] if old_rsa == said),
                "{takes:?}, {allowed}: {asked:?}"
            );
            assert_eq!(shown, 0, "{takes:?}, {allowed}");
            let (failure, asked, shown) = try_it(takes, allowed, &only_keys, &files);
            assert!(
                matches!(failure, Some(Failure::AuthFailed { old_rsa, .. }) if old_rsa == said),
                "{takes:?}, {allowed}: {failure:?}"
            );
            assert_eq!((asked, shown), (vec![], 0), "{takes:?}, {allowed}");
        }
    }
}

/// Where another key was taken, the second factor does not blame the RSA
/// one, which was not (CX-126).
#[test]
fn a_second_factor_says_nothing_of_the_rsa_key_once_another_was_taken() {
    use vaelik_ssh::russh::keys::Algorithm;
    let temp = tempfile::tempdir().unwrap();
    let app = Arc::new(App::open_as(temp.path(), Local::from_env()).unwrap());
    let formats =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../vaelik-ssh/tests/fixtures/formats");
    let good = PublicKey::read_openssh_file(formats.join("ed25519.pub")).unwrap();
    for (files, said) in [
        (&["rsa.openssl"][..], true),
        (&["rsa.openssl", "ed25519.pk8"][..], false),
    ] {
        let (_, asked, shown) =
            log_in_with(&app, &good, Some(MethodKind::Password), |hop, config| {
                hop.identity_files = files.iter().map(|f| formats.join(f)).collect();
                config.preferred.key =
                    vec![Algorithm::Ed25519, Algorithm::Rsa { hash: None }].into();
                config.methods = (&[MethodKind::PublicKey, MethodKind::Password][..]).into();
            });
        assert!(
            matches!(asked[..], [Prompt::Password { old_rsa, .. }] if old_rsa == said),
            "{files:?}: {asked:?}"
        );
        assert_eq!(shown, files.len() - 1, "{files:?}");
    }
}

/// CX-120: reading a key takes long if it has a passphrase. The network
/// has two threads for all the sessions, and the UI waits for the vault.
#[test]
fn where_a_key_is_read_in_a_login() {
    use crate::keychain::NewKey;
    use std::sync::atomic::AtomicUsize;
    let temp = tempfile::tempdir().unwrap();
    let app = unlocked(temp.path());
    let phrase = Some("a phrase");
    let stored = crate::vault_keys::generate(app.security(), "x", NewKey::Ed25519, "", phrase)
        .unwrap()
        .path;
    let kind = NewKey::Ed25519;
    crate::keychain::generate(app.local(), "id_file", kind, "", phrase, Vec::new).unwrap();
    let file = app.local().ssh_dir.join("id_file").display().to_string();

    let sink: Arc<dyn EventSink> = Arc::new(Asked {
        app: Arc::downgrade(&app),
        accept: true,
        seen: Mutex::default(),
    });
    let ctx = app.ctx(&sink);
    let [reads, on_the_login, held] = [(); 3].map(|()| Arc::new(AtomicUsize::new(0)));
    // `log_in` runs the login on the thread that calls it.
    let login = std::thread::current().id();
    for path in [&stored, &file] {
        let binding = phrase_binding(Path::new(path), &ctx).unwrap();
        app.vault()
            .save_secret(
                vaelik_vault::SecretKind::Passphrase,
                "x",
                &binding,
                "a phrase",
            )
            .unwrap();
        let public = PublicKey::from_openssh(&binding["key:".len()..]).unwrap();
        crate::vault_keys::slow::watch(path, {
            let vault = Arc::clone(&app.vault);
            let (reads, on_the_login, held) = (
                Arc::clone(&reads),
                Arc::clone(&on_the_login),
                Arc::clone(&held),
            );
            move || {
                reads.fetch_add(1, Ordering::SeqCst);
                let here = std::thread::current().id() == login;
                on_the_login.fetch_add(here.into(), Ordering::SeqCst);
                let busy = vault.try_lock().is_err();
                held.fetch_add(busy.into(), Ordering::SeqCst);
            }
        });
        let (failure, asked, shown) = log_in(&app, &public, &[path]);
        assert!(failure.is_none(), "{failure:?}");
        assert_eq!((asked, shown), (vec![], 1));
    }
    let [reads, on_the_login, held] = [reads, on_the_login, held].map(|n| n.load(Ordering::SeqCst));
    // Each without its passphrase, and with the saved one.
    assert_eq!(reads, 4);
    vaelik_measure::measured(
        "CX-120",
        "of the 4 reads of a key in two logins, those on the thread of the login",
        on_the_login,
    );
    vaelik_measure::measured("CX-120", "of the same 4, those with the vault held", held);
    assert_eq!((on_the_login, held), (0, 0));
}

/// Of a lock while a key of the vault is being read, the login gets
/// nothing: it ends, without asking anything.
#[test]
fn a_lock_while_a_key_is_read_ends_the_login() {
    let temp = tempfile::tempdir().unwrap();
    let app = unlocked(temp.path());
    let kind = crate::keychain::NewKey::Ed25519;
    let key = crate::vault_keys::generate(app.security(), "x", kind, "", None).unwrap();
    let public = crate::vault_keys::public(&app.vault(), Path::new(&key.path)).unwrap();
    let public = PublicKey::from_openssh(&public).unwrap();
    let session = Arc::clone(app.security());
    crate::vault_keys::slow::watch(&key.path, move || session.lock().unwrap());
    let (failure, asked, shown) = log_in(&app, &public, &[&key.path]);
    assert!(matches!(failure, Some(Failure::Cancelled)), "{failure:?}");
    assert_eq!((asked, shown), (vec![], 0));
}

/// The same while it is opened with its saved passphrase, the second
/// time that it is read and the one that takes long.
#[test]
fn a_lock_while_a_key_is_opened_with_its_saved_phrase_ends_the_login() {
    use std::sync::atomic::AtomicUsize;
    let temp = tempfile::tempdir().unwrap();
    let app = unlocked(temp.path());
    let kind = crate::keychain::NewKey::Ed25519;
    let phrase = Some("a phrase");
    let key = crate::vault_keys::generate(app.security(), "x", kind, "", phrase).unwrap();
    let public = crate::vault_keys::public(&app.vault(), Path::new(&key.path)).unwrap();
    app.vault()
        .save_secret(
            vaelik_vault::SecretKind::Passphrase,
            "x",
            &format!("key:{}", public.trim()),
            "a phrase",
        )
        .unwrap();
    let public = PublicKey::from_openssh(&public).unwrap();
    let session = Arc::clone(app.security());
    let reads = Arc::new(AtomicUsize::new(0));
    crate::vault_keys::slow::watch(&key.path, {
        let reads = Arc::clone(&reads);
        move || {
            if reads.fetch_add(1, Ordering::SeqCst) == 1 {
                session.lock().unwrap();
            }
        }
    });
    let (failure, asked, shown) = log_in(&app, &public, &[&key.path]);
    assert!(matches!(failure, Some(Failure::Cancelled)), "{failure:?}");
    assert_eq!((asked, shown), (vec![], 0));
    assert_eq!(reads.load(Ordering::SeqCst), 2);
}

/// The app on a vault of `dir` that keeps keys, made if there is none,
/// and open.
fn unlocked(dir: &Path) -> Arc<App> {
    let password = b"public test password";
    let path = dir.join("vault.db");
    if !path.exists() {
        let params = vaelik_crypto::password::KdfParams::new(65536, 1).unwrap();
        drop(Vault::create_encrypted(&path, password, params).unwrap());
    }
    let local = Local {
        home: dir.into(),
        user: "fixture".into(),
        ssh_dir: dir.join("ssh"),
        system_ssh_dir: dir.join("system"),
        agent: None,
    };
    let app = Arc::new(App::open_as(dir, local).unwrap());
    app.security().unlock(password).unwrap();
    app
}

/// A key of the vault that is damaged is said to be, not passed over in
/// silence nor asked a passphrase; one that was deleted is as a file
/// that is gone: the next one is tried (DT-148).
#[test]
fn a_damaged_key_of_the_vault_stops_the_login_and_a_deleted_one_does_not() {
    use crate::keys::{KeyState, StoredKeys, key_info};
    use vaelik_vault::SecretKind;
    let temp = tempfile::tempdir().unwrap();
    let app = unlocked(temp.path());
    let make = |name: &str| {
        let kind = crate::keychain::NewKey::Ed25519;
        crate::vault_keys::generate(app.security(), name, kind, "", None).unwrap()
    };
    let (good, bad) = (make("good").path, make("bad").path);
    // Of a newer version, or of a bug: the row opens, its text is no key.
    let broken = app
        .vault()
        .create_secret(SecretKind::PrivateKey, "broken", "x", "not a key")
        .unwrap();
    let broken = format!("vault:{broken}");
    let public = crate::vault_keys::public(&app.vault(), Path::new(&good)).unwrap();
    let public = PublicKey::from_openssh(&public).unwrap();
    drop(app);
    let db = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
    let id: vaelik_vault::proto::ItemId = bad["vault:".len()..].parse().unwrap();
    let changed = db
        .execute(
            "UPDATE items SET envelope = x'00' WHERE item_id = ?1",
            [id.as_bytes().as_slice()],
        )
        .unwrap();
    assert_eq!(changed, 1);
    let app = unlocked(temp.path());

    let gone = vaelik_vault::proto::ItemId::new();
    let gone = [format!("vault:{gone}"), format!("enclave:{gone}")];
    let (failure, asked, shown) = log_in(&app, &public, &[&gone[0], &gone[1], &good]);
    assert!(failure.is_none(), "{failure:?}");
    assert_eq!((asked, shown), (vec![], 1));
    // The one that would do is not tried in its place.
    let enclave = bad.replace("vault:", "enclave:");
    for lost in [&bad, &broken, &enclave] {
        let (failure, asked, shown) = log_in(&app, &public, &[lost, &good]);
        assert!(
            matches!(&failure, Some(Failure::Damaged { label }) if label == "127.0.0.1"),
            "{lost}: {failure:?}"
        );
        assert_eq!((asked, shown), (vec![], 0));
    }

    let stored = StoredKeys::of(&app.vault());
    let state = |path: &str| key_info(app.local(), &stored, path, &[]).state;
    assert_eq!(state(&good), KeyState::Found);
    assert_eq!(state(&bad), KeyState::Damaged);
    assert_eq!(state(&broken), KeyState::Damaged);
    assert_eq!(state(&gone[0]), KeyState::Missing);
    assert_eq!(state(&gone[1]), KeyState::Missing);
    // It is listed, to be deleted.
    let listed = crate::vault_keys::list(&app.vault());
    assert!(listed.iter().any(|k| k.path == broken && k.damaged));
    crate::vault_keys::delete(&mut app.vault(), Path::new(&broken)).unwrap();
}

#[test]
fn hashed_and_case_variant_keys_are_revoked_without_changing_other_ports() {
    use hmac::{Hmac, KeyInit, Mac};
    use sha1::Sha1;
    let temp = tempfile::tempdir().unwrap();
    let app = App::open_as(temp.path(), Local::from_env()).unwrap();
    for port in [22, 2222] {
        let (old, new) = (key(41), key(42));
        let spec = if port == 22 {
            "node.example.org".into()
        } else {
            format!("[node.example.org]:{port}")
        };
        let mut mac = Hmac::<Sha1>::new_from_slice(b"0123456789abcdefghij").unwrap();
        mac.update(spec.as_bytes());
        let b64 = data_encoding::BASE64;
        let hashed = format!(
            "|1|{}|{}",
            b64.encode(b"0123456789abcdefghij"),
            b64.encode(&mac.finalize().into_bytes())
        );
        for hosts in [hashed, spec.to_uppercase()] {
            app.vault()
                .create(Data::KnownHost(KnownHost {
                    hosts,
                    key: old.to_openssh().unwrap(),
                    ..KnownHost::default()
                }))
                .unwrap();
        }
        app.trust_host_key("Node.Example.org", port, &new.to_openssh().unwrap())
            .unwrap();
        let mut known = KnownHosts::parse(&app.vault().known_hosts_text(), Unknown::Reject);
        assert_eq!(
            known.check("node.example.org", port, &offered(old.clone())),
            Verdict::Revoked
        );
        assert_eq!(
            known.check("NODE.EXAMPLE.ORG", port, &offered(new.clone())),
            Verdict::Known
        );
        assert_eq!(
            app.vault()
                .known_hosts()
                .iter()
                .filter(
                    |(_, k)| k.marker == Some(vaelik_vault::proto::Marker::Revoked)
                        && k.hosts.eq_ignore_ascii_case(&spec)
                )
                .count(),
            1
        );
        // A repeated approval does not duplicate revocations or revoke itself.
        app.rotate_host_key(
            "node.example.org",
            port,
            &new.to_openssh().unwrap(),
            &[old.to_openssh().unwrap(), new.to_openssh().unwrap()],
        )
        .unwrap();
        assert_eq!(
            app.vault()
                .known_hosts()
                .iter()
                .filter(
                    |(_, k)| k.marker == Some(vaelik_vault::proto::Marker::Revoked)
                        && k.hosts.eq_ignore_ascii_case(&spec)
                )
                .count(),
            1
        );
    }
}

#[test]
fn historical_rotation_residues_require_review_without_changing_file_only_policy() {
    let (old, new) = (key(61), key(62));
    let external = format!("host.example,other.example {}", old.to_openssh().unwrap());
    let mut vault = Vault::open_in_memory().unwrap();
    // This is the persisted state written by the old rotation method:
    // an exact local pin alongside an old key in another source.
    vault
        .trust_host_key("host.example", 22, &new.to_openssh().unwrap())
        .unwrap();
    let mut known = KnownTexts::of(&vault, external.clone()).known();
    assert_eq!(
        known.check("host.example", 22, &offered(old.clone())),
        Verdict::Changed
    );
    assert_eq!(
        known.check("host.example", 22, &offered(new.clone())),
        Verdict::Known
    );
    assert_eq!(
        known.check("other.example", 22, &offered(old.clone())),
        Verdict::Known
    );
    // Conflicting old case variants have no reliable ordering: ask
    // again for either key instead of silently choosing one.
    vault
        .create(Data::KnownHost(KnownHost {
            hosts: "HOST.EXAMPLE".into(),
            key: old.to_openssh().unwrap(),
            ..KnownHost::default()
        }))
        .unwrap();
    let mut ambiguous = KnownTexts::of(&vault, external.clone()).known();
    assert_eq!(
        ambiguous.check("host.example", 22, &offered(old.clone())),
        Verdict::Changed
    );
    assert_eq!(
        ambiguous.check("host.example", 22, &offered(new.clone())),
        Verdict::Changed
    );
    let mut file_only = KnownTexts {
        openssh: format!("{external}\nhost.example {}", new.to_openssh().unwrap()),
        ..KnownTexts::default()
    }
    .known();
    assert_eq!(
        file_only.check("host.example", 22, &offered(old)),
        Verdict::Known
    );
    assert_eq!(
        file_only.check("host.example", 22, &offered(new)),
        Verdict::Known
    );
}

#[test]
fn rotation_retires_the_certified_old_subject_but_keeps_ca_validation() {
    use std::time::{SystemTime, UNIX_EPOCH};
    use vaelik_ssh::russh::keys::ssh_key::certificate::{Builder, CertType};
    let temp = tempfile::tempdir().unwrap();
    let app = App::open_as(temp.path(), Local::from_env()).unwrap();
    let (old, new, ca) = (
        key(71),
        key(72),
        PrivateKey::from(Ed25519Keypair::from_seed(&[73; 32])),
    );
    app.vault()
        .create(Data::KnownHost(KnownHost {
            hosts: "host.example".into(),
            key: ca.public_key().to_openssh().unwrap(),
            marker: Some(vaelik_vault::proto::Marker::CertAuthority),
            ..KnownHost::default()
        }))
        .unwrap();
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let certificate = |key: &PublicKey| {
        let mut builder =
            Builder::new([7; 16], key.key_data().clone(), now - 60, now + 3600).unwrap();
        builder.cert_type(CertType::Host).unwrap();
        builder.valid_principal("host.example").unwrap();
        PublicKeyOrCertificate::Certificate(builder.sign(&ca).unwrap())
    };
    app.rotate_host_key(
        "host.example",
        22,
        &new.to_openssh().unwrap(),
        &[old.to_openssh().unwrap()],
    )
    .unwrap();
    let mut known = KnownTexts::of(
        &app.vault(),
        format!("host.example {}", old.to_openssh().unwrap()),
    )
    .known();
    assert_eq!(
        known.check("host.example", 22, &certificate(&old)),
        Verdict::Revoked
    );
    assert!(matches!(
        known.check("host.example", 22, &certificate(&new)),
        Verdict::Certified { .. }
    ));
    // An unlisted subject signed by the configured CA remains valid;
    // a local pin does not replace the administrator's CA policy.
    assert!(matches!(
        known.check("host.example", 22, &certificate(&key(74))),
        Verdict::Certified { .. }
    ));
}

#[test]
fn rotation_cannot_report_success_for_an_explicitly_revoked_key() {
    let temp = tempfile::tempdir().unwrap();
    let app = App::open_as(temp.path(), Local::from_env()).unwrap();
    let revoked = key(81).to_openssh().unwrap();
    app.vault()
        .create(Data::KnownHost(KnownHost {
            hosts: "host.example".into(),
            key: revoked.clone(),
            marker: Some(vaelik_vault::proto::Marker::Revoked),
            ..KnownHost::default()
        }))
        .unwrap();
    let before = app.vault().known_hosts_text();
    assert!(
        app.rotate_host_key("host.example", 22, &revoked, &[])
            .is_err()
    );
    assert_eq!(app.vault().known_hosts_text(), before);
}

#[test]
fn refusing_a_plain_key_fallback_keeps_the_certificate_problem() {
    use vaelik_ssh::known_hosts::CertProblem;
    let local = Local::from_env();
    let hop = Plan::for_address(
        "host.example",
        None,
        None,
        vaelik_vault::proto::Protocol::Ssh,
        &local,
    )
    .hops
    .remove(0);
    let query = HostKeyQuery {
        host: hop.address.clone(),
        port: hop.port,
        key: key(91),
        verdict: Verdict::Unknown,
        known_types: vec![],
    };
    let refused = Mutex::new(Some(KeyRefusal::Query(Box::new(query))));
    let error = vaelik_ssh::Error::UntrustedHost(Verdict::BadCertificate(CertProblem::Untrusted));
    assert!(matches!(
        open_failure(&hop, &error, &refused, &KnownTexts::default()),
        Failure::BadCertificate {
            problem: CertProblem::Untrusted,
            ..
        }
    ));
}

/// With no room for more files, what OpenSSH's say is not known, and that
/// is not the same as their saying nothing. A missing one does say nothing.
#[cfg(unix)]
#[test]
fn known_hosts_that_could_not_be_opened_are_not_empty_ones() {
    use rustix::process::{Resource, Rlimit, getrlimit, setrlimit};
    const KNOWN: &str = "VAELIK_TEST_KNOWN_FILES";
    if std::env::var_os(KNOWN).is_none() {
        // In a process of its own: the limit is of all of it.
        let out = std::process::Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "connect::tests::known_hosts_that_could_not_be_opened_are_not_empty_ones",
                "--nocapture",
            ])
            .env(KNOWN, "1")
            .output()
            .unwrap();
        let said = String::from_utf8_lossy(&out.stdout);
        assert!(out.status.success() && said.contains("1 passed"), "{out:?}");
        return;
    }
    let temp = tempfile::tempdir().unwrap();
    let file = temp.path().join("known_hosts");
    std::fs::write(&file, "host.example ssh-ed25519 AAAA").unwrap();
    let files = [temp.path().join("missing"), file];
    let before = getrlimit(Resource::Nofile);
    let none = Rlimit {
        current: Some(3),
        maximum: before.maximum,
    };
    setrlimit(Resource::Nofile, none).unwrap();
    let read = read_known_files(&files);
    setrlimit(Resource::Nofile, before).unwrap();
    assert!(read.is_err(), "{read:?}");
    assert_eq!(
        read_known_files(&files).unwrap(),
        "host.example ssh-ed25519 AAAA"
    );
}

/// One byte that is not UTF-8 used to empty the file: the key that
/// changed was asked about as that of a new host.
#[test]
fn a_changed_key_is_one_whatever_the_comments_say() {
    let temp = tempfile::tempdir().unwrap();
    let file = temp.path().join("known_hosts");
    let line = |host: &str, key: &PublicKey| format!("{host} {}", key.to_openssh().unwrap());
    let mut bytes = b"# jos\xe9\n".to_vec();
    bytes.extend(line("host.example", &key(41)).as_bytes());
    bytes.extend(b" jos\xe9\n@revoked ");
    bytes.extend(line("*", &key(42)).as_bytes());
    std::fs::write(&file, bytes).unwrap();
    let read = read_known_files(&[file]).unwrap();
    let mut known = KnownHosts::parse(&read, Unknown::Reject);
    let mut verdict = |seed| known.check("host.example", 22, &offered(key(seed)));
    assert_eq!(verdict(41), Verdict::Known);
    assert_eq!(verdict(43), Verdict::Changed);
    assert_eq!(verdict(42), Verdict::Revoked);
}

/// What was connected and comes back while they cannot be read tries
/// again, instead of being given up on: there is room again in a moment.
#[cfg(unix)]
#[test]
fn known_hosts_that_cannot_be_read_are_a_passing_failure() {
    let temp = tempfile::tempdir().unwrap();
    let app = App::open_as(temp.path(), Local::from_env()).unwrap();
    // A link to itself: neither missing nor out of bounds.
    let file = temp.path().join("known_hosts");
    std::os::unix::fs::symlink(&file, &file).unwrap();
    let mut hop = Plan::for_address(
        "host.example",
        None,
        None,
        vaelik_vault::proto::Protocol::Ssh,
        &Local::from_env(),
    )
    .hops
    .remove(0);
    hop.known_hosts = vec![file.clone()];
    match known_hosts(&app.vault, &app.security, &hop) {
        Err(Failure::Network {
            message,
            cause: NetCause::KnownHosts,
            ..
        }) => assert!(message.contains(&*file.to_string_lossy()), "{message}"),
        _ => panic!("it is not known what they say"),
    }
    // The same right after the key was accepted, when they are read again.
    let refused = Mutex::new(Some(KeyRefusal::Unread("os error 24".into())));
    let error = vaelik_ssh::Error::UntrustedHost(Verdict::Unknown);
    assert!(matches!(
        open_failure(&hop, &error, &refused, &KnownTexts::default()),
        Failure::Network { cause: NetCause::KnownHosts, message, .. } if message == "os error 24"
    ));
}

#[test]
fn rotation_carries_custom_file_keys_and_is_atomic_on_failure() {
    let temp = tempfile::tempdir().unwrap();
    let app = App::open_as(temp.path(), Local::from_env()).unwrap();
    let (old, new) = (key(31), key(32));
    let line = format!(
        "[host.example]:2222,other.example {}",
        old.to_openssh().unwrap()
    );
    let file = temp.path().join("custom_known_hosts");
    std::fs::write(&file, &line).unwrap();
    let files = read_known_files(std::slice::from_ref(&file)).unwrap();
    let texts = KnownTexts::of(&app.vault(), files);
    let previous = texts.previous("host.example", 2222, &new);
    assert_eq!(previous[0].source, KeySource::OpenSsh);
    app.rotate_host_key(
        "host.example",
        2222,
        &new.to_openssh().unwrap(),
        &previous.iter().map(|p| p.key.clone()).collect::<Vec<_>>(),
    )
    .unwrap();
    let persisted = app.vault().known_hosts_text();
    let mut known = KnownHosts::parse(&format!("{persisted}\n{line}"), Unknown::Reject);
    assert_eq!(
        known.check("host.example", 2222, &offered(old.clone())),
        Verdict::Revoked
    );
    assert_eq!(
        known.check("host.example", 2222, &offered(new.clone())),
        Verdict::Known
    );
    assert_eq!(
        known.check("other.example", 22, &offered(old)),
        Verdict::Known
    );
    // Neither the file nor trust for a different port is rewritten.
    assert_eq!(
        known.check("host.example", 22, &offered(new.clone())),
        Verdict::Unknown
    );
    assert_eq!(std::fs::read_to_string(file).unwrap(), line);
    let conn = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
    conn.execute_batch("CREATE TABLE failures (n INTEGER); INSERT INTO failures VALUES (0); CREATE TRIGGER reject_second BEFORE INSERT ON items BEGIN UPDATE failures SET n=n+1; SELECT CASE WHEN (SELECT n FROM failures)=2 THEN RAISE(FAIL, 'second write failed') END; END;").unwrap();
    assert!(
        app.rotate_host_key("HOST.EXAMPLE", 2222, &key(33).to_openssh().unwrap(), &[])
            .is_err()
    );
    assert_eq!(app.vault().known_hosts_text(), persisted);
    drop(conn);
    drop(app);
    assert_eq!(
        Vault::open(&temp.path().join("vault.db"))
            .unwrap()
            .known_hosts_text(),
        persisted
    );
}

#[test]
fn rotation_revokes_residual_pattern_keys_for_only_the_selected_host() {
    let temp = tempfile::tempdir().unwrap();
    let app = App::open_as(temp.path(), Local::from_env()).unwrap();
    let (old, new) = (key(11), key(12));
    app.vault()
        .create(Data::KnownHost(KnownHost {
            hosts: "*.example.org,!excluded.example.org".into(),
            key: old.to_openssh().unwrap(),
            ..KnownHost::default()
        }))
        .unwrap();
    app.trust_host_key("Node.Example.org", 22, &new.to_openssh().unwrap())
        .unwrap();
    let mut known = KnownHosts::parse(&app.vault().known_hosts_text(), Unknown::Reject);
    assert_eq!(
        known.check("node.example.org", 22, &offered(old.clone())),
        Verdict::Revoked
    );
    assert_eq!(
        known.check("node.example.org", 22, &offered(new)),
        Verdict::Known
    );
    assert_eq!(
        known.check("other.example.org", 22, &offered(old.clone())),
        Verdict::Known
    );
    assert_eq!(
        known.check("excluded.example.org", 22, &offered(old)),
        Verdict::Unknown
    );
}
