//! Private key files, read with `ssh-key` (through `russh`) as they are,
//! with one fix when it refuses them, and with the decryption of the other
//! formats done here.
//!
//! **Protected keys.** `russh` reads the OpenSSH format whole. Of the
//! others, it only knows a PEM encrypted with AES-128, and takes what comes
//! out for RSA; an encrypted PKCS#8 or PuTTY key without its passphrase is an
//! unreadable one, not one to ask about; and a passphrase given for a key
//! that has none makes it fail. So those are told apart here by what they
//! say of themselves ([`KeyError`]): protected, protected by something that
//! is not read here (and by what), or not a key. What is decrypted is read
//! by `russh` as the same key without a passphrase.
//!
//! **Short scalars.** OpenSSH writes an ECDSA private scalar as an `mpint`, which drops
//! leading zero bytes: a P-256 scalar below 2^247, about one key in 512
//! that `ssh-keygen` makes, takes 31 bytes, not 32 (or 33 with the sign
//! byte). `ssh-key` (0.7.0-rc.11 and rc.12) asks for at least 32 bytes and
//! refuses those keys with "length invalid", also once an encrypted one is
//! decrypted. RustCrypto/SSH#620 was fixed in PR #623 on 2026-11-10, but
//! the fix is not published yet (checked 2026-11-11: rc.12 is latest), and
//! `russh` pins rc.11. Here the scalar is padded with zeros to the curve's
//! size and the key read again, with the same 24-byte minimum as upstream.
//!
//! P-384 and P-521 keys with a short scalar load as they are (32 bytes is
//! well below their size), but they are padded the same way should that
//! change. PEM, PKCS#8 and PuTTY keys keep a scalar `ssh-key` reads.
//!
//! OpenSSH's format is first read as `ssh-key` does; the padding only runs
//! when it fails for that reason. After a successful read or
//! decryption, ECDSA scalars are checked too: leading zeros do not count
//! towards the minimum, including in keys the old parser already accepts.

use std::path::Path;

use data_encoding::{BASE64, HEXUPPER_PERMISSIVE};
use pkcs8::pkcs5::{self, pbes2};
use pkcs8::{EncryptedPrivateKeyInfoRef, ObjectIdentifier};
use russh::keys::ssh_key::cipher::Tag;
use russh::keys::ssh_key::encoding::pem::PemLabel;
use russh::keys::ssh_key::encoding::{self, Decode, DecodePem, Encode, Reader};
use russh::keys::ssh_key::{self, Cipher, Kdf, PrivateKey};
use zeroize::Zeroizing;

/// The start of OpenSSH's private key format (`PROTOCOL.key`).
const MAGIC: &[u8; 15] = b"openssh-key-v1\0";

/// Matches `elliptic_curve::SecretKey::MIN_SIZE` and RustCrypto/SSH#623.
const MIN_ECDSA_SCALAR_SIZE: usize = 24;

/// [`PrivateKey::from_openssh`], also for an unencrypted key with a short
/// ECDSA scalar. An encrypted key is read without decrypting it.
pub fn from_openssh(text: impl AsRef<[u8]>) -> ssh_key::Result<PrivateKey> {
    let text = text.as_ref();
    let key = match PrivateKey::from_openssh(text) {
        Err(e) if too_short(&e) => padded_pem(text).ok_or(e),
        other => other,
    }?;
    if too_many_rounds(&key) {
        return Err(encoding::Error::Overflow.into());
    }
    validate_scalar(key)
}

/// [`PrivateKey::decrypt`], also when the decrypted key has a short ECDSA
/// scalar.
pub fn decrypt(key: &PrivateKey, passphrase: impl AsRef<[u8]>) -> ssh_key::Result<PrivateKey> {
    let passphrase = passphrase.as_ref();
    if too_many_rounds(key) {
        return Err(encoding::Error::Overflow.into());
    }
    let key = match key.decrypt(passphrase) {
        Err(e) if too_short(&e) => key
            .to_bytes()
            .ok()
            .and_then(|bytes| padded(&bytes, Some(passphrase)))
            .ok_or(e),
        other => other,
    }?;
    validate_scalar(key)
}

/// Why a private key could not be read.
#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum KeyError {
    /// It has a passphrase, and none was given.
    #[error("the key is protected by a passphrase")]
    Encrypted,
    #[error("wrong passphrase")]
    WrongPassphrase,
    /// A key, but protected or made with something that is not read here:
    /// its name, or its object identifier. No passphrase will do.
    #[error("{0} is not supported")]
    Unsupported(String),
    #[error("{0}")]
    Unreadable(String),
}

/// The private key in `text` (OpenSSH, PEM, PKCS#8 or PuTTY's format),
/// decrypted with `passphrase` if it is protected. One that is not takes no
/// notice of it.
pub fn decode_secret_key(text: &str, passphrase: Option<&str>) -> Result<PrivateKey, KeyError> {
    let text = text.trim();
    let key = if text.starts_with(PUTTY) {
        putty(text, passphrase)
    } else {
        pem(text, passphrase)
    }?;
    validate_scalar(key).map_err(unreadable)
}

/// [`decode_secret_key`] on the file at `path`.
pub fn load_secret_key(
    path: impl AsRef<Path>,
    passphrase: Option<&str>,
) -> Result<PrivateKey, KeyError> {
    let path = path.as_ref();
    let text = std::fs::read_to_string(path)
        .map(Zeroizing::new)
        .map_err(|e| unreadable(format!("{}: {e}", path.display())))?;
    decode_secret_key(&text, passphrase).map_err(|e| match e {
        KeyError::Unreadable(why) => unreadable(format!("{}: {why}", path.display())),
        e => e,
    })
}

/// Whether the private key in `text` says that it is an RSA one, for one
/// that is not open yet. Protected in PKCS#8, it does not say what it is.
pub fn says_rsa(text: &str) -> bool {
    let text = text.trim();
    if text.starts_with(PUTTY) {
        // `PuTTY-User-Key-File-3: ssh-rsa`
        let first = text.lines().next().unwrap_or_default();
        return first.trim_end().ends_with(": ssh-rsa");
    }
    Pem::find(text).is_some_and(|block| block.label == "RSA PRIVATE KEY")
        || from_openssh(text).is_ok_and(|key| key.algorithm().is_rsa())
}

fn unreadable(why: impl std::fmt::Display) -> KeyError {
    KeyError::Unreadable(why.to_string())
}

/// What `russh` says of a key that has no passphrase, or no longer.
fn refused(e: russh::keys::Error) -> KeyError {
    use russh::keys::Error as E;
    match e {
        E::KeyIsEncrypted => KeyError::Encrypted,
        E::UnknownAlgorithm(oid) => KeyError::Unsupported(oid.to_string()),
        E::UnsupportedKeyType {
            key_type_string, ..
        } => KeyError::Unsupported(key_type_string),
        E::SshKey(ssh_key::Error::AlgorithmUnsupported { algorithm }) => {
            KeyError::Unsupported(algorithm.to_string())
        }
        e => unreadable(e),
    }
}

/// OpenSSH's own format, its armor removed, padding a short scalar.
fn openssh(bytes: &[u8], passphrase: Option<&str>) -> Result<PrivateKey, KeyError> {
    let refused = |e| refused(russh::keys::Error::SshKey(e));
    let key = match PrivateKey::from_bytes(bytes) {
        Err(e) if too_short(&e) => padded(bytes, None).ok_or(e),
        read => read,
    }
    .map_err(refused)?;
    if !key.is_encrypted() {
        return Ok(key);
    }
    if too_many_rounds(&key) {
        return Err(too_costly());
    }
    decrypt(&key, passphrase.ok_or(KeyError::Encrypted)?).map_err(|e| match e {
        // The two numbers a decrypted key starts with are not the same.
        ssh_key::Error::Crypto => KeyError::WrongPassphrase,
        e => refused(e),
    })
}

/// What it may take at most to open a protected key: the memory of its
/// derivation, in bytes; PBKDF2's rounds; Argon2's memory, in bytes, times
/// its passes; and the rounds of OpenSSH's bcrypt, each of them slow. The
/// file says how much it takes, before anyone knows if it is a key, and one
/// made for it would hang the app or use up its memory. Those that programs
/// make are far below.
const MAX_MEMORY: u64 = 1 << 30;
const MAX_ROUNDS: u32 = 10_000_000;
const MAX_WORK: u64 = 1 << 34;
const MAX_BCRYPT_ROUNDS: u32 = 10_000;

fn too_many_rounds(key: &PrivateKey) -> bool {
    matches!(key.kdf(), Kdf::Bcrypt { rounds, .. } if *rounds > MAX_BCRYPT_ROUNDS)
}

fn too_costly() -> KeyError {
    unreadable("opening it would take too much memory or time")
}

/// Whether `kdf` is within those, and `pkcs5` takes it: with a scrypt cost
/// that is not a power of two it panics.
fn affordable(kdf: &pbes2::Kdf) -> bool {
    match kdf {
        pbes2::Kdf::Pbkdf2(p) => p.iteration_count <= MAX_ROUNDS,
        pbes2::Kdf::Scrypt(p) => {
            let n = p.cost_parameter;
            let lanes = 128 * u64::from(p.block_size) * u64::from(p.parallelization);
            n > 1
                && n.is_power_of_two()
                && n.checked_mul(lanes).is_some_and(|all| all <= MAX_MEMORY)
        }
        _ => false,
    }
}

/// The start of PuTTY's format, before its version.
const PUTTY: &str = "PuTTY-User-Key-File-";

/// PuTTY's format (versions 2 and 3), which says in the clear whether it is
/// encrypted and with what.
fn putty(text: &str, passphrase: Option<&str>) -> Result<PrivateKey, KeyError> {
    let cipher = text.lines().find_map(|l| l.strip_prefix("Encryption: "));
    let sealed = match cipher.map(str::trim) {
        None | Some("none") => false,
        Some("aes256-cbc") => true,
        Some(other) => return Err(KeyError::Unsupported(other.to_owned())),
    };
    // All of them, if one is there twice: `ssh-key` takes the last.
    let most = |name: &str| {
        text.lines()
            .filter_map(|l| l.split_once(": ").filter(|(n, _)| *n == name))
            .filter_map(|(_, value)| value.parse::<u64>().ok())
            .max()
            .unwrap_or_default()
    };
    let memory = most("Argon2-Memory").saturating_mul(1024);
    if memory > MAX_MEMORY || memory.saturating_mul(most("Argon2-Passes")) > MAX_WORK {
        return Err(too_costly());
    }
    let passphrase = if sealed {
        Some(passphrase.ok_or(KeyError::Encrypted)?)
    } else {
        None
    };
    PrivateKey::from_ppk(text, passphrase.map(str::to_owned)).map_err(|e| {
        // The only thing the passphrase decides is whether its MAC is right.
        // `ssh-key` does not give the name of that error.
        if passphrase.is_some() && e.to_string().ends_with("incorrect MAC") {
            KeyError::WrongPassphrase
        } else {
            refused(russh::keys::Error::SshKey(e))
        }
    })
}

/// A key between `-----BEGIN` and `-----END`: OpenSSH's, OpenSSL's older PEM
/// (`RSA PRIVATE KEY`, `EC PRIVATE KEY`) or PKCS#8.
fn pem(text: &str, passphrase: Option<&str>) -> Result<PrivateKey, KeyError> {
    let block = Pem::find(text).ok_or_else(|| unreadable("not a private key"))?;
    let (label, der) = match (block.label, block.header("DEK-Info")) {
        // The block that was found, and not the text again: `russh` could
        // take it for another format, and derive a key without these limits.
        ("OPENSSH PRIVATE KEY", _) => return openssh(&block.der()?, passphrase),
        ("DSA PRIVATE KEY", _) => return Err(KeyError::Unsupported("DSA".into())),
        ("ENCRYPTED PRIVATE KEY", _) => ("PRIVATE KEY", sealed_pkcs8(&block.der()?, passphrase)?),
        (label, Some(info)) => (label, old_pem(info, &block.der()?, passphrase)?),
        (_, None) => return russh::keys::decode_secret_key(text, None).map_err(refused),
    };
    // Again as text, without a passphrase now.
    let body = Zeroizing::new(BASE64.encode(&der));
    let plain = Zeroizing::new(format!(
        "-----BEGIN {label}-----\n{}\n-----END {label}-----\n",
        body.as_str()
    ));
    russh::keys::decode_secret_key(&plain, None).map_err(refused)
}

/// The first private key of a PEM text; before it there may be its curve's
/// parameters, a certificate or attributes.
struct Pem<'a> {
    label: &'a str,
    /// `Proc-Type` and `DEK-Info`, when the older format encrypts it.
    headers: Vec<(&'a str, &'a str)>,
    /// Its base64, in one line.
    body: Zeroizing<String>,
}

impl<'a> Pem<'a> {
    fn find(text: &'a str) -> Option<Self> {
        let mut lines = text.lines().map(str::trim);
        let label = lines.find_map(|l| {
            l.strip_prefix("-----BEGIN ")?
                .strip_suffix("-----")
                .filter(|label| label.ends_with("PRIVATE KEY"))
        })?;
        let mut found = Self {
            label,
            headers: Vec::new(),
            // Whole from the start: growing would leave copies behind.
            body: Zeroizing::new(String::with_capacity(text.len())),
        };
        for line in lines {
            if line.starts_with("-----END ") {
                return Some(found);
            }
            match line.split_once(':') {
                Some((name, value)) => found.headers.push((name.trim(), value.trim())),
                None => found.body.push_str(line),
            }
        }
        // Without its last line: what it holds says whether it is whole.
        (!found.body.is_empty()).then_some(found)
    }

    fn header(&self, name: &str) -> Option<&'a str> {
        self.headers
            .iter()
            .find_map(|&(n, value)| (n == name).then_some(value))
    }

    fn der(&self) -> Result<Zeroizing<Vec<u8>>, KeyError> {
        BASE64
            .decode(self.body.as_bytes())
            .map(Zeroizing::new)
            .map_err(unreadable)
    }
}

/// What OpenSSL's older PEM keeps encrypted; `info` is its `DEK-Info`, the
/// cipher and its IV.
fn old_pem(
    info: &str,
    sealed: &[u8],
    passphrase: Option<&str>,
) -> Result<Zeroizing<Vec<u8>>, KeyError> {
    let (name, iv) = info
        .split_once(',')
        .ok_or_else(|| unreadable("a DEK-Info without its IV"))?;
    let cipher = match name.trim() {
        "AES-128-CBC" => Cipher::Aes128Cbc,
        "AES-192-CBC" => Cipher::Aes192Cbc,
        "AES-256-CBC" => Cipher::Aes256Cbc,
        "DES-EDE3-CBC" => Cipher::TdesCbc,
        other => return Err(KeyError::Unsupported(other.to_owned())),
    };
    let block = cipher.block_size();
    let (key_size, iv_size) = cipher.key_and_iv_size().unwrap_or_default();
    let iv = HEXUPPER_PERMISSIVE
        .decode(iv.trim().as_bytes())
        .map_err(unreadable)?;
    if iv.len() != iv_size || sealed.is_empty() || !sealed.len().is_multiple_of(block) {
        return Err(unreadable("an encrypted PEM key that is cut short"));
    }
    let passphrase = passphrase.ok_or(KeyError::Encrypted)?;

    // OpenSSL's `EVP_BytesToKey`: MD5, once, salted with the start of the IV.
    let mut key = Zeroizing::new(Vec::with_capacity(48));
    while key.len() < key_size {
        let mut hash = md5::Context::new();
        if let Some(last) = key.last_chunk::<16>() {
            hash.consume(last);
        }
        hash.consume(passphrase);
        hash.consume(&iv[..8]);
        key.extend_from_slice(&hash.finalize().0);
    }
    key.truncate(key_size);

    let mut plain = Zeroizing::new(sealed.to_vec());
    cipher
        .decrypt(&key, &iv, &mut plain, None)
        .map_err(unreadable)?;
    // Nothing checks the passphrase but what comes out: its padding, and one
    // DER sequence as long as the rest.
    unpadded(&plain, block)
        .filter(|der| element(SEQUENCE, der).is_some_and(|(_, rest)| rest.is_empty()))
        .map(|der| Zeroizing::new(der.to_vec()))
        .ok_or(KeyError::WrongPassphrase)
}

/// What comes before PKCS#7's padding, if that is how it ends.
fn unpadded(bytes: &[u8], block: usize) -> Option<&[u8]> {
    let n = usize::from(*bytes.last()?);
    let (data, padding) = bytes.split_at_checked(bytes.len().checked_sub(n)?)?;
    let whole = (1..=block).contains(&n) && padding.iter().all(|&b| usize::from(b) == n);
    whole.then_some(data)
}

/// An encrypted PKCS#8 key, decrypted.
fn sealed_pkcs8(sealed: &[u8], passphrase: Option<&str>) -> Result<Zeroizing<Vec<u8>>, KeyError> {
    check_pkcs8(sealed)?;
    let info = EncryptedPrivateKeyInfoRef::try_from(sealed).map_err(|e| {
        // A cipher or a derivation it does not know.
        if let pkcs8::Error::Asn1(e) = e
            && let pkcs8::der::ErrorKind::OidUnknown { oid } = e.kind()
        {
            KeyError::Unsupported(oid.to_string())
        } else {
            unreadable(e)
        }
    })?;
    if let pkcs5::EncryptionScheme::Pbes2(scheme) = &info.encryption_algorithm
        && !affordable(&scheme.kdf)
    {
        return Err(too_costly());
    }
    let passphrase = passphrase.ok_or(KeyError::Encrypted)?;
    match info.decrypt(passphrase) {
        Ok(plain) => Ok(Zeroizing::new(plain.as_bytes().to_vec())),
        // As with the older PEM: what comes out is not a key.
        Err(
            pkcs8::Error::EncryptedPrivateKey(pkcs5::Error::DecryptFailed) | pkcs8::Error::Asn1(_),
        ) => Err(KeyError::WrongPassphrase),
        Err(pkcs8::Error::EncryptedPrivateKey(pkcs5::Error::UnsupportedAlgorithm { oid })) => {
            Err(KeyError::Unsupported(oid.to_string()))
        }
        Err(e) => Err(unreadable(e)),
    }
}

/// What is looked at in an encrypted PKCS#8 key (`EncryptedPrivateKeyInfo`)
/// before `pkcs8` reads it: PKCS#5's first scheme and PKCS#12's are not
/// decrypted here, and it takes for granted that a 3DES IV is whole.
fn check_pkcs8(sealed: &[u8]) -> Result<(), KeyError> {
    let bad = || unreadable("not an encrypted PKCS#8 key");
    let oid = |bytes| ObjectIdentifier::from_bytes(bytes).map_err(|_| bad());
    let (info, _) = element(SEQUENCE, sealed).ok_or_else(bad)?;
    let (scheme, _) = element(SEQUENCE, info).ok_or_else(bad)?;
    let (name, parameters) = element(OID, scheme).ok_or_else(bad)?;
    let name = oid(name)?;
    if name != pbes2::PBES2_OID {
        return Err(KeyError::Unsupported(match name.to_string().as_str() {
            "1.2.840.113549.1.5.3" => "pbeWithMD5AndDES-CBC".into(),
            "1.2.840.113549.1.5.10" => "pbeWithSHA1AndDES-CBC".into(),
            "1.2.840.113549.1.12.1.3" => "pbeWithSHA1And3-KeyTripleDES-CBC".into(),
            other => other.to_owned(),
        }));
    }
    let (parameters, _) = element(SEQUENCE, parameters).ok_or_else(bad)?;
    let (_, cipher) = element(SEQUENCE, parameters).ok_or_else(bad)?;
    let (cipher, _) = element(SEQUENCE, cipher).ok_or_else(bad)?;
    let (name, iv) = element(OID, cipher).ok_or_else(bad)?;
    let name = oid(name)?;
    if name == pbes2::DES_EDE3_CBC_OID
        && element(OCTET_STRING, iv).is_none_or(|(iv, _)| iv.len() != 8)
    {
        return Err(bad());
    }
    Ok(())
}

/// DER's tags, of what is read by hand.
const OCTET_STRING: u8 = 0x04;
const OID: u8 = 0x06;
const SEQUENCE: u8 = 0x30;

/// The DER element that `bytes` starts with, if it is a `tag`: what it
/// holds, and what follows it.
fn element(tag: u8, bytes: &[u8]) -> Option<(&[u8], &[u8])> {
    let (&found, rest) = bytes.split_first()?;
    let (&first, rest) = rest.split_first()?;
    let (len, rest) = if first < 0x80 {
        (usize::from(first), rest)
    } else {
        let (size, rest) = rest.split_at_checked(usize::from(first & 0x7f))?;
        if size.is_empty() || size.len() > 4 {
            return None;
        }
        let len = size.iter().fold(0, |n, &b| (n << 8) | usize::from(b));
        (len, rest)
    };
    (found == tag).then(|| rest.split_at_checked(len)).flatten()
}

/// How `ssh-key` refuses a scalar shorter than it wants.
fn too_short(e: &ssh_key::Error) -> bool {
    matches!(e, ssh_key::Error::Encoding(encoding::Error::Length))
}

/// Count the magnitude, not the encoded width or an mpint's sign byte.
fn scalar_has_minimum_size(scalar: &[u8]) -> bool {
    scalar
        .iter()
        .position(|&byte| byte != 0)
        .is_some_and(|first| scalar.len() - first >= MIN_ECDSA_SCALAR_SIZE)
}

fn validate_scalar(key: PrivateKey) -> ssh_key::Result<PrivateKey> {
    if let Some(ecdsa) = key.key_data().ecdsa()
        && !scalar_has_minimum_size(ecdsa.private_key_bytes())
    {
        return Err(encoding::Error::Length.into());
    }
    Ok(key)
}

/// The bytes of an OpenSSH private key file, its PEM armor removed.
struct Armored(Zeroizing<Vec<u8>>);

impl PemLabel for Armored {
    const PEM_LABEL: &'static str = "OPENSSH PRIVATE KEY";
}

impl Decode for Armored {
    type Error = encoding::Error;

    fn decode(reader: &mut impl Reader) -> encoding::Result<Self> {
        let mut bytes = Zeroizing::new(vec![0; reader.remaining_len()]);
        reader.read(&mut bytes)?;
        Ok(Self(bytes))
    }
}

fn padded_pem(text: &[u8]) -> Option<PrivateKey> {
    padded(&Armored::decode_pem(text).ok()?.0, None)
}

/// The key in `bytes` (OpenSSH's format, armor removed), decrypted with
/// `passphrase` if it is encrypted, with its ECDSA scalar padded to the
/// curve's size: `None` when no scalar was short, or the key cannot be
/// read anyway.
fn padded(bytes: &[u8], passphrase: Option<&[u8]>) -> Option<PrivateKey> {
    let r = &mut &*bytes;
    if <[u8; 15]>::decode(r).ok()? != *MAGIC {
        return None;
    }
    let cipher = Cipher::new(&String::decode(r).ok()?).ok()?;
    let kdf = Kdf::decode(r).ok()?;
    if u32::decode(r).ok()? != 1 {
        return None;
    }
    let public = Vec::<u8>::decode(r).ok()?;
    let mut private = Zeroizing::new(Vec::<u8>::decode(r).ok()?);
    if cipher.is_some() {
        // AEAD ciphers put their tag after the private section.
        let tag = if cipher.has_tag() {
            let mut tag = Tag::default();
            let (bytes, rest) = r.split_at_checked(tag.len())?;
            tag.copy_from_slice(bytes);
            *r = rest;
            Some(tag)
        } else {
            None
        };
        let (key, iv) = kdf.derive_key_and_iv(cipher, passphrase?).ok()?;
        cipher.decrypt(&key, &iv, &mut private, tag).ok()?;
    }
    if !r.is_empty() {
        return None;
    }
    let private = padded_private(&private)?;

    let mut out = Zeroizing::new(Vec::new());
    out.extend_from_slice(MAGIC);
    Cipher::None.as_str().encode(&mut *out).ok()?;
    // `none`, and no KDF options.
    Kdf::None.encode(&mut *out).ok()?;
    1u32.encode(&mut *out).ok()?;
    public.encode(&mut *out).ok()?;
    private.encode(&mut *out).ok()?;
    PrivateKey::from_bytes(&out).ok()
}

/// The private section of a decrypted key (checkints, key, comment,
/// padding) with its ECDSA scalar padded, and padded again for no cipher.
fn padded_private(private: &[u8]) -> Option<Zeroizing<Vec<u8>>> {
    let r = &mut &*private;
    let check = u32::decode(r).ok()?;
    if u32::decode(r).ok()? != check {
        return None;
    }
    let algorithm = String::decode(r).ok()?;
    let size = match algorithm.as_str() {
        "ecdsa-sha2-nistp256" => 32,
        "ecdsa-sha2-nistp384" => 48,
        "ecdsa-sha2-nistp521" => 66,
        _ => return None,
    };
    let curve = Vec::<u8>::decode(r).ok()?;
    let point = Vec::<u8>::decode(r).ok()?;
    let scalar = Zeroizing::new(Vec::<u8>::decode(r).ok()?);
    // A positive mpint shorter than the curve, with upstream's size floor
    // enforced before padding. Redundant zeros cannot make a weak scalar
    // meet the minimum.
    if !scalar_has_minimum_size(&scalar) || scalar.len() >= size || scalar[0] & 0x80 != 0 {
        return None;
    }
    let comment = Vec::<u8>::decode(r).ok()?;
    // The padding as `PROTOCOL.key` has it: 1, 2, 3…, under a block of 16
    // (PuTTYgen writes a whole one).
    if r.len() > 16 || !r.iter().zip(1..).all(|(&b, i)| b == i) {
        return None;
    }

    let mut scalar_bytes = Zeroizing::new(vec![0; size]);
    scalar_bytes[size - scalar.len()..].copy_from_slice(&scalar);
    let mut out = Zeroizing::new(Vec::new());
    check.encode(&mut *out).ok()?;
    check.encode(&mut *out).ok()?;
    algorithm.encode(&mut *out).ok()?;
    curve.encode(&mut *out).ok()?;
    point.encode(&mut *out).ok()?;
    scalar_bytes.encode(&mut *out).ok()?;
    comment.encode(&mut *out).ok()?;
    let padding = Cipher::None.padding_len(out.len());
    out.extend((1..=16u8).take(padding));
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use russh::keys::ssh_key::encoding::{EncodePem, Writer};
    use russh::keys::ssh_key::{EcdsaCurve, LineEnding, PublicKey};

    impl Encode for Armored {
        fn encoded_len(&self) -> encoding::Result<usize> {
            Ok(self.0.len())
        }

        fn encode(&self, writer: &mut impl Writer) -> encoding::Result<()> {
            writer.write(&self.0)
        }
    }

    /// Keys made by `ssh-keygen` (OpenSSH 10.5) whose ECDSA scalar is short:
    /// 31 bytes for P-256, 47 for P-384, 64 for P-521. Test material only.
    fn fixture(name: &str) -> String {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures");
        std::fs::read_to_string(path.join(name)).unwrap()
    }

    // Of the keys in tests/fixtures, made when the app had its old name.
    const PASSPHRASE: &str = "openward-test";

    fn p256_public() -> PublicKey {
        PublicKey::from_openssh(fixture("ecdsa-p256-short.pub").trim()).unwrap()
    }

    /// Parser inputs with a chosen scalar encoding. Reuse a fixture's
    /// public point: these synthetic keys are not used to sign anything.
    fn scalar_pem(name: &str, scalar: &[u8], cipher: Cipher) -> Zeroizing<String> {
        let key = from_openssh(fixture(name)).unwrap();
        let ecdsa = key.key_data().ecdsa().unwrap();
        let mut private = Zeroizing::new(Vec::new());
        1u32.encode(&mut *private).unwrap();
        1u32.encode(&mut *private).unwrap();
        key.algorithm().as_str().encode(&mut *private).unwrap();
        ecdsa.curve().as_str().encode(&mut *private).unwrap();
        ecdsa.public_key_bytes().encode(&mut *private).unwrap();
        scalar.encode(&mut *private).unwrap();
        "scalar boundary test".encode(&mut *private).unwrap();
        let padding = cipher.padding_len(private.len());
        private.extend((1..=16u8).take(padding));

        let kdf = if cipher.is_some() {
            Kdf::Bcrypt {
                salt: vec![0; 16],
                rounds: 1,
            }
        } else {
            Kdf::None
        };
        let tag = if cipher.is_some() {
            let (key, iv) = kdf
                .derive_key_and_iv(cipher, PASSPHRASE.as_bytes())
                .unwrap();
            cipher.encrypt(&key, &iv, &mut private).unwrap()
        } else {
            None
        };
        let mut bytes = Zeroizing::new(Vec::new());
        bytes.extend_from_slice(MAGIC);
        cipher.as_str().encode(&mut *bytes).unwrap();
        kdf.encode(&mut *bytes).unwrap();
        1u32.encode(&mut *bytes).unwrap();
        key.public_key()
            .to_bytes()
            .unwrap()
            .encode(&mut *bytes)
            .unwrap();
        private.encode(&mut *bytes).unwrap();
        if let Some(tag) = tag {
            bytes.extend_from_slice(&tag);
        }
        Zeroizing::new(Armored(bytes).encode_pem_string(LineEnding::LF).unwrap())
    }

    #[test]
    fn ecdsa_scalars_below_24_bytes_are_rejected_even_with_leading_zeros() {
        for (name, size) in [
            ("ecdsa-p256-short", 32),
            ("ecdsa-p384-short", 48),
            ("ecdsa-p521-short", 66),
        ] {
            for len in [0, 1, 23] {
                for width in [len, size, size + 1] {
                    let mut scalar = vec![0; width - len];
                    scalar.extend(vec![0x42; len]);
                    for cipher in [Cipher::None, Cipher::Aes256Ctr] {
                        let text = scalar_pem(name, &scalar, cipher);
                        if cipher.is_none() {
                            assert!(
                                from_openssh(text.as_bytes()).is_err(),
                                "{name}: {len}/{width}"
                            );
                        } else {
                            let encrypted = from_openssh(text.as_bytes()).unwrap();
                            assert!(
                                decrypt(&encrypted, PASSPHRASE).is_err(),
                                "{name}: {len}/{width}"
                            );
                        }
                        assert!(
                            decode_secret_key(&text, Some(PASSPHRASE)).is_err(),
                            "{name}: {len}/{width}"
                        );
                    }
                }
            }
        }
    }

    #[test]
    fn ecdsa_scalars_at_the_24_byte_floor_load_with_or_without_padding() {
        for (name, size) in [
            ("ecdsa-p256-short", 32),
            ("ecdsa-p384-short", 48),
            ("ecdsa-p521-short", 66),
        ] {
            for width in [24, size] {
                let mut scalar = vec![0; width - 24];
                scalar.extend([0x42; 24]);
                for cipher in [Cipher::None, Cipher::Aes256Ctr] {
                    let text = scalar_pem(name, &scalar, cipher);
                    let key = from_openssh(text.as_bytes()).unwrap();
                    let key = if key.is_encrypted() {
                        decrypt(&key, PASSPHRASE).unwrap()
                    } else {
                        key
                    };
                    let bytes = key.key_data().ecdsa().unwrap().private_key_bytes();
                    assert_eq!(&bytes[size - 24..], &[0x42; 24]);
                    assert!(decode_secret_key(&text, Some(PASSPHRASE)).is_ok());
                }
            }
        }
    }

    #[test]
    fn ssh_key_still_refuses_a_short_p256_scalar() {
        // When this fails, `ssh-key` reads them itself and this module can go.
        let e = PrivateKey::from_openssh(fixture("ecdsa-p256-short")).unwrap_err();
        assert!(too_short(&e), "{e:?}");
        let encrypted = PrivateKey::from_openssh(fixture("ecdsa-p256-short-aes256-ctr")).unwrap();
        let e = encrypted.decrypt(PASSPHRASE).unwrap_err();
        assert!(too_short(&e), "{e:?}");
    }

    #[test]
    fn a_short_p256_scalar_is_padded() {
        let key = from_openssh(fixture("ecdsa-p256-short")).unwrap();
        assert_eq!(key.public_key().key_data(), p256_public().key_data());
        assert_eq!(key.comment().as_str_lossy(), "openward-test-p256-short");
        assert!(!key.is_encrypted());
        let scalar = key.key_data().ecdsa().unwrap().private_key_bytes();
        assert_eq!(scalar.len(), 32);
        assert_eq!(scalar[0], 0);

        // It signs, and the signature checks with the public key.
        let sig = key.sign("vaelik", ssh_key::HashAlg::Sha256, b"m").unwrap();
        p256_public()
            .verify("vaelik", b"m", &sig)
            .expect("signature from the padded key");
    }

    #[test]
    fn an_encrypted_short_p256_scalar_is_padded_once_decrypted() {
        for cipher in ["aes256-ctr", "aes256-gcm", "chacha20-poly1305"] {
            let text = fixture(&format!("ecdsa-p256-short-{cipher}"));
            let encrypted = from_openssh(&text).unwrap();
            assert!(encrypted.is_encrypted(), "{cipher}");
            assert_eq!(encrypted.cipher().as_str().split('@').next(), Some(cipher));

            let key = decrypt(&encrypted, PASSPHRASE).unwrap();
            assert_eq!(key.public_key().key_data(), p256_public().key_data());
            assert!(!key.is_encrypted());

            let key = decode_secret_key(&text, Some(PASSPHRASE)).unwrap();
            assert_eq!(key.public_key().key_data(), p256_public().key_data());

            // A wrong passphrase is still wrong, and says the same.
            let wrong = decrypt(&encrypted, "wrong").unwrap_err();
            assert!(
                matches!(wrong, ssh_key::Error::Crypto),
                "{cipher}: {wrong:?}"
            );
            assert_eq!(
                decode_secret_key(&text, Some("wrong")),
                Err(KeyError::WrongPassphrase)
            );
            assert_eq!(decode_secret_key(&text, None), Err(KeyError::Encrypted));
        }
    }

    /// Made with `openssl`, and PuTTY's from `ssh-key`'s own tests.
    fn format(name: &str) -> String {
        fixture(&format!("formats/{name}"))
    }

    fn public(name: &str) -> PublicKey {
        PublicKey::from_openssh(&format(&format!("{name}.pub"))).unwrap()
    }

    #[test]
    fn a_protected_rsa_key_says_what_it_is_except_in_pkcs8() {
        for (name, says) in [
            ("rsa-aes128.openssl", true),
            ("putty-rsa_3072.ppk", true),
            ("putty-rsa_3072-v2.ppk", true),
            ("rsa-aes256-sha256.pk8", false),
            ("ec-aes128.openssl", false),
            ("putty-ed25519.ppk", false),
            ("ed25519-aes256-sha256.pk8", false),
        ] {
            assert_eq!(says_rsa(&format(name)), says, "{name}");
        }
        assert!(!says_rsa("not a key"));
    }

    /// CX-112: what is protected asks for its passphrase, in every format.
    #[test]
    fn a_protected_key_of_any_format_says_so_and_opens() {
        const PUTTYS: &str = "123";
        for (name, of, phrase) in [
            ("rsa-aes128.openssl", "rsa", PASSPHRASE),
            ("rsa-aes192.openssl", "rsa", PASSPHRASE),
            ("rsa-aes256.openssl", "rsa", PASSPHRASE),
            ("rsa-des3.openssl", "rsa", PASSPHRASE),
            ("ec-aes128.openssl", "ec", PASSPHRASE),
            ("ec-aes256.openssl", "ec", PASSPHRASE),
            ("ec-des3.openssl", "ec", PASSPHRASE),
            ("rsa-aes256-sha256.pk8", "rsa", PASSPHRASE),
            ("rsa-aes128-sha1.pk8", "rsa", PASSPHRASE),
            ("ec-aes256-sha512.pk8", "ec", PASSPHRASE),
            ("ec-des3-sha1.pk8", "ec", PASSPHRASE),
            ("ec-aes256-scrypt.pk8", "ec", PASSPHRASE),
            ("ed25519-aes256-sha256.pk8", "ed25519", PASSPHRASE),
            ("putty-ed25519.ppk", "putty-ed25519", PUTTYS),
            ("putty-ecdsa_p256.ppk", "putty-ecdsa_p256", PUTTYS),
            ("putty-rsa_3072.ppk", "putty-rsa_3072", PUTTYS),
            ("putty-rsa_3072-v2.ppk", "putty-rsa_3072", PUTTYS),
        ] {
            let unix = format(name).replace("\r\n", "\n");
            for text in [unix.clone(), unix.replace('\n', "\r\n")] {
                let read = |phrase| decode_secret_key(&text, phrase);
                assert_eq!(read(None), Err(KeyError::Encrypted), "{name}");
                for wrong in ["", "wrong"] {
                    assert_eq!(read(Some(wrong)), Err(KeyError::WrongPassphrase), "{name}");
                }
                let key = read(Some(phrase)).unwrap_or_else(|e| panic!("{name}: {e}"));
                assert_eq!(key.public_key().key_data(), public(of).key_data(), "{name}");
                assert!(!key.is_encrypted(), "{name}");
            }
        }
    }

    /// Whoever asked for the passphrase too soon does not lose the key.
    #[test]
    fn a_key_without_a_passphrase_takes_no_notice_of_one() {
        for (name, of) in [
            ("rsa.openssl", "rsa"),
            ("rsa.pk8", "rsa"),
            ("ec.openssl", "ec"),
            ("ec.pk8", "ec"),
            ("ed25519.pk8", "ed25519"),
        ] {
            for phrase in [None, Some(PASSPHRASE)] {
                let key = decode_secret_key(&format(name), phrase)
                    .unwrap_or_else(|e| panic!("{name}: {e}"));
                assert_eq!(key.public_key().key_data(), public(of).key_data(), "{name}");
            }
        }
    }

    /// No passphrase opens these: they are not asked for one.
    #[test]
    fn a_key_protected_by_something_else_says_by_what() {
        let mut other_putty = format("putty-ed25519.ppk");
        other_putty = other_putty.replace("aes256-cbc", "aes512-cbc");
        for (text, what) in [
            (format("rsa-des.openssl"), "DES-CBC"),
            (format("ec-pbes1-des-md5.pk8"), "pbeWithMD5AndDES-CBC"),
            (
                format("ec-pkcs12-3des.pk8"),
                "pbeWithSHA1And3-KeyTripleDES-CBC",
            ),
            (other_putty, "aes512-cbc"),
        ] {
            for phrase in [None, Some(PASSPHRASE)] {
                assert_eq!(
                    decode_secret_key(&text, phrase),
                    Err(KeyError::Unsupported(what.into()))
                );
            }
        }
    }

    /// `openssl ecparam -genkey` writes the curve before the key, and
    /// `openssl pkcs12` attributes and certificates.
    #[test]
    fn what_comes_before_a_pem_key_does_not_matter() {
        let before = "Bag Attributes\n    friendlyName: demo\n\
                      -----BEGIN EC PARAMETERS-----\nBggqhkjOPQMBBw==\n\
                      -----END EC PARAMETERS-----\n";
        for name in ["ec-aes256.openssl", "ec-aes256-sha512.pk8", "ec.openssl"] {
            let text = format!("{before}{}", format(name));
            let key = decode_secret_key(&text, Some(PASSPHRASE))
                .unwrap_or_else(|e| panic!("{name}: {e}"));
            assert_eq!(key.public_key().key_data(), public("ec").key_data());
        }
    }

    /// A key cut anywhere is refused, whatever its format, and never opens.
    #[test]
    fn a_protected_key_cut_short_is_refused() {
        for name in ["ec-aes256.openssl", "ec-des3-sha1.pk8", "putty-ed25519.ppk"] {
            let text = format(name);
            // Of a PEM key, the last line may be missing, and nothing else.
            let whole = match text.find("-----END ") {
                Some(end) => {
                    let whole = text[..end].trim_end();
                    assert!(decode_secret_key(whole, Some(PASSPHRASE)).is_ok(), "{name}");
                    whole.len()
                }
                None => text.trim_end().len(),
            };
            for len in 0..whole - 1 {
                assert!(
                    decode_secret_key(&text[..len], Some(PASSPHRASE)).is_err(),
                    "{name}: {len}"
                );
            }
            // Whole by its marks, with some of it missing.
            let lines: Vec<&str> = text.lines().collect();
            for skip in 1..lines.len() - 1 {
                let mut lines = lines.clone();
                lines.remove(skip);
                let _ = decode_secret_key(&lines.join("\n"), Some(PASSPHRASE));
            }
        }
        let empty = "-----BEGIN ENCRYPTED PRIVATE KEY-----\n-----END ENCRYPTED PRIVATE KEY-----";
        assert!(matches!(
            decode_secret_key(empty, Some(PASSPHRASE)),
            Err(KeyError::Unreadable(_))
        ));
    }

    /// A PKCS#8 key encrypted with nothing, as `kdf` says.
    fn sealed_with(kdf: pbes2::Kdf) -> String {
        use pkcs8::der::{Encode, asn1::OctetStringRef};
        let info = EncryptedPrivateKeyInfoRef {
            encryption_algorithm: pkcs5::EncryptionScheme::Pbes2(pbes2::Parameters {
                kdf,
                encryption: pbes2::EncryptionScheme::Aes256Cbc { iv: [7; 16] },
            }),
            encrypted_data: OctetStringRef::new(&[7; 48]).unwrap(),
        };
        let body = BASE64.encode(&info.to_der().unwrap());
        format!(
            "-----BEGIN ENCRYPTED PRIVATE KEY-----\n{body}\n-----END ENCRYPTED PRIVATE KEY-----"
        )
    }

    /// The file says what it takes to derive its key: one that asks for all
    /// the memory, or for hours, is refused without a try.
    #[test]
    fn a_key_that_would_take_too_much_to_open_is_refused() {
        let salt = pbes2::Salt::new([7; 16]).unwrap();
        let scrypt = |cost_parameter, block_size, parallelization| {
            pbes2::Kdf::Scrypt(pbes2::ScryptParams {
                salt,
                cost_parameter,
                block_size,
                parallelization,
                key_length: None,
            })
        };
        let pbkdf2 = |iteration_count| {
            pbes2::Kdf::Pbkdf2(pbes2::Pbkdf2Params {
                salt,
                iteration_count,
                key_length: None,
                prf: pbes2::Pbkdf2Prf::HmacWithSha256,
            })
        };
        let putty = |name: &str, value: &str| {
            let text = format("putty-ed25519.ppk").replace("\r\n", "\n");
            let line = text.lines().find(|l| l.starts_with(name)).unwrap();
            let other = format!("{name}: {value}");
            // In its place, and before it: the last one counts, but both do.
            let twice = format!("{other}\n{line}");
            [text.replace(line, &other), text.replace(line, &twice)]
        };
        let mut costly = vec![
            sealed_with(scrypt(0, 8, 1)),
            sealed_with(scrypt(1, 8, 1)),
            sealed_with(scrypt((1 << 14) + 1, 8, 1)),
            sealed_with(scrypt(1 << 47, 8, 1)),
            sealed_with(scrypt(1 << 63, u16::MAX, u16::MAX)),
            sealed_with(scrypt(1 << 14, 8, u16::MAX)),
            sealed_with(pbkdf2(u32::MAX)),
        ];
        costly.extend(putty("Argon2-Memory", "4294967295"));
        costly.extend(putty("Argon2-Passes", "4294967295"));
        for text in costly {
            for phrase in [None, Some(PASSPHRASE)] {
                assert_eq!(
                    decode_secret_key(&text, phrase),
                    Err(too_costly()),
                    "{text}"
                );
            }
        }
        // OpenSSH's format, whose rounds come after `bcrypt` and its salt.
        let text = fixture("ecdsa-p256-short-aes256-ctr");
        let mut bytes = Pem::find(&text).unwrap().der().unwrap();
        let at = bytes.windows(6).position(|w| w == b"bcrypt").unwrap() + 6;
        // The options' size, the salt's, the salt and the rounds.
        let at = at + 4 + 4 + 16;
        assert_eq!(bytes[at - 20..at - 16], 16u32.to_be_bytes());
        bytes[at..at + 4].copy_from_slice(&u32::MAX.to_be_bytes());
        let body = BASE64.encode(&bytes);
        let lines: Vec<&str> = (0..body.len())
            .step_by(70)
            .map(|at| &body[at..body.len().min(at + 70)])
            .collect();
        let bcrypt = format!(
            "-----BEGIN OPENSSH PRIVATE KEY-----\n{}\n-----END OPENSSH PRIVATE KEY-----\n",
            lines.join("\n")
        );
        for phrase in [None, Some(PASSPHRASE)] {
            assert_eq!(decode_secret_key(&bcrypt, phrase), Err(too_costly()));
        }
        // Nor is it kept in the vault, where its passphrase would be asked
        // for.
        assert!(matches!(
            from_openssh(&bcrypt),
            Err(ssh_key::Error::Encoding(encoding::Error::Overflow))
        ));

        // One format inside another: the first one's rules are for both.
        let inside = sealed_with(scrypt(1 << 47, 8, 1));
        let inside = inside.lines().take(2).collect::<Vec<_>>().join("\n");
        let nested = format!(
            "-----BEGIN OPENSSH PRIVATE KEY-----\nProc-Type: 4,ENCRYPTED\n{inside}\n\
             -----END OPENSSH PRIVATE KEY-----"
        );
        assert!(matches!(
            decode_secret_key(&nested, Some(PASSPHRASE)),
            Err(KeyError::Unreadable(_))
        ));

        // What OpenSSL does unless told otherwise is not much.
        for kdf in [scrypt(1 << 14, 8, 1), pbkdf2(2048)] {
            assert_eq!(
                decode_secret_key(&sealed_with(kdf), Some(PASSPHRASE)),
                Err(KeyError::WrongPassphrase)
            );
        }
    }

    #[test]
    fn russh_s_loader_reads_it_too() {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/ecdsa-p256-short");
        let key = load_secret_key(&path, None).unwrap();
        assert_eq!(key.public_key().key_data(), p256_public().key_data());
        // And through the connection's loader, with or without a passphrase.
        assert!(crate::client::load_key(&path, None).is_ok());
        let encrypted = path.with_file_name("ecdsa-p256-short-aes256-ctr");
        let key = crate::client::load_key(&encrypted, Some(PASSPHRASE)).unwrap();
        assert_eq!(key.public_key().key_data(), p256_public().key_data());
        assert!(matches!(
            crate::client::load_key(&encrypted, None),
            Err(crate::client::KeyError::Encrypted)
        ));
        assert!(matches!(
            crate::client::load_key(&encrypted, Some("wrong")),
            Err(crate::client::KeyError::WrongPassphrase)
        ));
    }

    #[test]
    fn with_windows_line_endings_too() {
        // As a key pasted on Windows comes, or a checkout there.
        let crlf = |name| fixture(name).replace("\r\n", "\n").replace('\n', "\r\n");
        assert!(from_openssh(crlf("ecdsa-p256-short")).is_ok());
        assert!(decode_secret_key(&crlf("ecdsa-p256-short"), None).is_ok());
        let text = crlf("ecdsa-p256-short-aes256-gcm");
        assert!(decode_secret_key(&text, Some(PASSPHRASE)).is_ok());
        assert!(decrypt(&from_openssh(&text).unwrap(), PASSPHRASE).is_ok());
    }

    #[test]
    fn p384_and_p521_short_scalars_load() {
        for (name, curve, size) in [
            ("ecdsa-p384-short", EcdsaCurve::NistP384, 48),
            ("ecdsa-p521-short", EcdsaCurve::NistP521, 66),
        ] {
            let key = from_openssh(fixture(name)).unwrap();
            let ecdsa = key.key_data().ecdsa().unwrap();
            assert_eq!(ecdsa.curve(), curve);
            assert_eq!(ecdsa.private_key_bytes().len(), size);
            assert_eq!(ecdsa.private_key_bytes()[0], 0, "{name}");
            // And so does what the fix makes of them.
            let bytes = Armored::decode_pem(fixture(name)).unwrap().0;
            let fixed = padded(&bytes, None).unwrap();
            assert_eq!(fixed, key);
        }
    }

    #[test]
    fn a_padded_key_written_again_reads_back() {
        let key = from_openssh(fixture("ecdsa-p256-short")).unwrap();
        let text = key.to_openssh(LineEnding::LF).unwrap();
        // Written by `ssh-key`, the scalar has its 32 bytes: no fix needed.
        let again = PrivateKey::from_openssh(&*text).unwrap();
        assert_eq!(again, key);
    }

    #[test]
    fn other_keys_are_left_to_ssh_key() {
        // A full-length scalar: nothing to pad, so no second reading.
        let key = from_openssh(fixture("ecdsa-p256-short")).unwrap();
        let bytes = key.to_bytes().unwrap();
        assert!(padded(&bytes, None).is_none());
        // Not a key at all: `ssh-key`'s own error.
        assert!(from_openssh("not a key").is_err());
        assert!(decode_secret_key("not a key", None).is_err());
        // Cut short: refused, not read past its end.
        let mut bytes = Armored::decode_pem(fixture("ecdsa-p256-short")).unwrap().0;
        for len in (0..bytes.len()).rev() {
            bytes.truncate(len);
            assert!(padded(&bytes, None).is_none(), "{len}");
        }
    }

    /// Any file may be picked as a key. Never with a passphrase: a changed
    /// key may ask for as many rounds as are allowed, and each case would
    /// take minutes.
    mod hostile {
        use super::*;
        use proptest::collection::vec;
        use proptest::prelude::*;
        use proptest::sample::{Index, select};

        fn magnitude(scalar: &[u8]) -> &[u8] {
            let zeros = scalar.iter().take_while(|&&b| b == 0).count();
            &scalar[zeros..]
        }

        /// Places of a file, and what is put there: a byte, or its end.
        fn edits() -> impl Strategy<Value = Vec<(Index, Option<u8>)>> {
            let put = prop_oneof![
                8 => select(&b"ABYZabyz0189+/=-:, \n"[..]).prop_map(Some),
                8 => any::<u8>().prop_map(Some),
                1 => Just(None),
            ];
            vec((any::<Index>(), put), 1..4)
        }

        fn edited(bytes: &[u8], edits: &[(Index, Option<u8>)]) -> Vec<u8> {
            let mut out = bytes.to_vec();
            for (at, put) in edits {
                if out.is_empty() {
                    break;
                }
                let at = at.index(out.len());
                match put {
                    Some(byte) => out[at] = *byte,
                    None => out.truncate(at),
                }
            }
            out
        }

        /// The key file `name`, changed in its text and, if it is PEM, in
        /// what its base64 holds, which most changes to the text would only
        /// make impossible to decode.
        fn changed(name: &str, edits: &[(Index, Option<u8>)]) -> Vec<String> {
            let text = fixture(name);
            let mut out = vec![String::from_utf8_lossy(&edited(text.as_bytes(), edits)).into()];
            if let Some(block) = Pem::find(&text) {
                let headers: String = block
                    .headers
                    .iter()
                    .map(|(name, value)| format!("{name}: {value}\n"))
                    .collect();
                let body = BASE64.encode(&edited(&block.der().unwrap(), edits));
                let label = block.label;
                out.push(format!(
                    "-----BEGIN {label}-----\n{headers}{body}\n-----END {label}-----\n"
                ));
            }
            out
        }

        /// Read or refused; if read, with nothing left to open and a scalar
        /// that is not too short.
        fn read_or_refused(text: &str) -> Result<(), TestCaseError> {
            let _ = says_rsa(text);
            if let Ok(key) = decode_secret_key(text, None) {
                prop_assert!(!key.is_encrypted());
                if let Some(ecdsa) = key.key_data().ecdsa() {
                    prop_assert!(magnitude(ecdsa.private_key_bytes()).len() >= 24);
                }
            }
            Ok(())
        }

        proptest! {
            #![proptest_config(ProptestConfig::with_cases(256))]

            /// Of any length and however many zeros it starts with: a short
            /// one is refused, one written as OpenSSH does is read, and what
            /// is read is the number that was there.
            #[test]
            fn a_scalar_is_read_as_it_is_or_refused(
                (name, size) in select(&[
                    ("ecdsa-p256-short", 32),
                    ("ecdsa-p384-short", 48),
                    ("ecdsa-p521-short", 66),
                ][..]),
                zeros in prop_oneof![2 => 0..=1usize, 1 => 0..=8usize],
                rest in vec(any::<u8>(), 0..=62),
            ) {
                // 66 bytes and its sign at most, and some more.
                let mut scalar = vec![0; zeros];
                scalar.extend(rest);
                let number = magnitude(&scalar);
                let text = scalar_pem(name, &scalar, Cipher::None);
                let key = from_openssh(text.as_bytes());
                prop_assert_eq!(key.is_ok(), decode_secret_key(&text, None).is_ok());

                // An `mpint`: a zero before it only if it would be negative.
                let mpint = match scalar.as_slice() {
                    [0, next, ..] => *next >= 0x80,
                    [first, ..] => *first < 0x80,
                    [] => false,
                };
                if number.len() < 24 {
                    prop_assert!(key.is_err());
                } else if mpint && number.len() <= size {
                    prop_assert!(key.is_ok(), "{:?}", key);
                }
                if let Ok(key) = key {
                    let bytes = key.key_data().ecdsa().unwrap().private_key_bytes();
                    prop_assert_eq!(bytes.len(), size);
                    prop_assert_eq!(magnitude(bytes), number);
                }
            }

            #[test]
            fn any_text_is_refused(text in vec(
                prop_oneof![
                    select(&[
                        "-----BEGIN ", "-----END ", "PRIVATE KEY-----", "OPENSSH ", "RSA ", "EC ",
                        "ENCRYPTED ", "DSA ", "Proc-Type: 4,ENCRYPTED\n", "DEK-Info: ",
                        "AES-128-CBC,", "DES-EDE3-CBC,", "00112233445566778899AABBCCDDEEFF",
                        "b3BlbnNzaC1rZXktdjEA", "AAAABG5vbmU", "MIIB", "PuTTY-User-Key-File-3: ",
                        "ssh-ed25519", "ssh-rsa", "Encryption: ", "none", "aes256-cbc",
                        "Public-Lines: ", "Private-Lines: ", "Private-MAC: ", "99999999999", "\n",
                        "\r\n", "=",
                    ][..]).prop_map(str::to_owned),
                    "[ -~]{0,16}",
                    "[\\u{0}-\\u{ffff}]{0,3}",
                ],
                0..48,
            ).prop_map(|p| p.concat())) {
                let _ = says_rsa(&text);
                prop_assert!(decode_secret_key(&text, None).is_err());
            }

            /// No change to the file does without its passphrase.
            #[test]
            fn a_changed_protected_key_does_not_open_without_its_passphrase(
                name in select(&[
                    "ecdsa-p256-short-aes256-ctr",
                    "ecdsa-p256-short-aes256-gcm",
                    "formats/ec-aes128.openssl",
                    "formats/ec-des3.openssl",
                    "formats/ec-aes256-scrypt.pk8",
                    "formats/ec-des3-sha1.pk8",
                    "formats/ec-pbes1-des-md5.pk8",
                    "formats/ec-pkcs12-3des.pk8",
                    "formats/rsa-aes128.openssl",
                    "formats/rsa-aes256-sha256.pk8",
                    "formats/putty-ecdsa_p256.ppk",
                    "formats/putty-ed25519.ppk",
                    "formats/putty-rsa_3072-v2.ppk",
                ][..]),
                edits in edits(),
            ) {
                for text in changed(name, &edits) {
                    let _ = says_rsa(&text);
                    prop_assert!(decode_secret_key(&text, None).is_err());
                }
            }

            /// What is read by hand: it splits what it was given, and loses
            /// nothing.
            #[test]
            fn any_bytes_are_split_or_refused(
                bytes in vec(
                    prop_oneof![
                        select(&[SEQUENCE, OID, OCTET_STRING, 0, 1, 8, 0x80, 0x81, 0x82, 0x84][..]),
                        any::<u8>(),
                    ],
                    0..64,
                ),
                tail in vec(any::<u8>(), 0..8),
                n in 1..=16u8,
            ) {
                prop_assert!(check_pkcs8(&bytes).is_err());
                for tag in [SEQUENCE, OID, OCTET_STRING] {
                    if let Some((held, rest)) = element(tag, &bytes) {
                        prop_assert_eq!(bytes[0], tag);
                        let head = bytes.len() - held.len() - rest.len();
                        prop_assert!((2..=6).contains(&head), "{}", head);
                        prop_assert_eq!(&bytes[head..], [held, rest].concat());
                    }
                }
                for block in [8, 16] {
                    if let Some(data) = unpadded(&bytes, block) {
                        let padding = &bytes[data.len()..];
                        prop_assert!((1..=block).contains(&padding.len()));
                        prop_assert!(padding.iter().all(|&b| usize::from(b) == padding.len()));
                        prop_assert!(bytes.starts_with(data));
                    }
                }

                // And what is well made is read.
                let mut whole = vec![SEQUENCE, 0x84];
                whole.extend((bytes.len() as u32).to_be_bytes());
                whole.extend(&bytes);
                whole.extend(&tail);
                prop_assert_eq!(element(SEQUENCE, &whole), Some((&bytes[..], &tail[..])));
                let mut padded = bytes.clone();
                padded.extend(std::iter::repeat_n(n, usize::from(n)));
                prop_assert_eq!(unpadded(&padded, 16), Some(&bytes[..]));
            }
        }

        // Fewer of these: each one read is a multiplication on the curve.
        proptest! {
            #![proptest_config(ProptestConfig::with_cases(64))]

            #[test]
            fn a_changed_key_is_read_or_refused(
                name in select(&[
                    "ecdsa-p256-short",
                    "ecdsa-p384-short",
                    "ecdsa-p521-short",
                    "formats/ec.openssl",
                    "formats/ec.pk8",
                    "formats/ed25519.pk8",
                ][..]),
                edits in edits(),
            ) {
                for text in changed(name, &edits) {
                    read_or_refused(&text)?;
                }
            }
        }

        // And of these, whose numbers are long, without optimizing.
        proptest! {
            #![proptest_config(ProptestConfig::with_cases(24))]

            #[test]
            fn a_changed_rsa_key_is_read_or_refused(
                name in select(&["formats/rsa.openssl", "formats/rsa.pk8"][..]),
                edits in edits(),
            ) {
                for text in changed(name, &edits) {
                    read_or_refused(&text)?;
                }
            }
        }
    }
}
