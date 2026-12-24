//! Local alternate unlock. Native factors and recovery kits wrap account/device
//! seeds, never the master password. Ciphertext is bound to the canonical header.
use crate::{
    Error, codec,
    hierarchy::{UnlockedKeys, VaultHeader, VaultIdentity},
};
use chacha20poly1305::{
    KeyInit, XChaCha20Poly1305, XNonce,
    aead::{Aead, Payload},
};
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Purpose {
    Native = 1,
    Recovery = 2,
}

/// Native records up to 0.4.0-beta.5: bound to the whole header, password box
/// included, so sealing that box again left them useless.
const WHOLE_HEADER: u8 = 1;
/// Native records from then on: bound to the identity, as the kit's are. A
/// password change removes them itself, in the same transaction.
const IDENTITY: u8 = 2;

fn context(header: &VaultHeader, purpose: Purpose, version: u8) -> [u8; 32] {
    if purpose == Purpose::Native && version == WHOLE_HEADER {
        let mut h = Sha256::new();
        h.update(b"openward alternate local unlock v1\0");
        h.update([purpose as u8]);
        h.update(header.to_bytes());
        h.finalize().into()
    } else {
        identity_context(header.identity(), purpose, version)
    }
}
fn identity_context(id: &VaultIdentity, purpose: Purpose, version: u8) -> [u8; 32] {
    let mut h = Sha256::new();
    h.update(match version {
        IDENTITY => b"openward alternate local unlock v2\0",
        _ => b"openward alternate local unlock v1\0",
    });
    h.update([purpose as u8]);
    h.update(id.vault_id());
    h.update(id.device_id());
    h.update(id.generation().to_be_bytes());
    h.update(id.account().to_bytes());
    h.update(id.certificate().to_bytes());
    h.finalize().into()
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct UnlockBox {
    version: u8,
    purpose: Purpose,
    context: [u8; 32],
    nonce: [u8; 24],
    ct: Vec<u8>,
}
impl UnlockBox {
    fn prefix(&self) -> Vec<u8> {
        let mut b = codec::record_v(b"OWLU", self.version);
        b.push(self.purpose as u8);
        b.extend(self.context);
        b.extend(self.nonce);
        b
    }
    pub fn seal(
        header: &VaultHeader,
        keys: &UnlockedKeys,
        key: &[u8; 32],
        purpose: Purpose,
    ) -> Result<Self, Error> {
        let mut clear = Zeroizing::new(Vec::with_capacity(96));
        clear.extend_from_slice(keys.account.secret().as_ref());
        clear.extend_from_slice(keys.device.secret().as_ref());
        let checked = header.identity().restore_keys(&clear)?;
        if checked.vault.secret() != keys.vault.secret() {
            return Err(Error::Context);
        }
        // A kit's record has not changed: earlier versions still open it.
        let version = match purpose {
            Purpose::Native => IDENTITY,
            Purpose::Recovery => 1,
        };
        let mut b = Self {
            version,
            purpose,
            context: context(header, purpose, version),
            nonce: [0; 24],
            ct: Vec::new(),
        };
        getrandom::fill(&mut b.nonce).map_err(|_| Error::Randomness)?;
        b.ct = XChaCha20Poly1305::new(key.into())
            .encrypt(
                &XNonce::from(b.nonce),
                Payload {
                    msg: &clear,
                    aad: &b.prefix(),
                },
            )
            .map_err(|_| Error::Authentication)?;
        Ok(b)
    }
    pub fn open(
        &self,
        header: &VaultHeader,
        key: &[u8; 32],
        expected: Purpose,
    ) -> Result<UnlockedKeys, Error> {
        if self.purpose != expected || self.context != context(header, expected, self.version) {
            return Err(Error::Context);
        }
        self.decrypt(header.identity(), key)
    }
    /// With the kit, whether or not there is a password box at hand.
    pub fn open_with_kit(
        &self,
        id: &VaultIdentity,
        kit: &RecoveryKit,
    ) -> Result<UnlockedKeys, Error> {
        if self.purpose != Purpose::Recovery
            || self.context != identity_context(id, self.purpose, self.version)
        {
            return Err(Error::Context);
        }
        self.decrypt(id, kit.secret())
    }
    fn decrypt(&self, id: &VaultIdentity, key: &[u8; 32]) -> Result<UnlockedKeys, Error> {
        let clear = Zeroizing::new(
            XChaCha20Poly1305::new(key.into())
                .decrypt(
                    &XNonce::from(self.nonce),
                    Payload {
                        msg: &self.ct,
                        aad: &self.prefix(),
                    },
                )
                .map_err(|_| Error::Credential)?,
        );
        id.restore_keys(&clear)
    }
    pub fn to_bytes(&self) -> Vec<u8> {
        let mut b = self.prefix();
        b.extend(&self.ct);
        b
    }
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() != 174 {
            return Err(Error::Encoding);
        }
        let (mut r, version) = codec::Reader::versioned(bytes, b"OWLU", IDENTITY)?;
        let purpose = match (r.u8()?, version) {
            (1, _) => Purpose::Native,
            (2, 1) => Purpose::Recovery,
            _ => return Err(Error::Encoding),
        };
        let context = r.fixed()?;
        let nonce = r.fixed()?;
        let ct = r.take(112)?.to_vec();
        r.finish()?;
        Ok(Self {
            version,
            purpose,
            context,
            nonce,
            ct,
        })
    }
    pub fn purpose(&self) -> Purpose {
        self.purpose
    }
    /// Whether it still opens once the password box is sealed again.
    pub fn survives_rewrap(&self) -> bool {
        self.purpose == Purpose::Recovery || self.version != WHOLE_HEADER
    }
}

/// "OWRK1", sixteen groups of four and the checksum's eight.
const TEXT_LEN: usize = 5 + 16 * 5 + 9;
/// 256 random bits, independently rotatable from the account and password.
/// Text is deliberately disclosed only for recovery-kit presentation.
pub struct RecoveryKit(Zeroizing<[u8; 32]>);
impl RecoveryKit {
    pub fn generate() -> Result<Self, Error> {
        let mut b = Zeroizing::new([0; 32]);
        getrandom::fill(b.as_mut()).map_err(|_| Error::Randomness)?;
        Ok(Self(b))
    }
    pub fn from_secret(secret: Zeroizing<[u8; 32]>) -> Self {
        Self(secret)
    }
    pub fn secret(&self) -> &[u8; 32] {
        &self.0
    }
    fn checksum(&self) -> [u8; 4] {
        let mut h = Sha256::new();
        h.update(b"openward recovery kit checksum v1\0");
        h.update(self.0.as_ref());
        h.finalize()[..4].try_into().unwrap()
    }
    /// Tells one kit from another, on its sheet and in Settings. It says
    /// nothing about the secret, which is 256 random bits.
    pub fn fingerprint(&self) -> String {
        let mut h = Sha256::new();
        h.update(b"openward recovery kit fingerprint v1\0");
        h.update(self.0.as_ref());
        let [a, b, c, d] = h.finalize()[..4].try_into().unwrap();
        format!("{a:02X}{b:02X}-{c:02X}{d:02X}")
    }
    pub fn text(&self) -> Zeroizing<String> {
        use std::fmt::Write;
        // As long as it gets: growing would leave part of a kit behind.
        let mut text = Zeroizing::new(String::with_capacity(TEXT_LEN));
        text.push_str("OWRK1");
        for group in self.0.as_chunks::<2>().0 {
            write!(&mut *text, "-{:02X}{:02X}", group[0], group[1]).unwrap();
        }
        text.push('-');
        for byte in self.checksum() {
            write!(&mut *text, "{byte:02X}").unwrap();
        }
        text
    }
    /// Text that is not a kit, or was copied with a mistake, is a wrong
    /// credential like any other.
    pub fn parse(text: &str) -> Result<Self, Error> {
        if text.len() > 256 || !text.is_ascii() {
            return Err(Error::Credential);
        }
        let mut compact = Zeroizing::new(String::with_capacity(text.len()));
        for c in text.chars().filter(|c| !c.is_ascii_whitespace()) {
            compact.push(c.to_ascii_uppercase());
        }
        let parts: Vec<_> = compact.split('-').collect();
        if parts.len() != 18 || parts[0] != "OWRK1" || parts[17].len() != 8 {
            return Err(Error::Credential);
        }
        // `from_str_radix` also takes a sign: one kit, one text.
        if !parts[1..]
            .iter()
            .all(|p| p.bytes().all(|b| b.is_ascii_hexdigit()))
        {
            return Err(Error::Credential);
        }
        let mut key = Zeroizing::new([0; 32]);
        for (i, p) in parts[1..17].iter().enumerate() {
            if p.len() != 4 {
                return Err(Error::Credential);
            }
            key[i * 2] = u8::from_str_radix(&p[..2], 16).map_err(|_| Error::Credential)?;
            key[i * 2 + 1] = u8::from_str_radix(&p[2..], 16).map_err(|_| Error::Credential)?;
        }
        let kit = Self(key);
        let checksum = u32::from_str_radix(parts[17], 16).map_err(|_| Error::Credential)?;
        if checksum.to_be_bytes() != kit.checksum() {
            return Err(Error::Credential);
        }
        Ok(kit)
    }
}
