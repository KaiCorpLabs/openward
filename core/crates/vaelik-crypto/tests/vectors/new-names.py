#!/usr/bin/env python3
"""Seals the records of these vectors again with the names of today.

The names inside the data (headers, labels of the encryption) changed all at
once after 0.4, when OpenWard became Vaelik. This opens each record as it was
in v0.4.0-beta.10, with the old names, and seals what was in it with the new
ones and the same salts and nonces. None of it goes through our code: what it
writes says that the specifications in `spec/` are enough to make a record.
From the root of the repository:

    uv run --with argon2-cffi==25.1.0 --with pynacl==1.6.1 \\
        core/crates/vaelik-crypto/tests/vectors/new-names.py
"""

import hashlib
import hmac
import json
import pathlib
import subprocess

from argon2.low_level import Type, hash_secret_raw
from nacl import bindings as sodium
from nacl.signing import SigningKey

OLD = "v0.4.0-beta.10:core/crates/openward-crypto/tests/"
HERE = pathlib.Path(__file__).resolve().parent.parent
WAS, IS = b"openward ", b"vaelik "


def read(name):
    return json.loads(subprocess.check_output(["git", "show", OLD + name], cwd=HERE))


def write(name, vectors):
    text = json.dumps(vectors, indent=2, sort_keys=True, ensure_ascii=False)
    (HERE / name).write_text(text + "\n", encoding="utf-8")


def renamed(magic):
    assert magic[:2] == b"OW", magic
    return b"VK" + magic[2:]


def argon2id(password, params, salt):
    memory, passes = int.from_bytes(params[:4], "big"), int.from_bytes(params[4:], "big")
    return hash_secret_raw(password, salt, passes, memory, 1, 32, Type.ID)


def hkdf(salt, secret, info):
    prk = hmac.digest(salt, secret, "sha256")
    return hmac.digest(prk, info + b"\x01", "sha256")


def reseal(sealed, nonce, old, new):
    """`old` and `new`: the key and the AAD of each."""
    clear = sodium.crypto_aead_xchacha20poly1305_ietf_decrypt(sealed, old[1], nonce, old[0])
    return clear, sodium.crypto_aead_xchacha20poly1305_ietf_encrypt(clear, new[1], nonce, new[0])


def key_box(record, password, context):
    """OWKB: magic 4, version, params 8, salt 16, nonce 24, length 2, sealed."""
    prefix, sealed = record[:53], record[55:]
    assert len(sealed) == int.from_bytes(record[53:55], "big")
    key = argon2id(password, prefix[5:13], prefix[13:29])
    label = b"local key box v%d\0" % prefix[4]
    new = renamed(prefix[:4]) + prefix[4:]
    clear, sealed = reseal(
        sealed, prefix[29:], (key, WAS + label + prefix + context), (key, IS + label + new + context)
    )
    return clear, new + record[53:55] + sealed


def package(record, password, kit):
    """OWRP: magic 4, version, length 2, OWAP, params 8, salt 16, nonce 24,
    sealed 80."""
    end = 7 + int.from_bytes(record[5:7], "big")
    prefix, sealed = record[: end + 48], record[end + 48 :]
    assert len(sealed) == 80
    derived = argon2id(password, prefix[end : end + 8], prefix[end + 8 : end + 24])
    label = b"remote account package v%d\0" % prefix[4]
    new = renamed(prefix[:4]) + prefix[4:7] + renamed(prefix[7:11]) + prefix[11:]
    clear, sealed = reseal(
        sealed,
        prefix[end + 24 :],
        (hkdf(kit, derived, WAS + label + prefix), prefix),
        (hkdf(kit, derived, IS + label + new), new),
    )
    return clear, new + sealed


def kit_text(secret, name, magic):
    body = secret.hex().upper()
    check = hashlib.sha256(name + b"recovery kit checksum v1\0" + secret).hexdigest()[:8].upper()
    return "-".join([magic, *(body[i : i + 4] for i in range(0, 64, 4)), check])


def recovery():
    v = read("vectors/recovery-v1.json")
    kit = bytes([42] * 32)
    assert v["kit"] == kit_text(kit, WAS, "OWRK1")
    _, sealed = package(bytes.fromhex(v["package_hex"]), v["password"].encode(), kit)
    account = bytes.fromhex(v["account_hex"])
    v["account_hex"] = (renamed(account[:4]) + account[4:]).hex()
    v["kit"] = kit_text(kit, IS, "VKRK1")
    v["package_hex"] = sealed.hex()
    write("vectors/recovery-v1.json", v)


def passwords():
    for name in ("vectors/passwords-v1.json", "vectors/passwords-v2.json"):
        v = read(name)
        kit = bytes.fromhex(v["kit_secret_hex"])
        for r in v.get("records", [v]):
            # Version 1 took the bytes as typed; version 2, their NFC.
            password = bytes.fromhex(r.get("password_utf8_hex") or r["nfc_utf8_hex"])
            secret, r["key_box"] = key_box(bytes.fromhex(r.pop("owkb")), password, v["context_utf8"].encode())
            assert secret == v["secret_utf8"].encode()
            secret, r["package"] = package(bytes.fromhex(r.pop("owrp")), password, kit)
            assert secret.hex() == v["account_secret_hex"]
            for field in ("key_box", "package"):
                r[field] = r[field].hex()
        v["note"] += " Sealed again with Vaelik's names by new-names.py, with the same salts and nonces."
        write(name, v)


def envelope():
    v = read("fixtures/s4-envelope-v1.json")
    old = bytes.fromhex(v["envelope"])
    signer = SigningKey(bytes.fromhex(v["signing_seed"]))
    # A map of nine with "sig" and its 64 bytes; what is signed has eight.
    at = old.index(b"\x63sig\x58\x40")
    unsigned = b"\xa8" + old[1:at] + old[at + 70 :]
    signature = lambda name: signer.sign(name + b"envelope v1 signature\0" + unsigned).signature
    revision = lambda name: hashlib.sha256(name + b"envelope v1 revision\0" + unsigned).hexdigest()
    assert old[0] == 0xA9 and old[at + 6 : at + 70] == signature(WAS) and v["revision"] == revision(WAS)
    v["envelope"] = (old[: at + 6] + signature(IS) + old[at + 70 :]).hex()
    v["revision"] = revision(IS)
    v["producer"] += "; signed again with Vaelik's names by vectors/new-names.py"
    write("fixtures/s4-envelope-v1.json", v)


recovery()
passwords()
envelope()
