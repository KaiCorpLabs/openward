# Vault backup v1 (D7)

Implemented 2026-11-12; [tracking #36](https://github.com/hesperialabs/vaelik/issues/36).
This specifies data copies, not synchronization or release onboarding.

## Scope and authorization

A backup contains all current vault item heads (including stored private keys,
passwords and passphrases), IDs, local revision counters, original CBOR bodies
and encrypted-store private metadata. Unsupported item types/fields survive
without reinterpretation. It excludes external files referenced by path, device
settings, history, recents, session recordings and native keyring enrollments.
Store private keys in the vault before exporting if they must travel in the copy;
external certificates and hardware signers still require their own files/device.

Export requires an unlocked encrypted vault. JSON additionally requires a
separate explicit plaintext acknowledgement and independent verification of the
current master password, even if the session was unlocked with biometrics or kit.
JSON necessarily exposes saved secrets; only file bytes in Rust receive them.
The FFI returns counts, format, destination eligibility and a SHA-256 file digest,
never archive contents, saved credentials or private key text. Entered credentials
move into zeroizing Rust buffers; Dart strings cannot be promised a forensic wipe.

Restore requires an unlocked, **new empty encrypted destination vault**, including
a private-metadata record with nothing of the user's: that they once chose to keep
the vault in the clear is not, and is no longer carried over when encrypting. The
app asks the core before opening the file picker, and offers a new vault instead of
a restore that would fail. It never overwrites or merges existing items.
Create the destination password and mandatory kit first. Source credentials open
the copy only; destination password, kit, account/device identity and vault key
remain unchanged. Data is re-encrypted and signed under that destination identity.
Stored item IDs and local revisions stay intact so internal references survive;
new signed snapshots start with empty revision parents and a new local HLC.
This does not clone a source device identity for future synchronization.

Preview authenticates/parses the whole copy but does not mutate the destination.
The user separately confirms restoration. Commit rereads/authenticates the file,
checks its digest against preview, rechecks destination emptiness/header/metadata,
and inserts all rows and metadata in one FULL-synchronous SQLite transaction.
Ciphertexts are roundtrip-verified and reread before commit. The in-memory index
changes only after commit. An invalid file, changed preview, stale lock epoch,
occupied destination or disk failure leaves destination data intact. Unknown items
are counted as unreadable and retained; they are never omitted silently.

What an item has to have to be written today (a name, a well-formed host key, a
port) is not asked of the ones in a copy: an old one that lacks it comes back as it
was, and whoever uses it looks at it, as in the vault it came from. What would leave
the destination inconsistent still stops the restore: a reference to an item of
another type, a group inside itself, a value over its size limit.

## Rows left out

Approved 2026-12-22. A vault with damaged rows can be copied: the copy has every
row that opens and carries the signature of this device, and the export returns
**how many were left out**. The app says it before, from the rows already set
aside, and after, with that number. They stay in the source as they are.

An export verifies more than unlocking does: unlocking checks the authenticated
encryption, an export also checks the signature. A row whose signature alone is
bad works in the app and is counted here. The header, the private metadata and
the recovery wrapper get no such leniency: if they do not verify there is no copy.

Neither format records that rows are missing. A copy is not marked as partial, so
the number has to be read when it is made. Restoring accepts references to items
that are not in the copy; they stay as they were and fail when used, as they did
in the source. A reference to an item that is there must still have the right type.

A wrong password or kit is reported as such, for the master password asked before
a JSON export and for the factors of a copy. A right one over a damaged file
is reported as damage.

## What opens a copy

| Copy | Version | Opens with | If somebody gets the file |
|---|---|---|---|
| Password or kit (default) | `VKVA` 1 | The password or the kit the vault had | They can try passwords offline: it is as strong as the password |
| Kit only | `VKVA` 2 | That kit alone | There is no password to try: 256 random bits |

The app says so when exporting, and recommends the second for a copy that will be
uploaded or sent. When restoring it reads the first five bytes, before asking for
anything, and asks only for what opens that file. A password given to a kit-only
copy is a wrong credential. An encrypted copy made by 0.4 or before has
[other names](README.md#los-nombres-de-la-04) inside and does not open: the app says
that it is one, and that a copy in JSON of the same vault can be restored.

## Encrypted `.vaelik`: VKVA1 and VKVA2

All integers are unsigned big endian. No filename/path participates in the format,
so a copy may be renamed or moved between operating systems.

| Field | Encoding |
|---|---|
| magic/version | ASCII `VKVA`, byte `01` or `02` |
| source header | u16 length, maximum 16 KiB. Version 1: VKVH bytes. Version 2: VKVI bytes, the same without the password box |
| source recovery wrapper | u16 length, Recovery-purpose VKLU1 bytes; maximum 512 bytes |
| nonce | 24 fresh random bytes |
| payload | XChaCha20-Poly1305 ciphertext followed by its 16-byte tag |

The 32-byte encryption key is HKDF-Expand-SHA256 from the uniform random source
vault key as PRK, info exactly `vaelik vault backup v1\0` or, in version 2,
`vaelik vault backup v2\0`. AAD is the entire
prefix from magic through nonce inclusive. The authenticated cleartext is the
JSON snapshot below. There is one authenticated message for the whole copy,
protecting item removal, reordering, metadata, header/wrapper substitutions,
truncation and trailing bytes. A new random nonce is generated for every export.

Opening by password uses VKVH's bounded Argon2id path; opening by kit uses the
Recovery-purpose wrapper, whose purpose is checked in both versions. Both yield the same source vault key and then verify
the whole archive tag. Export verifies the current recovery wrapper using its
encrypted local kit cache before making a copy; older vaults missing that cache
must regenerate their kit first. No OS-specific native unlock record is exported.
Unknown archive/header versions and excessive KDF/length parameters fail closed.
Limits: cleartext at most 64 MiB, archive at most 64 MiB + 17 KiB. This is a bounded
in-memory format; it is not intended to carry multi-gigabyte session recordings.

A copy retains the password/kit valid when it was made. Later changes on the
source do not revoke old copies. Keep factors separately and protect old backups.

## Plaintext JSON snapshot

UTF-8, format `vaelik-vault`, version integer `1`. Top-level members are exactly
`format`, `version`, `private_metadata_hex`, `items`. A row has exactly `id`,
`revision`, `body_cbor_hex`, `body`. Duplicate fields/IDs, unknown container fields,
noncanonical UUID text, unsupported versions, oversized data, invalid hex or
nonpositive/out-of-range local revisions are rejected. At most 100,000 rows are
accepted, subject to the stricter 64 MiB whole-document limit. Revision integers
must be preserved exactly (1 through i64::MAX; do not round through JS Number).
For one version, 0.5, a copy with the `format` that 0.4 wrote is read too, and the
magic of its private metadata with it, which is stored with today's. Nothing else
in the two differs ([the names of 0.4](README.md#los-nombres-de-la-04)).

- `body_cbor_hex`: lowercase hexadecimal of the original inner CBOR body. It is
  authoritative and preserves unknown byte strings, tags and other CBOR types.
  A body must be exactly one CBOR map with no trailing data.
- `body`: readable informational projection when this version understands and can render the
  body as JSON; null for opaque or unrenderable items. If present, its JSON representation must agree
  with the lossless body. Editing only the projection is rejected, not ignored.
  Consumers writing this format must encode their authoritative body consistently.
- `private_metadata_hex`: lowercase hex of the VKPM1 binary map documented in
  [vault-sqlite-v2](vault-sqlite-v2.md). Managed master keys/recovery seeds/native
  factors are not part of this logical metadata export.

Hex is encoding, **not encryption**. The readable projection includes saved
secret values. JSON has structural validation, not cryptographic authenticity;
an attacker able to rewrite a plaintext file can rewrite its data consistently.
Only import copies whose origin you trust. Neither representation is a SQLite
file, so importing never opens an attacker-supplied database or executes its SQL.
The public fixtures in `core/crates/vaelik-vault/tests/fixtures/vault-d7.*`
show the exact version1 encodings and are restored by Linux/macOS/Windows CI, and
so is `vault-d7-0.4.json`, as 0.4 wrote it.

## File installation, failure and lock behavior

Files are bounded before reading; symlink/nonregular leaves and Unix hardlinks
are rejected. Export uses a create-new 0600 temporary file in the chosen parent,
flushes/syncs it, closes its writer for Windows, and installs without clobbering
any existing destination (including a symlink), with one exception: a whole copy
takes the place of another copy of the same kind (its first bytes say so), in one
atomic rename. The system's panel has already asked. A copy that lacks records
never replaces one, and neither a vault, a link, anybody else's file nor the PDF of
a kit is ever replaced: that is reported as a name already taken. The suggested
name carries the date and time. Unix additionally syncs the
parent directory. Windows uses tempfile's same-volume replacement semantics.
A failed write removes the staging file through RAII; no final destination is
published before staging completes and the export's access epoch is rechecked.
Plaintext export staging is itself sensitive; secure erasure is not promised.

Import performs parsing and cryptographic preparation before taking the short
commit lease. A lock/unlock cycle invalidates the operation's epoch; a lock before
commit prevents installation. An operation already committing finishes under its
lease before lock proceeds. SQLite rollback keeps the destination empty on a
failed insert/metadata write. Export failure after final installation (for example
parent sync failure) can leave a complete destination; it does not claim that
an existing file has been replaced. Retry to a new filename after inspection.

## Reproducible recovery

1. In Settings → Security, create and save a `.vaelik` copy. Keep its password or
   recovery kit separately. Preserve any external SSH files/certificates needed.
2. On another computer, choose Restore a Vaelik backup on the first screen or
   in the first-run guide. It sets that vault's password and kit first. Where there
   is a vault with data already, start with a new one, as below; do not delete or
   rename your working data to make room.
3. Choose the copy, enter its source password or its recovery kit, and Check
   backup. JSON needs no source credential.
4. Verify item/secret/opaque counts and explicitly confirm. Check hosts, stored
   keys and fingerprints before connecting. Lock/reopen with the **destination**
   password/kit. The copy's original factors do not unlock this destination.
5. Keep the original copy until recovery has been checked. History, recents,
   recordings, device settings and external file paths are not reconstructed.

## Starting with a new vault

It is the way to restore where there is data, and the way to get new keys when
somebody may have read the vault (changing the password or the kit does not rotate
them). Settings → Security guides it: save a copy, confirm what opens it, prepare,
and open Vaelik again.

Preparing only writes `start-over` in the data folder, with the name of a folder to
come: `previous-<seconds since 1970>`. It can be withdrawn until the app closes. The
next start, before opening anything and with the vault's process lock held, moves
`vault.db` and its journals, the history, recents and open-session documents and the
`logs` folder into that new 0700 folder. The app's settings stay. Nothing is opened,
decrypted, copied or deleted, and a file in both places stops the move.

- An interruption goes on at the next start, since the request is removed last.
- A failure puts everything back and withdraws the request: the vault opens as it was.
- A request that is not exactly such a name is removed and moves nothing.

What was set aside is a data folder like any other and opens with `VAELIK_DATA`.
The app lists it with its date and deletes it only when asked and confirmed; it is
the only way on a phone, where that folder cannot be reached. Old copies keep opening
with their own factors, so the guide also says to replace the SSH keys and passwords
that the vault held.

For an isolated recovery on the same computer, close Vaelik and launch its
executable with `VAELIK_DATA` set to a new private folder. POSIX shells:
`VAELIK_DATA=/path/to/new-private-folder /path/to/Vaelik`; PowerShell:
`$env:VAELIK_DATA='C:\path\new-private-folder'; & 'C:\path\vaelik.exe'`.
Remove the override to return to the original profile. Do not run both profiles
against the same data folder. The committed portability test creates independent
destination identities and follows both factor paths plus JSON without touching
any real user data.

Validation includes current-password enforcement, consent, locked actions,
renamed copies, preview TOCTOU, whole-file corruption/truncation, future formats,
duplicated IDs, rollback, existing destination preservation, portable fixtures,
private-key identity preservation and the generated native FFI flow.
