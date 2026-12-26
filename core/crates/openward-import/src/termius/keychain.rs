//! Termius's local key, from the system keychain where Termius keeps it
//! (as `localKey`, through node-keytar). Reading another app's item makes
//! the system ask the user first, at least on macOS.
//!
//! Installs differ in the service name, so every candidate is returned and
//! the caller keeps the one that decrypts a real field.

/// Why the keychain could not be read.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Refusal {
    /// `secret-tool`, which asks it on Linux, is not installed.
    NoTool,
    /// It could not be asked, or said no: in its own words.
    Said(String),
}

impl std::fmt::Display for Refusal {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::NoTool => f.write_str("secret-tool is not installed"),
            Self::Said(why) => f.write_str(why),
        }
    }
}

/// Candidate keys, the most likely first. An empty list means none was
/// found.
pub fn local_keys() -> Result<Vec<[u8; 32]>, Refusal> {
    let mut keys = Vec::new();
    let mut errors = Vec::new();
    for service in SERVICES {
        match read(service) {
            Ok(Some(stored)) => {
                let stored = zeroize::Zeroizing::new(stored);
                if let Some(key) = super::crypto::key_from_keychain(&stored) {
                    keys.push(key);
                }
            }
            Ok(None) => {}
            Err(Refusal::NoTool) => return Err(Refusal::NoTool),
            Err(Refusal::Said(why)) => errors.push(format!("{service}: {why}")),
        }
    }
    if keys.is_empty() && !errors.is_empty() {
        return Err(Refusal::Said(errors.join("; ")));
    }
    Ok(keys)
}

#[cfg(not(any(target_os = "ios", target_os = "android")))]
const ACCOUNT: &str = "localKey";

#[cfg(target_os = "macos")]
const SERVICES: &[&str] = &["Termius", "Termius (MAS)"];

#[cfg(target_os = "macos")]
fn read(service: &str) -> Result<Option<String>, Refusal> {
    use security_framework::passwords::get_generic_password;
    // errSecItemNotFound
    const NOT_FOUND: i32 = -25300;
    match get_generic_password(service, ACCOUNT) {
        Ok(bytes) => {
            let bytes = zeroize::Zeroizing::new(bytes);
            Ok(Some(String::from_utf8_lossy(&bytes).into_owned()))
        }
        Err(e) if e.code() == NOT_FOUND => Ok(None),
        Err(e) => Err(Refusal::Said(e.to_string())),
    }
}

#[cfg(windows)]
const SERVICES: &[&str] = &["Termius"];

#[cfg(windows)]
fn read(service: &str) -> Result<Option<String>, Refusal> {
    // keytar names the credential `service/account` and stores UTF-8.
    let target = format!("{service}/{ACCOUNT}");
    let said = |e: keyring::Error| Refusal::Said(e.to_string());
    let entry = keyring::Entry::new_with_target(&target, service, ACCOUNT).map_err(said)?;
    match entry.get_secret() {
        Ok(bytes) => {
            let bytes = zeroize::Zeroizing::new(bytes);
            Ok(Some(String::from_utf8_lossy(&bytes).into_owned()))
        }
        Err(keyring::Error::NoEntry) => Ok(None),
        Err(e) => Err(said(e)),
    }
}

#[cfg(all(
    unix,
    not(target_os = "macos"),
    not(target_os = "ios"),
    not(target_os = "android")
))]
const SERVICES: &[&str] = &["termius-app", "Termius"];

/// Through `secret-tool` (libsecret), as keytar stores it: attributes
/// `service` and `account`.
#[cfg(all(
    unix,
    not(target_os = "macos"),
    not(target_os = "ios"),
    not(target_os = "android")
))]
fn read(service: &str) -> Result<Option<String>, Refusal> {
    ask("secret-tool", service)
}

#[cfg(all(
    unix,
    not(target_os = "macos"),
    not(target_os = "ios"),
    not(target_os = "android")
))]
fn ask(tool: &str, service: &str) -> Result<Option<String>, Refusal> {
    let mut out = std::process::Command::new(tool)
        .args(["lookup", "service", service, "account", ACCOUNT])
        .output()
        .map_err(|e| match e.kind() {
            std::io::ErrorKind::NotFound => Refusal::NoTool,
            _ => Refusal::Said(format!("{tool}: {e}")),
        })?;
    let text = String::from_utf8_lossy(&out.stdout).trim().to_owned();
    use zeroize::Zeroize;
    out.stdout.zeroize();
    out.stderr.zeroize();
    Ok((out.status.success() && !text.is_empty()).then_some(text))
}

#[cfg(any(target_os = "ios", target_os = "android"))]
const SERVICES: &[&str] = &[];

#[cfg(any(target_os = "ios", target_os = "android"))]
fn read(_service: &str) -> Result<Option<String>, Refusal> {
    Ok(None)
}

#[cfg(all(
    test,
    unix,
    not(target_os = "macos"),
    not(target_os = "ios"),
    not(target_os = "android")
))]
mod tests {
    use super::*;

    /// Not the same as a keychain that says no: there is something to
    /// install, and nothing to allow.
    #[test]
    fn a_missing_secret_tool_is_said() {
        assert_eq!(
            ask("openward-no-such-tool", "Termius"),
            Err(Refusal::NoTool)
        );
        // One that is there and finds nothing.
        assert_eq!(ask("false", "Termius"), Ok(None));
    }
}
