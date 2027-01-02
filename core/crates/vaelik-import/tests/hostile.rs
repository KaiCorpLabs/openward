//! What another program's files may hold, and what someone may hand over
//! as one: any bytes are read or refused, never a panic, a hang or memory
//! without end.

use proptest::prelude::*;
use vaelik_import::detect::TermiusKey;
use vaelik_import::ssh_config::{Location, MAX_INCLUDED, Paths, SshConfig, Warning};
use vaelik_import::{csv, detect, mobaxterm, putty, securecrt, tabby};

/// Text that looks a little like each format, so the parsers get past
/// their first checks: their own words, separators and arbitrary text.
fn shaped(words: &'static [&'static str]) -> impl Strategy<Value = String> {
    let piece = prop_oneof![
        proptest::sample::select(words).prop_map(str::to_owned),
        "[ -~]{0,12}",
        Just("\n".to_owned()),
        Just("\r\n".to_owned()),
        "[\\u{0}-\\u{ffff}]{0,4}",
    ];
    proptest::collection::vec(piece, 0..64).prop_map(|p| p.concat())
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(256))]

    #[test]
    fn any_bytes_are_read_or_refused(bytes in proptest::collection::vec(any::<u8>(), 0..2048)) {
        let _ = putty::from_reg(&bytes);
        let _ = securecrt::from_xml(&bytes);
        let _ = mobaxterm::parse(&bytes);
        let _ = tabby::parse(&bytes);
        let _ = csv::parse(&bytes);
        let text = String::from_utf8_lossy(&bytes);
        let home = tempfile::tempdir().unwrap();
        let _ = SshConfig::parse(&text, &home.path().join("config"), &Paths::new(home.path()));
    }

    #[test]
    fn putty_like_text(text in shaped(&[
        "Windows Registry Editor Version 5.00", "REGEDIT4",
        "[HKEY_CURRENT_USER\\Software\\SimonTatham\\PuTTY\\Sessions\\a]",
        "\"HostName\"=\"", "\"PortNumber\"=dword:", "\"UserName\"=\"", "=", "\"",
    ])) {
        let _ = putty::from_reg(text.as_bytes());
    }

    #[test]
    fn securecrt_like_text(text in shaped(&[
        "<?xml version=\"1.0\"?>", "<VanDyke>", "<key name=\"Sessions\">", "<key name=\"",
        "<string name=\"Hostname\">", "<dword name=\"[SSH2] Port\">", "</string>", "</key>",
        "</dword>", "\">", "&amp;", "&#", "<!--", "-->",
    ])) {
        let _ = securecrt::from_xml(text.as_bytes());
    }

    #[test]
    fn mobaxterm_like_text(text in shaped(&[
        "[Bookmarks]", "[Bookmarks_1]", "SubRep=", "ImgNum=", "=#109#0%", "%", "#", "\\",
    ])) {
        let _ = mobaxterm::parse(text.as_bytes());
    }

    #[test]
    fn tabby_like_text(text in shaped(&[
        "profiles:", "version: 1", "  - type: ssh", "    options:", "      host: ", "      port: ",
        "groups:", "&a", "*a", "<<: *a", "- ", ": ", "{", "}", "[", "]", "!!str", "|", ">",
    ])) {
        let _ = tabby::parse(text.as_bytes());
    }

    #[test]
    fn csv_like_text(text in shaped(&[
        "label,address,user,port,group", ",", "\"", "\"\"", "22", "ssh://",
    ])) {
        let _ = csv::parse(text.as_bytes());
    }

    #[test]
    fn ssh_config_like_text(text in shaped(&[
        "Host ", "Match ", "HostName ", "Port ", "User ", "ProxyJump ", "IdentityFile ",
        "LocalForward ", "DynamicForward ", "exec ", "all", "*", "!", ",", "=", "\"", "%h", "${",
    ])) {
        let home = tempfile::tempdir().unwrap();
        let _ = SshConfig::parse(&text, &home.path().join("config"), &Paths::new(home.path()));
    }

    /// Recognizing a file reads it whole and tries each format in turn.
    #[test]
    fn any_file_is_recognized_or_not(bytes in proptest::collection::vec(any::<u8>(), 0..1024)) {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("export");
        std::fs::write(&file, &bytes).unwrap();
        let _ = detect::read(&file, TermiusKey::Unconfirmed);
    }
}

/// Nested deeper than any configuration is: refused or read, without
/// running out of stack.
#[test]
fn deep_nesting_does_not_overflow() {
    let deep = 100_000;
    let yaml = format!(
        "profiles: {}{}\nversion: 1\n",
        "[".repeat(deep),
        "]".repeat(deep)
    );
    let _ = tabby::parse(yaml.as_bytes());
    // In a line, on its own line, and as the key of a key of a key: a
    // block opens at each mark, with nothing to stop it.
    for yaml in [
        format!("profiles: {}a\nversion: 1\n", "- ".repeat(deep)),
        format!("profiles:\n{}a\nversion: 1\n", "- ".repeat(deep)),
        format!("{}a\n", "? ".repeat(deep)),
    ] {
        assert!(tabby::parse(yaml.as_bytes()).is_err());
    }

    let xml = format!(
        "<?xml version=\"1.0\"?><VanDyke>{}{}</VanDyke>",
        "<key name=\"Sessions\">".repeat(deep),
        "</key>".repeat(deep)
    );
    let _ = securecrt::from_xml(xml.as_bytes());

    let reg = format!(
        "Windows Registry Editor Version 5.00\n\n[HKEY_CURRENT_USER\\Software\\SimonTatham\\PuTTY\\Sessions\\{}]\n\"HostName\"=\"a\"\n",
        "x%5C".repeat(deep)
    );
    let _ = putty::from_reg(reg.as_bytes());
}

fn file_name(at: &Location) -> String {
    at.file.file_name().unwrap().to_string_lossy().into_owned()
}

/// Which files were read, in order: a `Match` that is not imported is
/// reported each time its line is read, so each file here ends with one.
fn reads(config: &SshConfig) -> Vec<String> {
    let read = |w: &Warning| match w {
        Warning::Match { at } => Some(file_name(at)),
        _ => None,
    };
    config.warnings.iter().filter_map(read).collect()
}

/// The `Include` lines that were not followed.
fn refused(config: &SshConfig) -> Vec<(String, usize)> {
    let refused = |w: &Warning| match w {
        Warning::IncludeTooDeep { at } => Some((file_name(at), at.line)),
        _ => None,
    };
    config.warnings.iter().filter_map(refused).collect()
}

/// A folder that includes itself, and a file that includes itself, stop,
/// and at once: with two lines that lead back, each level would double the
/// reading.
#[test]
fn includes_that_loop_stop() {
    let home = tempfile::tempdir().unwrap();
    let ssh = home.path().join(".ssh");
    std::fs::create_dir_all(&ssh).unwrap();
    let config = ssh.join("config");
    std::fs::write(
        &config,
        "Include config\nInclude ~/.ssh/*\nHost a\n  HostName a.example.com\nMatch user x\n",
    )
    .unwrap();
    let parsed = SshConfig::load(&config, &Paths::new(home.path()));
    assert!(parsed.aliases().iter().any(|a| a == "a"));
    assert_eq!(reads(&parsed), ["config"]);
    assert_eq!(
        refused(&parsed),
        [("config".to_owned(), 1), ("config".to_owned(), 2)]
    );
}

/// Nor is a file entered again through others while it is open, by
/// whatever name.
#[test]
fn a_file_being_read_is_not_entered_again() {
    let home = tempfile::tempdir().unwrap();
    let ssh = home.path().join(".ssh");
    std::fs::create_dir_all(ssh.join("config.d")).unwrap();
    for (name, text) in [
        ("config", "Include first\nHost a\nMatch user x\n"),
        ("first", "Include second\nHost b\nMatch user x\n"),
        (
            "second",
            "Include config.d/../conf*\nHost c\nMatch user x\n",
        ),
    ] {
        std::fs::write(ssh.join(name), text).unwrap();
    }
    let paths = Paths::new(home.path());
    let text = std::fs::read_to_string(paths.user_config()).unwrap();
    for config in [
        SshConfig::load(&paths.user_config(), &paths),
        // A text that is taken for a file is that file.
        SshConfig::parse(&text, &paths.user_config(), &paths),
    ] {
        assert_eq!(reads(&config), ["second", "first", "config"]);
        assert_eq!(config.aliases(), ["c", "b", "a"]);
        assert_eq!(refused(&config), [("second".to_owned(), 1)]);
    }
}

/// Files that are all different still have OpenSSH's limit.
#[test]
fn a_long_chain_of_includes_stops_at_the_depth_limit() {
    let home = tempfile::tempdir().unwrap();
    let ssh = home.path().join(".ssh");
    std::fs::create_dir_all(&ssh).unwrap();
    for n in 0..20 {
        let text = format!("Include f{}\nMatch user x\n", n + 1);
        std::fs::write(ssh.join(format!("f{n}")), text).unwrap();
    }
    let config = SshConfig::load(&ssh.join("f0"), &Paths::new(home.path()));
    assert_eq!(reads(&config).len(), 17, "the first and 16 inside");
    assert_eq!(refused(&config), [("f16".to_owned(), 1)]);
}

/// Nor does a short chain grow without end: each file includes the next one
/// twice, so 17 files would be read 131071 times.
#[test]
fn includes_that_double_stop_at_the_file_limit() {
    let home = tempfile::tempdir().unwrap();
    let ssh = home.path().join(".ssh");
    std::fs::create_dir_all(&ssh).unwrap();
    for n in 0..16 {
        let next = n + 1;
        let text = format!("Include f{next}\nInclude f{next}\nHost h{n}\nMatch user x\n");
        std::fs::write(ssh.join(format!("f{n}")), text).unwrap();
    }
    std::fs::write(ssh.join("f16"), "Match user x\n").unwrap();
    let config = SshConfig::load(&ssh.join("f0"), &Paths::new(home.path()));
    assert_eq!(
        reads(&config).len(),
        1 + MAX_INCLUDED,
        "the first and the limit"
    );
    assert!(!refused(&config).is_empty());
    assert_eq!(config.aliases().len(), 16, "the rest of each file counts");
}

/// A name that is not UTF-8 in a folder that a wildcard covers: the other
/// files are still read. macOS does not let such a name exist.
#[cfg(all(unix, not(target_os = "macos")))]
#[test]
fn a_wildcard_passes_over_a_name_that_is_not_utf8() {
    use std::os::unix::ffi::OsStrExt;

    let home = tempfile::tempdir().unwrap();
    let paths = Paths::new(home.path());
    let folder = paths.ssh_dir.join("config.d");
    std::fs::create_dir_all(&folder).unwrap();
    std::fs::write(paths.user_config(), "Include config.d/*\nHost last\n").unwrap();
    std::fs::write(folder.join("web"), "Host web\n").unwrap();
    std::fs::write(folder.join(".hidden"), "Host hidden\n").unwrap();
    let odd = std::ffi::OsStr::from_bytes(b"m\xe1quina");
    std::fs::write(folder.join(odd), "Host odd\n").unwrap();
    let config = SshConfig::load(&paths.user_config(), &paths);
    assert!(config.aliases().iter().any(|a| a == "web"));
    assert!(config.aliases().iter().any(|a| a == "last"));
    assert!(!config.aliases().iter().any(|a| a == "hidden"));
}

/// Twice in a row is not a loop: `ssh` reads the file each time, and what
/// it says counts in each block that includes it.
#[test]
fn a_file_included_twice_in_a_row_is_read_twice() {
    let home = tempfile::tempdir().unwrap();
    let ssh = home.path().join(".ssh");
    std::fs::create_dir_all(&ssh).unwrap();
    std::fs::write(ssh.join("common"), "User shared\nMatch user x\n").unwrap();
    let paths = Paths::new(home.path());
    std::fs::write(
        paths.user_config(),
        "Host a\n  Include common\nHost b\n  Include common\nHost c\n",
    )
    .unwrap();
    let config = SshConfig::load(&paths.user_config(), &paths);
    assert_eq!(reads(&config), ["common", "common"]);
    for alias in ["a", "b"] {
        assert_eq!(config.resolve(alias).user.as_deref(), Some("shared"));
    }
    assert_eq!(config.resolve("c").user, None);
    assert!(refused(&config).is_empty());
}

/// A config of thousands of hosts (some keep one per server) imports in
/// moments: each alias looks only at the blocks that can be its own, and
/// still in file order, the first value winning.
#[test]
fn a_big_config_imports_in_time() {
    let home = tempfile::tempdir().unwrap();
    let paths = Paths::new(home.path());
    let mut text = String::from("Host web-*\n  User web\n  Port 2200\n");
    for i in 0..10_000u32 {
        text.push_str(&format!(
            "Host h{i} H{i}-alias\n  HostName 10.0.{}.{}\n  ProxyJump h{}\n",
            i / 250,
            i % 250,
            i.saturating_sub(1)
        ));
    }
    text.push_str("Host web-1\n  User other\n  HostName web-1.example.com\nHost *\n  User everyone\n  Port 22\n");
    let started = std::time::Instant::now();
    let config = SshConfig::parse(&text, &home.path().join("config"), &paths);
    let import = vaelik_import::ssh_config::import(&config);
    assert!(
        started.elapsed() < std::time::Duration::from_secs(10),
        "{:?}",
        started.elapsed()
    );
    assert_eq!(import.hosts.len(), 20_001);

    let web = config.resolve("web-1");
    assert_eq!(
        web.user.as_deref(),
        Some("web"),
        "the wildcard block came first"
    );
    assert_eq!(web.port, Some(2200));
    assert_eq!(web.hostname.as_deref(), Some("web-1.example.com"));
    let h = config.resolve("H7-ALIAS");
    assert_eq!(h.hostname.as_deref(), Some("10.0.0.7"));
    assert_eq!(h.user.as_deref(), Some("everyone"));
    assert_eq!(config.resolve("nowhere").port, Some(22));
}

/// Groups that are each inside the other have no way up: nothing that
/// starts at the top would show them, nor the hosts in them.
#[test]
fn groups_that_contain_each_other_are_all_seen() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("config.yaml");
    std::fs::write(
        &file,
        "version: 8
groups:
  - {id: g1, name: Uno, parentGroupId: g2}
  - {id: g2, name: Dos, parentGroupId: g1}
  - {id: g3, name: Tres, parentGroupId: g3}
  - {id: g4, name: Cuatro, parentGroupId: g1}
profiles:
  - {id: p1, type: ssh, name: web, group: g2, options: {host: web.example.com}}
",
    )
    .unwrap();
    let (_, bundle) = detect::read(&file, TermiusKey::Unconfirmed).unwrap();
    assert_eq!(bundle.groups.len(), 4);
    for group in &bundle.groups {
        let mut at = group;
        for _ in 0..bundle.groups.len() {
            let Some(parent) = &at.parent else { break };
            at = bundle.groups.iter().find(|g| g.id == *parent).unwrap();
        }
        assert_eq!(at.parent, None, "{} hangs from nowhere", group.name);
    }
    assert_eq!(bundle.hosts[0].group.as_deref(), Some("g2"));
}
