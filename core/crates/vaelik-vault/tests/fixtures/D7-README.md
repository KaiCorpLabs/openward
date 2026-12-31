# Public D7 v1 portability fixtures

These synthetic files contain no production secrets. `vault-d7.vaelik` and
`vault-d7.json` are written by `gen-d7.rs`, using password `Public D7 fixture
password` and the recovery kit whose raw bytes are `[42; 32]`. They include one
synthetic host and one public password value, and both encode the same lossless
snapshot. CI restores them on Linux/macOS/Windows into newly generated
destination identities and confirms that destination credentials, not source
credentials, unlock the restored data.

`make.sh v0.4.0-beta.5 d7` writes them with the code of that tag, so their
records are version 1, and with the names of today inside (`new-formats.sh`).
Random account/device/vault keys and nonces mean regeneration changes them.

`vault-d7-0.4.json` is a copy in JSON as 0.4 itself wrote it, when the app was
OpenWard, with its names of then. It is read for one version, 0.5, and is not
made again: it goes when that does.

See `spec/vault-backup-v1.md` for the normative format and limits.
