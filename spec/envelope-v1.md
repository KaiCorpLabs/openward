# Item envelope v1

One encrypted revision of one vault item. Implemented by
`vaelik-crypto::envelope`, `wire` and `plaintext`; chosen in
[S4](../docs/spikes/S4-sync.md#5-el-sobre-v1). The same bytes are what
[vault SQLite](vault-sqlite-v2.md) stores. Its keys come from [keys-v1](keys-v1.md).

## Encoding

Deterministic CBOR (RFC 8949 §4.2.1), and only these major types: unsigned (0),
byte string (2), text (3), array (4) and map (5). Lengths are definite and every
number is in its shortest form. Map keys go by length and then by bytes. Anything
else is refused: another order, a missing, repeated or unknown key, a longer form,
or trailing bytes. A reader checks each declared length against its limit and the
bytes left before copying.

## Fields

A map of 9 entries, in this order:

| Key | Type | Value |
|---|---|---|
| `v` | unsigned | 1 |
| `ct` | bytes, 16 to 64 MiB + 16 | Ciphertext followed by its 16-byte tag |
| `sig` | bytes, 64 | Ed25519 signature |
| `item` | bytes, 16 | Item UUID |
| `nonce` | bytes, 24 | Random for every envelope |
| `vault` | bytes, 16 | Vault UUID |
| `device` | bytes, 16 | UUID of the device that wrote it |
| `key_gen` | unsigned, fits in `u32` | Generation of the vault key |
| `parents` | array of 0 to 64 byte strings of 32 | Revisions it comes from, strictly ascending |

The whole envelope is at most 64 MiB + 64 × 34 + 512 bytes.

## What each operation covers

Let `U` be the envelope **without `sig`**: a map of 8 entries, the rest in the same
order. Let `H` be the header: a map of 6 entries, `v`, `item`, `vault`, `device`,
`key_gen` and `parents`, in that order. `||` joins bytes, and `\0` is a zero byte.

```
ct       = XChaCha20-Poly1305(key, nonce, plaintext, AAD = H)
sig      = Ed25519(device key, "vaelik envelope v1 signature\0" || U)
revision = SHA-256("vaelik envelope v1 revision\0" || U)
```

`U` and `H` are encoded again, with their own map header (`a8`, `a6`); they are not
slices of the stored bytes. The revision is not a field: it is computed. Signature
checks are strict: no small-order keys and no malleable encodings.

`key` is the vault key of generation `key_gen`. The private metadata of a vault
uses the metadata key instead, with an all-zero `item`.

## Opening

1. Parse, with the limits above.
2. For an envelope received from elsewhere, verify `sig` with the public key that
   the account certified for `device`. An envelope this device already admitted
   may skip it: the tag still authenticates it.
3. Compare `vault`, `item` and `key_gen` with the ones **the caller expected**,
   never with what the envelope itself says.
4. Decrypt with `H` as AAD.

A vault has one writer today, so it also refuses an item whose `device` is not the
vault's own.

## Plaintext

The plaintext of an item is a map of 5 entries, in this order, with the same
encoding rules. The one of the private metadata is not: it is the `VKPM` packet of
[vault SQLite](vault-sqlite-v2.md#records).

| Key | Type | Value |
|---|---|---|
| `hlc` | unsigned | Clock of this write |
| `base` | unsigned, ≤ `hlc` | Oldest clock of any field |
| `body` | bytes, at most 64 MiB − 128 | CBOR map of the item, with its kind in `type`, kept as it is |
| `unset` | map text → unsigned | Fields that a write emptied, with their clock |
| `clocks` | map text → unsigned | Fields written after `base`, with their clock |

The body is ordinary CBOR: the encoding rules above do not reach inside it. The
fields of each kind of item have no spec yet; they are in
[`vaelik-proto`](../core/crates/vaelik-proto/src/lib.rs).

Each of the two maps holds at most 65,536 entries, with names of at most 4,096 bytes
in the canonical order, and no clock above `hlc`. The whole plaintext is at most
64 MiB. A single writer stores a snapshot: `base` = `hlc`, and both maps empty.

`hlc` is the greater of the Unix time in milliseconds shifted left by 16 bits, and
the last clock seen plus one.

## Example

`core/crates/vaelik-crypto/tests/fixtures/s4-envelope-v1.json` has the key, signing
seed, nonce, plaintext, AAD, revision and 304 bytes of an envelope. Its keys are
public test data. Its plaintext is a test string, not the map above.
`core/crates/vaelik-crypto/tests/vectors/new-names.py`, which shares no code with
Vaelik, makes its signature and its revision too.
