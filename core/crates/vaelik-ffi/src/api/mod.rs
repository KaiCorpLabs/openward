//! What flutter_rust_bridge turns into Dart (`app/lib/src/rust`).

pub mod address;
pub mod app;
pub mod backups;
pub mod highlight;
pub mod identities;
pub mod keychain;
pub mod known_hosts;
pub mod logs;
pub mod programs;
pub mod quarantine;
pub mod security;
pub mod session;
pub mod sftp;
pub mod snippets;
pub mod tunnels;
pub mod vault;
pub mod workspaces;

pub mod local_data;

pub mod credentials;

#[cfg(test)]
mod tests {
    use std::path::Path;

    /// Creating and editing have their rules (what a newer version wrote is
    /// kept, edits merge) in `vaelik_app::library`: what is called from Dart
    /// asks for it there, and does not write to the vault by itself.
    #[test]
    fn only_the_core_writes_to_the_vault() {
        const WRITES: [&str; 7] = [
            "vault.update(",
            "vault.create(",
            "vault().update(",
            "vault().create(",
            "update_all(",
            "create_all(",
            "create_and_update(",
        ];
        let api = Path::new(env!("CARGO_MANIFEST_DIR")).join("src/api");
        let mut writing = Vec::new();
        for file in std::fs::read_dir(api).unwrap() {
            let path = file.unwrap().path();
            if path.extension().is_none_or(|e| e != "rs") {
                continue;
            }
            // Without spaces, a call cut into lines reads as one.
            let text: String = std::fs::read_to_string(&path)
                .unwrap()
                .split_whitespace()
                .collect();
            // Tests come last, and may write.
            let code = text.split("#[cfg(test)]mod").next().unwrap();
            if WRITES.iter().any(|w| code.contains(w)) {
                writing.push(path.file_name().unwrap().to_str().unwrap().to_owned());
            }
        }
        writing.sort();
        assert!(
            writing.is_empty(),
            "these write to the vault by themselves: {writing:?}"
        );
    }
}
