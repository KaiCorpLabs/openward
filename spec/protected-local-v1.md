# D6: vault secrets and protected local data v1

Implemented 2026-11-12. Tracking: [D6 / #35](https://github.com/hesperialabs/vaelik/issues/35).
This extends [vault format2](vault-sqlite-v2.md), [keys-v1](keys-v1.md) and
[the session boundary](vault-session-v1.md); it does not implement D7 archives.

## Consent and private-key references

`Data::Secret` is a normal signed/encrypted v1 item, with revision ancestry,
`SecretKind` (PrivateKey, Password, Passphrase), label, binding and a zeroizing
UTF-8 value. Unknown fields survive updates. Neither its Debug implementation
nor the credentials FFI projection exposes values. Password/passphrase metadata
has a separate list/delete API; there is no secret-value getter in Dart.

Creation/import defaults to files. An explicit switch stores a private key in
the unlocked encrypted vault. File imports are read in Rust; pasted material
necessarily enters through Dart. References are canonical `vault:<item UUID>`
strings in existing identity-file settings, resolved in Rust before SSH signing.
Generated private material and decrypted stored values never return through FFI.
OpenSSH, PEM and PuTTY input use the existing bounded parsers; OpenSSH's own
optional passphrase remains an independent layer. Hardware keys remain file
references to their native signer. Files by path remain supported.

“Store in vault” atomically commits the encrypted key and direct host/group/
identity references, retaining implicit certificate paths. “Remove original” is
separately opt-in and happens only after commit, verification and an unchanged
source check. On failure it retains the source; it never falls back to writing
cleartext. Explicit private-key export writes a new private file without
clobbering an existing destination, with an on-screen warning.

Authentication prompts default to **not saving**. Only a correctly decrypted
key passphrase or a server-accepted SSH password can be remembered. Passwords
are bound to endpoint, port, user and the verified server-key fingerprint.
Keyboard-interactive saving is offered only for one hidden `Password:` question;
its binding additionally includes the complete name, instructions and question.
Other challenges, echoing questions, OTP, PIN and proxy login are ineligible.
Classification is deliberately narrow, not proof that a server's label is honest.
The server must accept the reusable factor before saving; a failed cached value is tried
only once and then the app asks again. Changing a host key/challenge does not
reuse the old value. Locking revokes prompt tickets and prevents late saving.

## Format3 barrier and migration

SQLite `user_version = 3` is committed with FULL synchronization **before**
auxiliary data is encrypted, or in the same transaction as the first Secret.
Format3 has format2's tables/header/envelopes. Older clients reject it;
otherwise they could overwrite an encrypted local document with plaintext.
This app accepts [formats 2 to 4](vault-sqlite-v2.md#formats-3-and-4); 2 becomes 3
on unlock, and 4 stays. The legacy migration still stages and verifies format 2, or
4 with a key of the system's keyring, before installation, then
D6 runs before the unlocked state is published. There is no downgrade path.

A new random key per recording is wrapped by a device-local key derived using
HKDF-Expand-SHA256 from the random vault key, with info
`vaelik protected local data v1\0 || vault_uuid16 || device_uuid16`.
Changing password or recovery kit does not change that vault key or invalidate
local data. Local data does not sync; the source vault header/identity and each
recording's wrapper must accompany a backup if that backup includes recordings.

Legacy history/recent documents, `.json.tmp` and `.json.bad` aliases, and session
metadata/recordings migrate idempotently with verified ciphertext staged in a
0600 temporary file and atomic replacement. Unix directory entries are synced
after installation, in particular before a new recording uses its key wrapper.
Verification/source file handles are closed before replacement for Windows.
Other platforms retain the file synchronization and replacement semantics used
by the vault installer. Source files are retained if sealing
or verification fails. Symlinks and Unix hardlinks are refused. Malformed JSON
is preserved as encrypted `.bad` quarantine. No reset or plaintext fallback is
performed. Active legacy sessions must close before enabling vault encryption;
existing encrypted sessions can continue recording while locked.

## Files set aside

Approved 2026-12-22. It replaces the first rule of this format, by which any
failure here left the app locked.

Once the vault's keys open its header and private metadata, no derived file
keeps it locked: these files are not needed to know that the keys are right,
and losing one of them must not cost all the rest. A file that does not pass is
**set aside in its place**. It is not decrypted or used, not deleted and not
rewritten, and its name is not reused. The rest of the app works.

| Damage | What it is |
|---|---|
| Unauthenticated | The tag fails: other bytes, another key, another label or a truncated file |
| Missing key | A recording without its `<id>.key` |
| Malformed | Authentic, but not the metadata or the 32-byte key that belongs there |
| Refused | A symlink, a hardlink, something that is not a regular file, or over the bounds. Never followed or read |
| Unsealed | A cleartext file from before encryption that could not be sealed now. It stays as it was and is never read as if it were protected |
| Unreadable | An I/O error |

- **Units.** A document alias (`history`, `recent` or `ssh_sessions` with
  `.json`, `.json.tmp` or `.json.bad`) is set aside by itself; while its
  `.json` is, reading and writing that document fail, and the app keeps that
  data in memory for the run. A recording is set aside whole: its metadata,
  streams and wrapper. It is not listed, searched, exported, pruned by age or
  size, or removed by “delete all”. A document that stops opening after the
  unlock is set aside when it is next read. A folder of recordings that cannot be
  listed is reported as one entry and cannot be discarded.
- **Telling.** Unlocking succeeds and the app says how many there are, and
  which: kind, damage and file name or recording id. Never their content, which
  is not known.
- **Retry** reads them again, for a file that was restored or whose disk came
  back. What passes returns to the app; what this run kept in memory of a
  document is merged into it, not written over it.
- **Discard** deletes the chosen ones for good, after a confirmation. Each is
  read again first and one that opens by then is kept. Links are removed, never
  their targets.
- Every operation needs the vault unlocked and holds its access lease.

What still leaves the app locked is what says that the keys are the right ones:
the header and the private metadata, in [vault format2](vault-sqlite-v2.md).
Items of the vault have [their own rule](vault-sqlite-v2.md#rows-set-aside).

## VKLD1 documents and key wrappers

`VKLD || 01 || nonce24 || ciphertext || tag16`, XChaCha20-Poly1305. Nonces are
random per write; AAD is `vaelik local blob v1\0 || first29bytes || label`.
Plaintext and label limits are 16 MiB and 512 bytes; lengths/magic are checked
before decoding/decryption. History/recent labels are `history` and `recent`.
The filename is fixed by a closed enum, not supplied as an arbitrary path.
An opaque canonical recording UUID names its `<id>.key` wrapper: label is the
UUID string, plaintext is exactly 32 random bytes (77 bytes on disk). Recording
metadata `<id>.json` uses that recording key and the filename as label. Host,
user, label, address, command and output are absent from managed cleartext files.
Filenames, sizes, timestamps, public SQLite IDs and non-sensitive settings remain
observable. JSON documents are authenticated before parsing, never treated as
legacy after an authentication failure.

`ssh_sessions` is one object, from the name of a tmux session (`vk-` and 32
hexadecimal digits) to what is to be done with it on this device:

- `"<host id>"`: it is of an open tab, and opens again with the app.
- `{"end": "<host id>"}`: its tab was closed, and the server has not said that
  the session ended (there was no connection). It never opens a tab; it is ended
  over the next connection that a terminal or a file browser makes to that host,
  and its entry removed once the server says that it ended or that it is not
  there. The entry goes too with its host.

While its host says not to keep sessions, an entry of the first kind opens
nothing and stays: the session may go on there, and opens again if the setting
comes back.

Any other value is passed over. Up to 0.4.0-beta.7 only the first kind was
known: those versions pass over the second, and drop it when they next write the
document, which leaves the session on the server as they always did. The names of
0.4 began [otherwise](README.md#los-nombres-de-la-04), and are taken for one
version, 0.5.

A document is sealed as soon as it is saved, and a thread writes it: whoever
saves it and a lock do not wait for the disk. Of what is waiting only the newest
of each document is written, and reading one gives what is waiting. Before the
documents are migrated or read again after being set aside, everything waiting
is on disk, so nothing saved in the clear lands after the vault was encrypted
and nothing waits for a file that is set aside. A write that fails is told to
whoever asks whether that document is on disk. Quitting asks, for four seconds
at most: with a disk that does not answer, or if the app is killed, what was
waiting is lost and the file stays as it was.

## VKLF1 streaming recordings

Cast/text gzip bytes are streamed into `VKLF || 01 || random_stream_id16`.
Each frame is `ciphertext_length_u32_be || VKLD1_blob`. The blob label is
`filename_utf8 || stream_header21 || sequence_u64_be`, starting at zero. A data
frame's plaintext is `00 || data` (at most 64 KiB); an authenticated terminal
frame is `01` with no payload. Filename, stream identity and ordering prevent
cross-stream/frame substitution. Reader allocation is bounded per frame, not by
the full recording size. Closed recordings require a terminal frame and reject
trailing data. Only recordings whose authenticated entry says that they are
open, that Vaelik stopped with them or that they could not be written any more
(`stopped`) tolerate an incomplete final frame or none; a complete frame with a
bad MAC is always rejected. A frame is written in one call, and none follows one
that could not be written whole.
The complete available stream is authenticated before gzip/JSON parsing, since
those legacy parsers can tolerate parse errors. Migrated ciphertext is verified
before replacing the original; later unlocks authenticate metadata and defer
large recording validation to reading/search/export.

While the vault is being encrypted for the first time no session begins a log,
from the check that none is recording until the key is there or the setup fails:
such a session goes on without one and says why. The key comes and goes with the
store of the logs held, so a lock meanwhile waits until every older recording is
sealed.

A recording opened to be watched is authenticated whole once, and nothing of it
is kept in memory. Every jump back reads its frames again from the same open
file, and each one is authenticated again before its data is used: one that no
longer passes ends the playback there.

An active recorder retains only its recording key, not the vault/local master
key. Lock clears local-document keys and the visible log index. Existing
recorders can write ciphertext and finish without repopulating that index;
new recording, reading/search/export and deletion are gated while locked.
Metadata of a recording that stops by itself is rewritten at once with that
key, locked or not. If it cannot be written as the session ends (a full disk),
its ciphertext waits in memory for the next change of the store; if Vaelik
stops before that, the file stays as it was.
A recording being watched keeps its key and its open file; lock drops both, and
so does closing it.
Session close drops its key. Delete/prune removes metadata and streams first and
the wrapper last, only if all of them went: a stream that could not be deleted
keeps the key that opens it, and deleting it can be tried again.
Deleting the recording of a session that goes on stops its recorder first, waits
for its last write and then deletes it as any other; the session goes on without
one. Pruning never touches it.

## Validation and limits

Tests cover wrong vault/device/label, byte tampering, nonce uniqueness, truncated
and reordered/named streams, locked access, continued recording after lock,
a writer that fails half way, missing wrappers, malformed JSON quarantine, symlink refusal, migration aliases,
documents saved with a disk that does not answer, before and after a lock,
unlocking with damaged documents and recordings set aside, their unchanged bytes,
retry, discard and a deletion that fails half way,
transaction failure preserving a key source and references, phrase changes,
secret redaction/persistence/deletion and format3 reopening. Real SSH fixtures
exercise consent, failed answers, password/PAM reuse, forgetting and vault-key
passphrase reuse. A data folder written by the code of the 0.4.0-beta.5 tag (with
the names of today), its history and a recording, is kept in
`vaelik-app/tests/fixtures` and opened as it is by `released_files.rs`; `make.sh`
there says how it was made. The generated FFI integration exercises key creation/import/
copy/move/export, ciphertext files, blocked handles, recovery/password change
preserving local data, and deletion. Flutter tests cover opt-in prompts,
excluded challenges and discarded UI projections without filesystem fallback.

Encryption protects the current managed copy at rest, not prior backups,
filesystem snapshots/free blocks, explicit exports, clipboard content, an
unlocked compromised process or a malicious remote host. It is not secure erase.
Rust buffers use Zeroizing where owned APIs allow it, including queued russh
keyboard responses and Termius key buffers; upstream cryptographic types have
their own lifecycle. Dart-entered secrets and transient library allocations
cannot be promised a forensic wipe. History can contain secrets typed inside
commands and recording can contain displayed secrets; encryption does not
sanitize them. Leading-space history suppression, including edited lines,
already existed on main and remains tested. Final onboarding and complete
release/security review remain D8; physical D4 gates remain in #33.

## D7 backup integration

[Vault backup v1](vault-backup-v1.md) now specifies portable encrypted and JSON
copies. Restoration re-encrypts logical items under a new destination identity;
it preserves that destination's password/kit. Device-local history/recordings and
external key files are excluded. The original D4/D5/D6 scope above is historical.
