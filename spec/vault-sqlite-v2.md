# Vault SQLite, formats 2 to 4

D3 implements this local Rust format. D4 adds opt-in setup, locked startup,
password/native unlock and a mandatory minimal local recovery kit; see
[vault-session-v1](vault-session-v1.md). The app encrypts a vault only when
[asked to](vault-onboarding-v1.md). No conversion runs by itself on update.
Key seeds and decrypted cryptographic buffers stay in Rust.

## Records

`PRAGMA user_version` is the compatibility gate: 2, 3 or 4 is an encrypted vault
([what each one means](#formats-3-and-4)), and 1 one in the clear. The released
format-1 reader rejects 2 with `NewerFormat(2)` before loading any item. This
number differs from the item envelope version: format 1 contains envelope v0, format 2 v1.

The STRICT `meta(key TEXT PRIMARY KEY, value BLOB NOT NULL)` and
`items(vault_id BLOB, item_id BLOB PRIMARY KEY, head_rev INTEGER, envelope BLOB)`
tables keep their column names. Required columns remain NOT NULL.

- `vault_id` and `device_id`: public 16-byte UUIDs.
- `crypto_header_v1`: local VKVH1 header, at most 16 KiB; see [keys-v1](keys-v1.md).
- `private_metadata_v1`: envelope v1 under a separate metadata key. Its item UUID
  is zero; the key separation prevents substitution with an actual zero-UUID item.
- Items contain only authenticated envelope v1 bytes, with vault/item/generation
  checked against the expected slot. Only the admitted local device writes in D3.
  Local reads authenticate AEAD; migration verifies the device signatures before
  installation, as S4 requires. Remote ingress/certificate authorization comes
  with synchronization.

Envelope v1 has [its own spec](envelope-v1.md): its fields and limits, what is
signed and authenticated, and the plaintext of an item.

The metadata key is HKDF-SHA256 Expand from the uniform random vault key used as
PRK, with info `vaelik private metadata v1`, output 32 bytes. The encrypted
metadata packet is `VKPM` + byte 1 + u32 entry count, followed by entries in UTF-8
lexical name order: u32 name length, name, u32 value length, value. Integers are
big endian. The packet is at most 64 MiB, with at most 65,536 entries and 4,096
bytes per name. No duplicate/trailing entries are accepted. Every old metadata
entry except the public UUIDs is preserved here, even if its name collides with
a new internal key. One more is dropped: `plaintext_opt_in_v1`, that the user once
chose to keep the vault in the clear, which says nothing about an encrypted one.
Vaults converted by 0.4.0-beta.5 or earlier may carry it, and it does not make them
non-empty for a [restore](vault-backup-v1.md).

Every item here is a [single-writer snapshot](envelope-v1.md#plaintext). Local updates
advance the hybrid clock beyond every loaded head, and name the prior head by
its envelope revision hash. Only current heads are stored, not a synchronization log.
`head_rev` retains the local integer optimistic-write counter; it is not the
cryptographic revision identifier. Deletion removes the head. Generation 1 is
created randomly; the hierarchy API supports explicit subsequent generations.

## Install and recovery

`Vault::migrate_encrypted` requires a closed format-1 vault and a privately
controlled parent. It takes the same canonical-path process lock as opening the
vault, refuses symlink/hardlink files and sidecars, and treats filenames literally
(SQLite URI interpretation is disabled). Unix owner/mode ancestry is checked;
Windows DACL and Unix extended-ACL validation remain separate platform work.

The source is held in an exclusive SQLite snapshot. Unknown schema objects,
columns, malformed/foreign IDs, negative counters, oversized values or unsupported
outer envelopes abort conversion. Unknown **inner** bodies are copied opaquely.
No unreadable row is silently omitted. The destination is a create-new 0600
temporary file in the same parent, populated in one transaction with ciphertext
only. Every item is decrypted/signature-verified, reread and compared with the
source, along with metadata, row count and SQLite integrity.

After verification, the staged file is synced, the source WAL is checkpointed
with TRUNCATE, journal mode becomes DELETE, and SQLite is closed. Validated managed
sidecars are removed. Atomic replacement is the commit point; no plaintext
`.bak`/`VACUUM INTO` copy is created. The original inode is checked again before
replacement. A Unix parent-directory fsync follows. Windows uses tempfile's
same-volume atomic replacement; it has no portable directory-fsync equivalent.

Before replacement an error leaves the original logically readable (checkpointing
may change its physical bytes). After replacement, reopen/sync errors are reported
as `MigrationInstalled`, so callers reopen the encrypted file instead of retrying
as plaintext. An abrupt exit can leave an encrypted staging file, sealed with a
password that never came into use. The next opening of the vault, or the next
installation, deletes the ones in its folder: only regular files with the staging
name, and only while holding the vault's lock, so none that is being written. One
that cannot be deleted keeps nothing closed. Retry is safe.
The process lock coordinates Vaelik instances; same-user tools deliberately
ignoring it are outside this coordination contract.

Success leaves no plaintext in the managed database, freelist, WAL, journal or
new staging/backup files. This is a logical-file guarantee, not secure erasure of
SSD blocks, filesystem snapshots or pre-existing external backups. Historical
backups are not deleted implicitly. Locking consumes the unlocked Vault and drops
its index and key owners; LockedVault contains neither. D6 still owns the broader
audit of typed secret copies and derived data outside the vault.

## Durability

Transactions are `synchronous=FULL`. On macOS and iOS `fsync` alone leaves the data in
the drive's cache, so there the connection also sets `fullfsync` and
`checkpoint_fullfsync`: a change that was reported as saved survives a power cut.
Measured on 2026-12-24 on an Apple Silicon Mac, in release mode: saving one item goes
from 0.07 to 4.0 ms (median; p95 4.5 ms), and importing 2,000 hosts, which is one
transaction, from 28 to 34 ms.

## Rows set aside

Approved 2026-12-22. Before, one row that did not authenticate kept the whole
vault closed.

The header and the private metadata are what says that the keys are the right
ones. If either is damaged, missing or not authentic the vault stays locked, as
always. Once both open, each row of `items` stands on its own: one that does not
open is **set aside** and the others load. A row is set aside when

- it is **malformed**: its `vault_id`, `item_id` or `head_rev` is not a valid one
  for this vault, or its envelope is not one of this format; or
- it is **unauthenticated**: its envelope is well formed but its tag fails for
  this vault, item and generation. An envelope moved from another row and a
  cleartext one in an encrypted vault are both this.

It is identified by its SQLite `rowid`, because the item id may be the damage. It
is not decrypted, not deleted and not rewritten. Its item id, when it has one,
stays taken: no new item can replace it. A row that is authentic but of a type
or version this reader does not know is not damage: it still counts as unreadable
and is kept, as before.

**Nothing goes on without it.** A host whose group, identity or jump is set aside
does not resolve to what is left: resolving it fails and names the damaged
item. Falling back would log in as someone else or skip a jump. Items that
already refer to it can still be edited and keep the reference; a new reference
to it is refused.

**Retry** reads those rows again and loads the ones that open. **Discard** deletes
the chosen rows in one transaction, after reading them again and keeping any that
opens. In the same transaction what referred to them is left as if they had been
deleted: hosts and groups move to the top level and inherit their identity, and a
host's tunnels go with it. If a discarded row had no readable item id, the same
is done with references that point to no row. What a newer version wrote is a row
like any other: it cannot be read here, but it is there, and what refers to it is
left alone. A route that jumps through a
discarded host is left as it is, and fails: connecting straight to the target is
not a choice to make for the user.

**Copies** are made with the rest and say how many rows they leave out; see
[Vault backup v1](vault-backup-v1.md#rows-left-out).

The migration of a format-1 vault is stricter and does not change: any row it
cannot read aborts it.

### Host keys in doubt

A known or a revoked host key is an item like any other, so a row that is set
aside, or an authentic one whose type cannot be told, may be one. Taking a host
whose record was lost for a new one would accept a changed or revoked key
without a word. While there is any such row, the vault is **in doubt** and only
a key pinned in Vaelik (a readable known-host item that is not a revocation) is
trusted as usual:

| The key offered | Not in doubt | In doubt |
|---|---|---|
| Pinned in Vaelik | Connects | Connects |
| Trusted by `~/.ssh/known_hosts` or a CA there | Connects | Asks, under any policy |
| Not known, “Ask” | Asks | Asks, and says why |
| Not known, “Accept new” | Accepted and pinned | Asks |
| Not known, “Strict” | Refused | Refused |
| Changed, or revoked | Refused | Refused |

Answering yes pins the key, so each host is asked about once. The question says
why there is a doubt: that a damaged record could be the key of that host or its
revocation, or that a record of a newer version could. With both, it is the damage
that is told, and only then does Settings → Security offer something to do; the
other ends by updating the app. The doubt
ends when nothing is left aside. Discarding also ends it, which is why its
confirmation warns that a host whose key was lost becomes a new one.

Two cases stay outside. A revocation that was lost while the same key is also
pinned and readable still connects: nothing says that it existed. And a row
deleted outright, instead of damaged, leaves no trace: the item count is not
authenticated in this format.

### Several secrets with one binding

A stored private key belongs to its item id, not to the file it came from.
Renaming a key, or changing its passphrase, updates that item. Storing a key
always creates an item, also when another one has the same `SecretKind` and
binding. Vaults from versions that looked them up by binding may hold several:
all are kept and listed, each with its own id, and none is merged. Passwords and
passphrases are still replaced by binding: they are answers to one question.

## Evidence

Tests cover vaults written by tags 0.3.0/0.3.1, an actual frozen old reader,
reopen/update/lock, wrong passwords, tampering/slot substitution, opaque bodies,
private metadata, oversized inputs, aliases, writer contention, injected errors
and destructorless child-process exit at four install phases. Separate child
processes leave committed WAL and PERSIST journals; tests verify recovery and
scan every sibling file for a known plaintext marker after success.

Local release measurement (2026-11-12): **10,000 items, 44 ms** for decryption and
index loading, excluding password KDF. Run the ignored `ten_thousand` test in
release mode to measure another machine. Argon2 calibration is described in
[keys-v1](keys-v1.md). External cryptographic review remains required before Cloud.

## Formats 3 and 4

The three encrypted formats have the same tables, header and envelopes. The number
only says which readers must stay out. It never goes down, and a reader refuses one
above 4 with `NewerFormat`.

| `user_version` | Written | Keeps out |
|---|---|---|
| 2 | By the migration, with a password and a kit | Readers of format 1, which cannot decrypt the items |
| 3 | Before the first protected local file, which the app does on unlock, or with the first stored secret or a restored copy: [protected local data](protected-local-v1.md) | Readers that would write those files in the clear |
| 4 | By the migration, when the vault is opened by a key of the system's keyring: [onboarding](vault-onboarding-v1.md#optional-device-encryption) | Readers that do not know that mode and would ask for a password that does not exist |

Format 4 stays after setting a password: what tells the mode is
`local_device_only_v1` in `meta`, not the number. A reader of format 4 opens all three.
