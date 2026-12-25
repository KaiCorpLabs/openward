//! Termius's tables as a [`Bundle`].
//!
//! Each table is a database of its own (`hosts`, `groups`, `ssh_configs`,
//! `ssh_identities`, `keys`…). Records point at each other with
//! `{id, local_id}`: `id` once synced, `local_id` on this computer (the
//! primary key). A host points at an SSH config, which points at an
//! identity (directly, or through `ssh_config_identities`), which points
//! at a key; groups have an SSH config too, and their hosts inherit it.
//!
//! Text fields may be encrypted ([`super::crypto`]); records also carry
//! `content`, a JSON copy of those fields, used when a field is missing.
//! An identity without `is_visible` is one Termius made for a single host
//! or group: its user and key go into that host's settings.

use std::cell::Cell;
use std::collections::{BTreeMap, HashMap, HashSet};

use openward_proto::{ForwardKind, HostKeyPolicy, Marker, Proxy, ProxyServer, Settings};

use super::budget::Budget;
use super::crypto;
use super::idb::{Idb, Key, Record};
use super::v8::Value;
use crate::bundle::{
    Bundle, Group, Host, Identity, Ids, KeyRef, KnownHost, Missing, Snippet, StoredKey, Tunnel,
    Warning, WarningKind,
};

/// The tables a bundle is made of. Termius keeps others, such as the
/// history of connections, that may be far larger: nobody reads those.
pub(super) const TABLES: [&str; 14] = [
    "hosts",
    "groups",
    "ssh_configs",
    "telnet_configs",
    "ssh_config_identities",
    "ssh_identities",
    "keys",
    "proxies",
    "pf_rules",
    "snippets",
    "tags",
    "tag_hosts",
    "known_hosts",
    "host_chains",
];

/// A table's live records, decrypted on demand.
struct Table<'a> {
    records: Vec<Row<'a>>,
    by_id: HashMap<i64, usize>,
    by_local: HashMap<i64, usize>,
    /// The ids of the records that are there and do not open, on this
    /// computer and Termius's own.
    lost: HashSet<i64>,
    lost_ids: HashSet<i64>,
    /// Some could not even be read, so not all their ids are known.
    lost_any: bool,
}

struct Row<'a> {
    record: &'a Record,
    id: Option<i64>,
    local_id: Option<i64>,
    /// The decrypted `content` JSON, if any.
    content: Option<serde_json::Value>,
    /// It has a `content`, and it did not open.
    content_lost: bool,
    /// Some field that was asked for did not open.
    gap: Cell<bool>,
    budget: Budget,
}

/// What reading the fields of a record ran into.
#[derive(Default)]
struct Trouble {
    shared: usize,
}

/// Whether it is an item of a shared vault: those are encrypted with the
/// team's key.
pub(super) fn is_shared(record: &Value) -> bool {
    record.get("encrypted_with").is_some_and(|e| !e.is_unset())
}

impl<'a> Table<'a> {
    fn new(
        db: &'a Idb,
        name: &str,
        key: &[u8; 32],
        trouble: &mut Trouble,
        budget: &Budget,
    ) -> Result<Self, String> {
        let mut records = Vec::new();
        let mut lost = HashSet::new();
        let mut lost_ids = HashSet::new();
        let Some(database) = db.database(name) else {
            return Ok(Self {
                records,
                by_id: HashMap::new(),
                by_local: HashMap::new(),
                lost,
                lost_ids,
                lost_any: false,
            });
        };
        let unread = db.lost(database, None);
        for key in unread {
            budget.allocation(1, 32)?;
            lost.extend(local_id(key));
        }
        for record in db.records(database, None) {
            budget.allocation(1, 256)?;
            let v = &record.value;
            if v.get("status").and_then(Value::as_str) == Some("deleted") {
                continue;
            }
            if is_shared(v) {
                trouble.shared += 1;
                lost.extend(
                    v.get("local_id")
                        .and_then(Value::as_i64)
                        .or(local_id(&record.key)),
                );
                lost_ids.extend(v.get("id").and_then(Value::as_i64));
                continue;
            }
            if let Some(c) = v.get("content").and_then(Value::as_str) {
                // Includes decryption buffers and JSON's owned nodes, even
                // when the content is malformed and will be discarded.
                budget.buffer(c.len(), 64)?;
            }
            let sealed = v
                .get("content")
                .and_then(Value::as_str)
                .filter(|c| !c.is_empty());
            let content = sealed
                .and_then(|c| crypto::decrypt(key, c).ok())
                .and_then(|c| serde_json::from_str(&c).ok());
            records.push(Row {
                record,
                id: v.get("id").and_then(Value::as_i64),
                local_id: v
                    .get("local_id")
                    .and_then(Value::as_i64)
                    .or(local_id(&record.key)),
                content_lost: sealed.is_some() && content.is_none(),
                content,
                gap: Cell::new(false),
                budget: budget.clone(),
            });
        }
        // The newest version wins when an entity was written twice.
        let at = |r: &Row| {
            r.record
                .value
                .get("updated_at")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned()
        };
        for r in &records {
            budget.bytes(
                r.raw("updated_at")
                    .and_then(Value::as_str)
                    .map_or(0, str::len),
            )?;
        }
        records.sort_by_cached_key(|r| std::cmp::Reverse(at(r)));
        let mut seen_id = HashSet::new();
        let mut seen_local = HashSet::new();
        records.retain(|r| {
            r.id.is_none_or(|id| seen_id.insert(id))
                && r.local_id.is_none_or(|l| seen_local.insert(l))
        });
        // In the order they were made.
        records.sort_by_key(|r| (r.local_id.unwrap_or(i64::MAX), r.id));
        let mut by_id = HashMap::new();
        let mut by_local = HashMap::new();
        for (i, r) in records.iter().enumerate() {
            if let Some(id) = r.id {
                by_id.insert(id, i);
            }
            if let Some(l) = r.local_id {
                by_local.insert(l, i);
            }
        }
        Ok(Self {
            records,
            by_id,
            by_local,
            lost,
            lost_ids,
            lost_any: !unread.is_empty(),
        })
    }

    /// The record a `{id, local_id}` reference (or a bare number) points at.
    fn get(&self, reference: Option<&Value>) -> Option<&Row<'a>> {
        let (id, local) = ids(reference?);
        id.and_then(|id| self.by_id.get(&id))
            .or_else(|| local.and_then(|l| self.by_local.get(&l)))
            .map(|&i| &self.records[i])
    }

    /// Whether a reference points at a record that is there and does not
    /// open. One to a record that is gone points at nothing.
    fn is_lost(&self, reference: Option<&Value>) -> bool {
        let Some((id, local)) = reference.map(ids) else {
            return false;
        };
        if self.get(reference).is_some() || (id.is_none() && local.is_none()) {
            return false;
        }
        id.is_some_and(|id| self.lost_ids.contains(&id))
            || match local {
                Some(l) => self.lost.contains(&l),
                None => self.lost_any,
            }
    }
}

/// The `id` and `local_id` of a reference.
fn ids(reference: &Value) -> (Option<i64>, Option<i64>) {
    match reference {
        Value::Object(_) => (
            reference.get("id").and_then(Value::as_i64),
            reference.get("local_id").and_then(Value::as_i64),
        ),
        other => (other.as_i64(), None),
    }
}

/// A record's `local_id`, which is its primary key.
fn local_id(key: &Key) -> Option<i64> {
    match key {
        Key::Number(n) if n.fract() == 0.0 => Some(*n as i64),
        _ => None,
    }
}

impl Row<'_> {
    fn raw(&self, field: &str) -> Option<&Value> {
        self.record.value.get(field).filter(|v| !v.is_unset())
    }

    /// A text field, decrypted if it is encrypted; from `content` if the
    /// record has no such field. `None` when unset or empty; and when it
    /// did not open, which leaves a [`Self::gap`].
    fn text(&self, field: &str, key: &[u8; 32]) -> Option<String> {
        let mut closed = false;
        let text = self.look(field, key, &mut closed);
        self.miss(text.is_none() && closed);
        text
    }

    /// As [`Self::text`], for what does not come: nothing is missing
    /// without it.
    fn aside(&self, field: &str, key: &[u8; 32]) -> Option<String> {
        self.look(field, key, &mut false)
    }

    fn miss(&self, gap: bool) {
        if gap {
            self.gap.set(true);
        }
    }

    /// The text of a field, with `closed` set if something is where it
    /// would be and does not open.
    fn look(&self, field: &str, key: &[u8; 32], closed: &mut bool) -> Option<String> {
        self.budget.work(1).ok()?;
        // Charge every use of either representation, including a content
        // fallback after a direct encrypted field fails to decrypt.
        let text = |s: &str| {
            self.budget.buffer(s.len(), 8).ok()?;
            Some(s.to_owned())
        };
        let direct = match self.raw(field) {
            Some(Value::String(s)) => {
                self.budget.buffer(s.len(), 8).ok()?;
                if crypto::is_encrypted(s) {
                    let plain = crypto::decrypt(key, s).ok();
                    *closed = plain.is_none();
                    plain
                } else {
                    Some(s.clone())
                }
            }
            Some(Value::Int(n)) => {
                self.budget.bytes(32).ok()?;
                Some(n.to_string())
            }
            Some(_) => None,
            None => {
                *closed = self.content_lost;
                None
            }
        };
        direct
            .or_else(|| match self.content.as_ref()?.get(field)? {
                serde_json::Value::String(s) => {
                    // Its copy is there, even if there is nothing in it.
                    *closed = false;
                    text(s)
                }
                serde_json::Value::Number(n) => {
                    self.budget.bytes(32).ok()?;
                    Some(n.to_string())
                }
                _ => None,
            })
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty())
    }

    fn number(&self, field: &str, key: &[u8; 32]) -> Option<i64> {
        self.budget.work(1).ok()?;
        if let Some(s) = self.raw(field).and_then(Value::as_str) {
            self.budget.bytes(s.len()).ok()?;
        }
        match self.raw(field) {
            Some(v) if v.as_i64().is_some() => v.as_i64(),
            _ => {
                let mut closed = false;
                let number = self
                    .look(field, key, &mut closed)
                    .and_then(|t| t.parse().ok())
                    .or_else(|| self.content.as_ref()?.get(field)?.as_i64());
                self.miss(number.is_none() && closed);
                number
            }
        }
    }

    fn flag(&self, field: &str) -> Option<bool> {
        let raw = self.raw(field);
        let flag = raw
            .and_then(Value::as_bool)
            .or_else(|| self.content.as_ref()?.get(field)?.as_bool());
        self.miss(flag.is_none() && raw.is_none() && self.content_lost);
        flag
    }

    /// The entity's id for `imported.id`: Termius's own once synced, else
    /// this computer's.
    fn key(&self) -> String {
        match (self.id, self.local_id) {
            (Some(id), _) => format!("id:{id}"),
            (None, Some(l)) => format!("local:{l}"),
            (None, None) => String::from("unknown"),
        }
    }
}

/// The id of a bundle item: `id:…|local:…` once synced, so an item first
/// imported with only its local id is still recognized; see
/// [`crate::bundle::alternatives`].
fn both(row: &Row) -> String {
    match (row.id, row.local_id) {
        (Some(id), Some(l)) => format!("id:{id}|local:{l}"),
        _ => row.key(),
    }
}

/// Reads Termius's tables with its local key.
pub fn bundle(db: &Idb, key: &[u8; 32]) -> Result<Bundle, String> {
    bundle_with_budget(db, key, &Budget::default())
}

pub(super) fn bundle_with_budget(
    db: &Idb,
    key: &[u8; 32],
    budget: &Budget,
) -> Result<Bundle, String> {
    let mut trouble = Trouble::default();
    let mut t = |name| {
        debug_assert!(TABLES.contains(&name), "{name} is not read");
        Table::new(db, name, key, &mut trouble, budget)
    };
    let hosts = t("hosts")?;
    let groups = t("groups")?;
    let configs = t("ssh_configs")?;
    let telnets = t("telnet_configs")?;
    let config_identities = t("ssh_config_identities")?;
    let identities = t("ssh_identities")?;
    let keys = t("keys")?;
    let proxies = t("proxies")?;
    let rules = t("pf_rules")?;
    let snippets = t("snippets")?;
    let tags = t("tags")?;
    let tag_hosts = t("tag_hosts")?;
    let known = t("known_hosts")?;
    let chains = t("host_chains")?;
    drop(t);

    let mut out = Bundle::default();
    if trouble.shared > 0 {
        out.warnings.push(Warning::general(WarningKind::Shared {
            count: trouble.shared,
        }));
    }
    if !chains.records.is_empty() {
        out.warnings.push(Warning::general(WarningKind::HostChain));
    }

    // Keys, and the identities that have a name.
    let mut stored = HashSet::new();
    let mut closed_keys = HashSet::new();
    for k in &keys.records {
        budget.work(1)?;
        let Some(private_key) = k.text("private_key", key) else {
            if k.gap.get() {
                closed_keys.insert(both(k));
            }
            continue;
        };
        let passphrase = k.aside("passphrase", key);
        if passphrase.is_some() {
            out.passphrases += 1;
        }
        stored.insert(both(k));
        out.keys.push(StoredKey {
            id: both(k),
            label: k.text("label", key).unwrap_or_else(|| "Termius".into()),
            private_key: private_key.into(),
            passphrase: passphrase.map(Into::into),
        });
    }
    let key_ref = |identity: &Row| -> Vec<KeyRef> {
        keys.get(identity.raw("ssh_key"))
            .map(both)
            .filter(|id| stored.contains(id))
            .map(KeyRef::Stored)
            .into_iter()
            .collect()
    };
    let visible = |i: &Row| i.flag("is_visible").unwrap_or(false) && i.text("label", key).is_some();
    // Of an identity whose fields have been read: whether one of them, or
    // its key, did not open.
    let partial = |i: &Row| {
        let its_key = i.raw("ssh_key");
        i.gap.get()
            || keys.is_lost(its_key)
            || keys
                .get(its_key)
                .is_some_and(|k| closed_keys.contains(&both(k)))
    };
    for i in &identities.records {
        budget.work(1)?;
        if i.aside("password", key).is_some() {
            out.passwords += 1;
        }
        if visible(i) {
            let user = i.text("username", key);
            out.identities.push(Identity {
                id: both(i),
                label: i.text("label", key).unwrap_or_default(),
                user,
                keys: key_ref(i),
                incomplete: partial(i),
            });
        }
    }

    // The identity of each config that has it through the join table: the
    // first one that is still there. And the configs that had one that
    // does not open.
    let mut linked: HashMap<String, &Row> = HashMap::new();
    let mut unlinked = HashSet::new();
    for join in &config_identities.records {
        budget.work(1)?;
        let Some(config) = configs.get(join.raw("ssh_config")) else {
            continue;
        };
        let identity = join.raw("identity");
        if let Some(identity) = identities.get(identity) {
            linked.entry(config.key()).or_insert(identity);
        } else if identities.is_lost(identity) {
            unlinked.insert(config.key());
        }
    }

    // An SSH config as settings, and its identity: a named one, or its
    // user and key.
    struct Config {
        settings: Settings,
        identity: Option<String>,
        keys: Vec<KeyRef>,
        /// What of it does not come, to be said of whoever has it.
        said: Vec<WarningKind>,
        /// Some of it, or of what it points at, did not open.
        incomplete: bool,
    }
    let config = |reference: Option<&Value>| -> Result<Config, String> {
        budget.work(1)?;
        let mut c = Config {
            settings: Settings::default(),
            identity: None,
            keys: Vec::new(),
            said: Vec::new(),
            incomplete: configs.is_lost(reference),
        };
        let Some(row) = configs.get(reference) else {
            return Ok(c);
        };
        let s = &mut c.settings;
        if let Some(port) = row.number("port", key) {
            match u16::try_from(port) {
                Ok(p) if p > 0 => s.port = Some(p),
                _ => c.said.push(WarningKind::BadValue {
                    field: "port".into(),
                    value: port.to_string(),
                }),
            }
        }
        if let Some(on) = row.flag("agent_forwarding") {
            s.agent_forward = Some(on);
        }
        if row.flag("strict_host_key_check") == Some(true) {
            s.host_key_policy = Some(HostKeyPolicy::Strict);
        }
        if let Some(secs) = row.number("keep_alive_packages", key)
            && let Ok(secs) = u32::try_from(secs)
            && secs > 0
        {
            s.keepalive_secs = Some(secs);
        }
        if let Some(env) = row.text("env_variables", key) {
            budget.buffer(env.len(), 64)?;
            let vars = env_variables(&env);
            if !vars.is_empty() {
                s.env = Some(vars);
            }
        }
        let through = row.raw("proxycommand");
        c.incomplete |= proxies.is_lost(through);
        if let Some(p) = proxies.get(through) {
            match proxy(p, key, &identities) {
                Ok(p) => s.proxy = Some(p),
                Err(kind) => c.said.push(WarningKind::Unsupported(kind)),
            }
            let by = p.raw("identity");
            c.incomplete |= p.gap.get()
                || identities.is_lost(by)
                || identities.get(by).is_some_and(|i| i.gap.get());
        }
        let own = row.raw("identity");
        let identity = identities
            .get(own)
            .or_else(|| linked.get(&row.key()).copied());
        c.incomplete |= identities.is_lost(own)
            || identity.is_none() && (config_identities.lost_any || unlinked.contains(&row.key()));
        if let Some(i) = identity {
            if i.raw("hardware_key").is_some() {
                c.said.push(WarningKind::Unsupported(Missing::HardwareKey));
            }
            if visible(i) {
                c.identity = Some(both(i));
            } else {
                s.user = i.text("username", key);
                c.keys = key_ref(i);
            }
            c.incomplete |= partial(i);
        }
        if row.flag("use_mosh") == Some(true) {
            c.said.push(WarningKind::Mosh);
        }
        if row.raw("startup_snippet").is_some() {
            c.said.push(WarningKind::StartupCommand);
        }
        c.incomplete |= row.gap.get();
        budget.work(0)?;
        Ok(c)
    };

    // Each group's parent, and whether it is incomplete itself.
    let mut lineage: HashMap<String, (Option<String>, bool)> = HashMap::new();
    for g in &groups.records {
        budget.work(1)?;
        let name = g.text("label", key).unwrap_or_else(|| "Termius".into());
        let id = both(g);
        let c = config(g.raw("ssh_config"))?;
        let said = c.said.into_iter().map(|w| Warning::about(&id, &name, w));
        out.warnings.extend(said);
        let parent = groups.get(g.raw("parent_group")).map(both);
        let unplaced = groups.is_lost(g.raw("parent_group"));
        let incomplete = c.incomplete || g.gap.get() || unplaced;
        lineage.insert(id.clone(), (parent.clone(), incomplete));
        out.groups.push(Group {
            id,
            name,
            parent,
            settings: c.settings,
            identity: c.identity,
            keys: c.keys,
            incomplete,
            unplaced,
        });
    }

    let mut host_tags: HashMap<String, Vec<String>> = HashMap::new();
    for th in &tag_hosts.records {
        budget.work(1)?;
        if let (Some(h), Some(tag)) = (hosts.get(th.raw("host")), tags.get(th.raw("tag")))
            && let Some(label) = tag.text("label", key)
        {
            host_tags.entry(both(h)).or_default().push(label);
        }
    }

    let mut ids = Ids::default();
    for h in &hosts.records {
        budget.work(1)?;
        let id = ids.unique(both(h));
        let address = h.text("address", key).map(|a| expand_packed_ipv4(&a));
        let label = h
            .text("label", key)
            .or_else(|| address.clone())
            .unwrap_or_else(|| "Termius".into());
        let ssh = h.raw("ssh_config");
        let mut c = config(ssh)?;
        // A Telnet config and no SSH one, not even one that does not open:
        // Telnet, on the port its config says (`telnet_configs`, when the
        // table is there).
        let telnet = h.raw("telnet_config");
        if telnet.is_some() && configs.get(ssh).is_none() && !configs.is_lost(ssh) {
            let row = telnets.get(telnet);
            c.settings.protocol = Some(openward_proto::Protocol::Telnet);
            c.settings.port = row
                .and_then(|t| t.number("port", key))
                .and_then(|p| u16::try_from(p).ok())
                .filter(|&p| p > 0);
            c.incomplete |= telnets.is_lost(telnet) || row.is_some_and(|t| t.gap.get());
        }
        // It has what its groups have: what they lack, it lacks.
        let group = groups.get(h.raw("group")).map(both);
        let unplaced = groups.is_lost(h.raw("group"));
        let mut incomplete = c.incomplete || h.gap.get() || unplaced;
        let mut above = group.as_ref();
        for _ in 0..groups.records.len() {
            let Some((parent, partial)) = above.and_then(|id| lineage.get(id)) else {
                break;
            };
            budget.work(1)?;
            incomplete |= partial;
            if incomplete {
                break;
            }
            above = parent.as_ref();
        }
        // Without an address it does not come, and says so itself.
        if incomplete && address.is_some() {
            c.said.push(WarningKind::Incomplete);
        }
        let said = c.said.into_iter().map(|w| Warning::about(&id, &label, w));
        out.warnings.extend(said);
        let mut host_tags = host_tags.remove(&both(h)).unwrap_or_default();
        host_tags.sort();
        out.hosts.push(Host {
            id,
            label,
            address: address.unwrap_or_default(),
            group,
            settings: c.settings,
            identity: c.identity,
            keys: c.keys,
            tags: host_tags,
            incomplete,
            unplaced,
            ..Host::default()
        });
    }

    for r in &rules.records {
        budget.work(1)?;
        let Some(host) = hosts.get(r.raw("host")).map(both) else {
            continue;
        };
        let known = match r
            .text("pf_type", key)
            .unwrap_or_default()
            .to_ascii_lowercase()
        {
            t if t.starts_with("remote") => Some(ForwardKind::Remote),
            t if t.starts_with("dynamic") => Some(ForwardKind::Dynamic),
            t if t.starts_with("local") || t.is_empty() => Some(ForwardKind::Local),
            _ => None,
        };
        let kind = known.unwrap_or(ForwardKind::Local);
        let dynamic = kind == ForwardKind::Dynamic;
        let port = |field| {
            let port = r.number(field, key);
            port.and_then(|p| u16::try_from(p).ok())
        };
        let listen_port = port("local_port");
        let listen_address = r
            .text("bound_address", key)
            .filter(|a| a != "127.0.0.1" && a != "localhost");
        let dest_host = (!dynamic).then(|| r.text("hostname", key)).flatten();
        let dest_port = (!dynamic).then(|| port("remote_port")).flatten();
        // Where it goes is not to be guessed: without a port,
        // [`Bundle::normalize`] leaves it out and says so. Its label does
        // not count.
        let clear = known.is_some() && !r.gap.get();
        out.tunnels.push(Tunnel {
            host,
            label: r.text("label", key).unwrap_or_default(),
            kind,
            listen_address,
            listen_port: listen_port.filter(|_| clear).unwrap_or(0),
            dest_host,
            dest_port,
            autostart: false,
        });
    }

    for s in &snippets.records {
        budget.work(1)?;
        let script = s.text("script", key);
        if script.is_none() && !s.gap.get() {
            continue;
        }
        // One that did not open goes on without it: [`Bundle::normalize`]
        // leaves it out and says so.
        let script = script.unwrap_or_default();
        out.snippets.push(Snippet {
            id: both(s),
            label: s
                .text("label", key)
                .unwrap_or_else(|| script.lines().next().unwrap_or_default().to_owned()),
            script,
        });
    }

    let mut unread = 0;
    for k in &known.records {
        budget.work(1)?;
        let (hosts, public) = (k.text("hostnames", key), k.text("key", key));
        // One not understood is not a server's plain key: it may say not
        // to trust it.
        let marker = match k.text("marker", key).as_deref() {
            None => Some(None),
            Some("@cert-authority" | "cert-authority") => Some(Some(Marker::CertAuthority)),
            Some("@revoked" | "revoked") => Some(Some(Marker::Revoked)),
            Some(_) => None,
        };
        let Some(marker) = marker.filter(|_| !k.gap.get()) else {
            unread += 1;
            continue;
        };
        let (Some(hosts), Some(public)) = (hosts, public) else {
            continue;
        };
        out.known_hosts.push(KnownHost {
            id: both(k),
            hosts,
            key: public,
            marker,
            comment: k.text("comment", key),
        });
    }
    if unread > 0 {
        out.warnings.push(Warning::general(WarningKind::Unreadable {
            count: unread,
            why: "known hosts".into(),
        }));
    }
    budget.work(0)?;
    Ok(out)
}

/// A proxy of an SSH config: HTTP or SOCKS (any version here is 5).
fn proxy(row: &Row, key: &[u8; 32], identities: &Table) -> Result<Proxy, Missing> {
    let kind = row
        .text("type", key)
        .unwrap_or_default()
        .to_ascii_lowercase();
    let host = row.text("hostname", key).ok_or(Missing::IncompleteProxy)?;
    let port = row
        .number("port", key)
        .and_then(|p| u16::try_from(p).ok())
        .ok_or(Missing::IncompleteProxy)?;
    let user = identities
        .get(row.raw("identity"))
        .and_then(|i| i.text("username", key));
    let server = ProxyServer {
        host,
        port,
        user,
        extra: Default::default(),
    };
    if kind.contains("socks") {
        Ok(Proxy::Socks5(server))
    } else if kind.contains("http") {
        Ok(Proxy::Http(server))
    } else {
        Err(Missing::Proxy(kind))
    }
}

/// `{"NAME": "value"}`, or a list of `{name, value}`.
fn env_variables(text: &str) -> BTreeMap<String, String> {
    let mut out = BTreeMap::new();
    match serde_json::from_str::<serde_json::Value>(text) {
        Ok(serde_json::Value::Object(map)) => {
            for (k, v) in map {
                if let Some(v) = v.as_str() {
                    out.insert(k, v.to_owned());
                }
            }
        }
        Ok(serde_json::Value::Array(items)) => {
            for item in items {
                if let (Some(k), Some(v)) = (
                    item.get("name").and_then(|v| v.as_str()),
                    item.get("value").and_then(|v| v.as_str()),
                ) {
                    out.insert(k.to_owned(), v.to_owned());
                }
            }
        }
        _ => {}
    }
    out
}

/// Termius stores some IPv4 addresses as a 32-bit number.
fn expand_packed_ipv4(address: &str) -> String {
    match address.parse::<u32>() {
        Ok(n) if address.len() > 3 => std::net::Ipv4Addr::from(n).to_string(),
        _ => address.to_owned(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn packed_addresses_and_plain_ones() {
        assert_eq!(expand_packed_ipv4("3221226008"), "192.0.2.24");
        assert_eq!(expand_packed_ipv4("web-1.example.com"), "web-1.example.com");
        assert_eq!(expand_packed_ipv4("10.0.0.1"), "10.0.0.1");
    }

    #[test]
    fn env_variables_in_both_shapes() {
        let want: BTreeMap<String, String> = [("LANG".to_owned(), "es_ES.UTF-8".to_owned())].into();
        assert_eq!(env_variables(r#"{"LANG": "es_ES.UTF-8"}"#), want);
        assert_eq!(
            env_variables(r#"[{"name": "LANG", "value": "es_ES.UTF-8"}]"#),
            want
        );
        assert!(env_variables("{}").is_empty());
    }

    #[test]
    fn a_failed_direct_field_cannot_bypass_the_content_copy_budget() {
        let record = Record {
            key: Key::Number(1.0),
            value: Value::Object(
                [(
                    "label".into(),
                    Value::String(crypto::encrypt(&[1; 32], &[2; 24], "wrong key")),
                )]
                .into(),
            ),
        };
        let budget = Budget::limited(10_000, 100, 10);
        let row = Row {
            record: &record,
            id: Some(1),
            local_id: None,
            content: Some(serde_json::json!({"label": "x".repeat(2000)})),
            content_lost: false,
            gap: Cell::new(false),
            budget: budget.clone(),
        };
        assert!(row.text("label", &[3; 32]).is_none());
        assert!(budget.exhausted());
    }
    /// A key that is not Termius's: what it encrypts does not open.
    fn sealed(text: &str) -> Value {
        Value::String(crypto::encrypt(&[7; 32], &[1; 24], text))
    }

    /// A record by its primary key; without a value, one that does not
    /// open.
    type Kept = (i64, Option<Value>);

    /// These tables as a bundle.
    fn read(tables: Vec<(&str, Vec<Kept>)>) -> Bundle {
        use super::super::{fixture, idb};
        let dir = tempfile::tempdir().unwrap();
        let tables: Vec<(&str, fixture::Records)> = tables
            .into_iter()
            .map(|(name, records)| {
                let records = records
                    .into_iter()
                    .map(|(id, value)| match value {
                        Some(v) => (id, fixture::stored(&v)),
                        None => (id, vec![1, 0xff, 20]),
                    })
                    .collect();
                (name, records)
            })
            .collect();
        fixture::write(dir.path(), &tables);
        bundle(&idb::read(dir.path()).unwrap(), &fixture::KEY).unwrap()
    }

    /// A synced record with these fields.
    fn record(id: i64, fields: Vec<(&str, Value)>) -> Kept {
        let mut all = vec![("id", Value::Int(id)), ("local_id", Value::Int(id))];
        all.extend(fields);
        (id, Some(super::super::fixture::object(all)))
    }

    fn host(id: i64, label: &str, fields: Vec<(&str, Value)>) -> Kept {
        use super::super::fixture::enc;
        let mut all = vec![
            ("label", enc(label)),
            ("address", enc(&format!("{label}.example.com"))),
        ];
        all.extend(fields);
        record(id, all)
    }

    /// The labels of the hosts it marks, which are also those it warns of.
    fn incomplete(b: &Bundle) -> Vec<&str> {
        let marked: Vec<_> = b.hosts.iter().filter(|h| h.incomplete).collect();
        let warned: Vec<_> = b
            .warnings
            .iter()
            .filter(|w| w.kind == WarningKind::Incomplete)
            .map(|w| w.item.as_deref().unwrap())
            .collect();
        assert_eq!(
            warned,
            marked.iter().map(|h| h.id.as_str()).collect::<Vec<_>>()
        );
        marked.iter().map(|h| h.label.as_str()).collect()
    }

    #[test]
    fn a_lost_config_marks_its_hosts() {
        use super::super::fixture::{object, reference};
        let telnet = object(vec![("port", Value::Int(23))]);
        let b = read(vec![
            (
                "hosts",
                vec![
                    host(1, "lost", vec![("ssh_config", reference(1))]),
                    host(2, "whole", vec![("ssh_config", reference(2))]),
                    // Its config was deleted: Termius has nothing of it.
                    host(3, "gone", vec![("ssh_config", reference(3))]),
                    host(4, "none", vec![("ssh_config", Value::Null)]),
                    // Not taken for a Telnet one because its SSH config is
                    // the one that does not open.
                    host(
                        5,
                        "both",
                        vec![
                            ("ssh_config", reference(1)),
                            ("telnet_config", reference(1)),
                        ],
                    ),
                    host(6, "bare", vec![("ssh_config", Value::Int(9))]),
                ],
            ),
            (
                "ssh_configs",
                vec![
                    (1, None),
                    record(2, vec![("port", Value::Int(2200))]),
                    record(3, vec![("status", Value::String("deleted".into()))]),
                ],
            ),
            ("telnet_configs", vec![(1, Some(telnet))]),
        ]);
        // A bare reference has no local id: it may be the lost one.
        assert_eq!(incomplete(&b), ["lost", "both", "bare"]);
        let both = b.hosts.iter().find(|h| h.label == "both").unwrap();
        assert_eq!(both.settings.protocol, None);
    }

    #[test]
    fn a_redundant_content_that_does_not_open_marks_nothing() {
        use super::super::fixture::{enc, reference};
        let all = || {
            vec![
                ("port", Value::Int(2200)),
                ("agent_forwarding", Value::Bool(false)),
                ("strict_host_key_check", Value::Bool(false)),
                ("keep_alive_packages", Value::Int(30)),
                ("env_variables", enc("")),
                ("use_mosh", Value::Bool(false)),
                ("content", sealed(r#"{"port": 2200}"#)),
            ]
        };
        let mut without_port = all();
        without_port.remove(0);
        let b = read(vec![
            (
                "hosts",
                vec![
                    host(1, "whole", vec![("ssh_config", reference(1))]),
                    host(2, "missing", vec![("ssh_config", reference(2))]),
                    host(3, "plain", vec![("ssh_config", reference(3))]),
                ],
            ),
            (
                "ssh_configs",
                vec![
                    record(1, all()),
                    // Whether it had a port is in what does not open.
                    record(2, without_port),
                    // No port and nothing closed: it has none.
                    record(3, vec![]),
                ],
            ),
        ]);
        assert_eq!(incomplete(&b), ["missing"]);
    }

    #[test]
    fn a_group_that_lost_its_port_marks_what_is_in_it() {
        use super::super::fixture::{enc, reference};
        let group = |id: i64, label: &str, parent: Value, config: Value| {
            record(
                id,
                vec![
                    ("label", enc(label)),
                    ("parent_group", parent),
                    ("ssh_config", config),
                ],
            )
        };
        let b = read(vec![
            (
                "hosts",
                vec![
                    host(1, "inside", vec![("group", reference(2))]),
                    host(2, "beside", vec![("group", reference(3))]),
                    host(3, "alone", vec![]),
                ],
            ),
            (
                "groups",
                vec![
                    group(1, "Producción", Value::Null, reference(1)),
                    group(2, "Web", reference(1), Value::Null),
                    group(3, "Pruebas", Value::Null, Value::Null),
                ],
            ),
            (
                "ssh_configs",
                vec![record(1, vec![("port", sealed("2222"))])],
            ),
        ]);
        assert_eq!(incomplete(&b), ["inside"]);
        // The group says it of itself alone.
        let marked: Vec<_> = b.groups.iter().map(|g| g.incomplete).collect();
        assert_eq!(marked, [true, false, false]);
    }

    /// Its user and its key are as much a part of a host as its port.
    #[test]
    fn a_lost_login_marks_its_hosts() {
        use super::super::fixture::{enc, reference, text};
        let b = read(vec![
            (
                "hosts",
                vec![
                    host(1, "no-user", vec![("ssh_config", reference(1))]),
                    host(2, "no-key", vec![("ssh_config", reference(2))]),
                    host(3, "no-identity", vec![("ssh_config", reference(3))]),
                    host(4, "linked", vec![("ssh_config", reference(4))]),
                    host(5, "no-password", vec![("ssh_config", reference(5))]),
                    host(6, "team", vec![("ssh_config", reference(6))]),
                    host(7, "nobody", vec![("ssh_config", reference(7))]),
                ],
            ),
            (
                "ssh_configs",
                vec![
                    record(1, vec![("identity", reference(1))]),
                    record(2, vec![("identity", reference(2))]),
                    record(3, vec![("identity", reference(3))]),
                    record(4, vec![]),
                    record(5, vec![("identity", reference(5))]),
                    record(6, vec![("identity", reference(6))]),
                    record(7, vec![]),
                ],
            ),
            (
                "ssh_identities",
                vec![
                    record(1, vec![("username", sealed("ops"))]),
                    record(2, vec![("username", enc("ops")), ("ssh_key", reference(1))]),
                    (3, None),
                    // Passwords never come: nothing is missing.
                    record(5, vec![("username", enc("ops")), ("password", sealed("x"))]),
                    // Of a shared vault.
                    record(6, vec![("encrypted_with", text("team-key"))]),
                ],
            ),
            (
                "ssh_config_identities",
                vec![record(
                    1,
                    vec![("ssh_config", reference(4)), ("identity", reference(3))],
                )],
            ),
            (
                "keys",
                vec![record(1, vec![("private_key", sealed("fixture"))])],
            ),
        ]);
        assert_eq!(
            incomplete(&b),
            ["no-user", "no-key", "no-identity", "linked", "team"]
        );
    }

    /// What is lost is told apart from what it is in.
    #[test]
    fn only_a_lost_group_leaves_its_hosts_unplaced() {
        use super::super::fixture::{enc, reference};
        let b = read(vec![
            (
                "hosts",
                vec![
                    host(1, "inside", vec![("group", reference(1))]),
                    host(2, "lost", vec![("group", reference(3))]),
                    host(3, "no-port", vec![("ssh_config", reference(1))]),
                ],
            ),
            (
                "groups",
                vec![
                    record(
                        1,
                        vec![("label", enc("Web")), ("parent_group", reference(3))],
                    ),
                    record(2, vec![("label", enc("Top")), ("ssh_config", reference(1))]),
                    (3, None),
                ],
            ),
            (
                "ssh_configs",
                vec![record(1, vec![("port", sealed("2222"))])],
            ),
        ]);
        assert_eq!(incomplete(&b), ["inside", "lost", "no-port"]);
        let unplaced: Vec<_> = b.hosts.iter().map(|h| h.unplaced).collect();
        assert_eq!(unplaced, [false, true, false]);
        let groups: Vec<_> = b
            .groups
            .iter()
            .map(|g| (g.incomplete, g.unplaced))
            .collect();
        assert_eq!(groups, [(true, true), (true, false)]);
    }

    /// A remote forward does not come in as a local one, nor is one lost
    /// without a word.
    #[test]
    fn a_tunnel_with_something_that_does_not_open_is_said() {
        use super::super::fixture::{enc, reference, text};
        let rule = |id: i64, label: &str, changed: Vec<(&str, Value)>| {
            let mut all = vec![
                ("host", reference(1)),
                ("label", enc(label)),
                ("pf_type", enc("Remote Rule")),
                ("bound_address", enc("127.0.0.1")),
                ("local_port", enc("8080")),
                ("hostname", enc("10.0.0.2")),
                ("remote_port", Value::Int(80)),
            ];
            for (field, value) in changed {
                all.retain(|(f, _)| *f != field);
                all.push((field, value));
            }
            record(id, all)
        };
        let mut b = read(vec![
            ("hosts", vec![host(1, "web", vec![])]),
            (
                "pf_rules",
                vec![
                    rule(1, "whole", vec![]),
                    rule(2, "type", vec![("pf_type", sealed("Remote Rule"))]),
                    rule(3, "port", vec![("local_port", sealed("8080"))]),
                    rule(4, "big", vec![("local_port", Value::Int(70_000))]),
                    rule(5, "address", vec![("bound_address", sealed("0.0.0.0"))]),
                    rule(6, "other", vec![("pf_type", text("Sideways"))]),
                    // What it is called is not where it goes.
                    rule(7, "", vec![("label", sealed("name"))]),
                ],
            ),
        ]);
        b.normalize();
        let brought: Vec<_> = b
            .tunnels
            .iter()
            .map(|t| (t.label.as_str(), t.kind, t.listen_port))
            .collect();
        let remote = |name| (name, ForwardKind::Remote, 8080);
        assert_eq!(brought, ["whole", ""].map(remote));
        let id = &b.hosts[0].id;
        let broken = |name: &str| Warning::about(id, name, WarningKind::BrokenTunnel);
        assert_eq!(
            b.warnings,
            ["type", "port", "big", "address", "other"].map(broken)
        );
    }

    #[test]
    fn snippets_and_known_hosts_that_do_not_open_are_counted() {
        use super::super::fixture::{enc, text};
        let known = |id: i64, changed: Vec<(&str, Value)>| {
            let mut all = vec![
                ("hostnames", enc("web.example.com")),
                ("key", enc("ssh-ed25519 AAAA")),
            ];
            for (field, value) in changed {
                all.retain(|(f, _)| *f != field);
                all.push((field, value));
            }
            record(id, all)
        };
        let mut b = read(vec![
            (
                "snippets",
                vec![
                    record(1, vec![("label", enc("fine")), ("script", enc("uptime"))]),
                    record(
                        2,
                        vec![("label", enc("lost")), ("script", sealed("uptime"))],
                    ),
                    // Termius has nothing in it.
                    record(3, vec![("label", enc("empty"))]),
                ],
            ),
            (
                "known_hosts",
                vec![
                    known(1, vec![("comment", sealed("x"))]),
                    known(2, vec![("key", sealed("ssh-ed25519 AAAA"))]),
                    known(3, vec![("hostnames", sealed("db.example.com"))]),
                    known(4, vec![("marker", sealed("@revoked"))]),
                    known(5, vec![("marker", text("@distrusted"))]),
                    known(6, vec![("marker", text("@revoked"))]),
                ],
            ),
        ]);
        b.normalize();
        let snippets: Vec<_> = b.snippets.iter().map(|s| s.label.as_str()).collect();
        assert_eq!(snippets, ["fine"]);
        let known: Vec<_> = b.known_hosts.iter().map(|k| k.marker).collect();
        assert_eq!(known, [None, Some(Marker::Revoked)]);
        let unread = |count, why: &str| {
            let why = why.to_owned();
            Warning::general(WarningKind::Unreadable { count, why })
        };
        assert_eq!(
            b.warnings,
            [
                unread(4, "known hosts"),
                unread(1, "snippets without a script")
            ]
        );
    }
}
