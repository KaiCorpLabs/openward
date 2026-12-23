//! Argon2id v19 → local KEK. Parameters are validated before allocating memory.
use crate::{Error, codec};
use argon2::{Algorithm, Argon2, Block, Params, Version};
use chacha20poly1305::{
    KeyInit, XChaCha20Poly1305, XNonce,
    aead::{Aead, Payload},
};
use zeroize::Zeroizing;

pub const MIN_MEMORY_KIB: u32 = 64 * 1024;
const MAX_MEMORY_KIB: u32 = 256 * 1024;
const MAX_WORK_KIB: u32 = 2 * 1024 * 1024;
pub const MAX_SECRET_BYTES: usize = 4096;
pub const MAX_CONTEXT_BYTES: usize = 8192;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KdfParams {
    memory_kib: u32,
    passes: u32,
}
impl KdfParams {
    pub fn new(memory_kib: u32, passes: u32) -> Result<Self, Error> {
        if !(MIN_MEMORY_KIB..=MAX_MEMORY_KIB).contains(&memory_kib)
            || !memory_kib.is_multiple_of(4)
            || !(1..=16).contains(&passes)
            || memory_kib
                .checked_mul(passes)
                .is_none_or(|n| n > MAX_WORK_KIB)
        {
            return Err(Error::KdfParameters);
        }
        Ok(Self { memory_kib, passes })
    }
    pub fn memory_kib(self) -> u32 {
        self.memory_kib
    }
    pub fn passes(self) -> u32 {
        self.passes
    }
    pub fn derive(self, password: &[u8], salt: &[u8; 16]) -> Result<Zeroizing<[u8; 32]>, Error> {
        Self::new(self.memory_kib, self.passes)?;
        if password.is_empty() || password.len() > MAX_SECRET_BYTES {
            return Err(Error::Limit);
        }
        let p = Params::new(self.memory_kib, self.passes, 1, Some(32))
            .map_err(|_| Error::KdfParameters)?;
        let mut blocks = Zeroizing::new(Vec::<Block>::new());
        blocks
            .try_reserve_exact(p.block_count())
            .map_err(|_| Error::Memory)?;
        blocks.resize_with(p.block_count(), Block::default);
        let mut key = Zeroizing::new([0; 32]);
        Argon2::new(Algorithm::Argon2id, Version::V0x13, p)
            .hash_password_into_with_memory(password, salt, key.as_mut(), blocks.as_mut_slice())
            .map_err(|_| Error::KdfParameters)?;
        Ok(key)
    }
}
impl Default for KdfParams {
    fn default() -> Self {
        Self {
            memory_kib: MIN_MEMORY_KIB,
            passes: 3,
        }
    }
}

mod calibration;
pub use calibration::calibrate;
mod text;
pub use text::normalize;
pub(crate) use text::{NFC, candidates};

type Secret = Zeroizing<Vec<u8>>;
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PasswordBox {
    /// How the password became Argon2id's input: see `text`.
    version: u8,
    params: KdfParams,
    salt: [u8; 16],
    nonce: [u8; 24],
    ciphertext: Vec<u8>,
}
impl PasswordBox {
    fn prefix(&self) -> Vec<u8> {
        let mut out = codec::record_v(b"OWKB", self.version);
        out.extend(self.params.memory_kib.to_be_bytes());
        out.extend(self.params.passes.to_be_bytes());
        out.extend(self.salt);
        out.extend(self.nonce);
        out
    }
    fn aad(&self, context: &[u8]) -> Result<Vec<u8>, Error> {
        if context.len() > MAX_CONTEXT_BYTES {
            return Err(Error::Limit);
        }
        let domain: &[u8] = if self.version == NFC {
            b"openward local key box v2\0"
        } else {
            b"openward local key box v1\0"
        };
        Ok([
            domain,
            // With the version: a record cannot pass for one of another.
            &self.prefix(),
            context,
        ]
        .concat())
    }
    pub fn seal(
        password: &[u8],
        params: KdfParams,
        context: &[u8],
        secret: &[u8],
    ) -> Result<Self, Error> {
        Self::seal_as(NFC, &normalize(password), params, context, secret)
    }
    fn seal_as(
        version: u8,
        password: &[u8],
        params: KdfParams,
        context: &[u8],
        secret: &[u8],
    ) -> Result<Self, Error> {
        if secret.len() > MAX_SECRET_BYTES || context.len() > MAX_CONTEXT_BYTES {
            return Err(Error::Limit);
        }
        let mut b = Self {
            version,
            params,
            salt: [0; 16],
            nonce: [0; 24],
            ciphertext: Vec::new(),
        };
        getrandom::fill(&mut b.salt).map_err(|_| Error::Randomness)?;
        getrandom::fill(&mut b.nonce).map_err(|_| Error::Randomness)?;
        let key = params.derive(password, &b.salt)?;
        b.ciphertext = XChaCha20Poly1305::new((&*key).into())
            .encrypt(
                &XNonce::from(b.nonce),
                Payload {
                    msg: secret,
                    aad: &b.aad(context)?,
                },
            )
            .map_err(|_| Error::Authentication)?;
        Ok(b)
    }
    pub fn open(&self, password: &[u8], context: &[u8]) -> Result<Zeroizing<Vec<u8>>, Error> {
        Ok(self.unseal(password, context)?.1)
    }
    /// The same secret and password at another cost. It keeps its version,
    /// and with it the exact bytes that open it: the versions of OpenWard
    /// that could read it still can.
    pub(crate) fn rewrap(
        &self,
        password: &[u8],
        params: KdfParams,
        context: &[u8],
    ) -> Result<Self, Error> {
        let (password, secret) = self.unseal(password, context)?;
        Self::seal_as(self.version, &password, params, context, &secret)
    }
    /// The secret, and which spelling of the password opened it.
    fn unseal(&self, password: &[u8], context: &[u8]) -> Result<(Secret, Secret), Error> {
        let aad = self.aad(context)?;
        for password in candidates(password, self.version) {
            let key = self
                .params
                .derive(&password, &self.salt)
                .map_err(|e| match e {
                    // One too long, or none at all, never closed it either.
                    Error::Limit => Error::Credential,
                    e => e,
                })?;
            if let Ok(clear) = XChaCha20Poly1305::new((&*key).into()).decrypt(
                &XNonce::from(self.nonce),
                Payload {
                    msg: &self.ciphertext,
                    aad: &aad,
                },
            ) {
                return Ok((password, Zeroizing::new(clear)));
            }
        }
        Err(Error::Credential)
    }
    pub fn to_bytes(&self) -> Vec<u8> {
        let mut out = self.prefix();
        codec::blob(&mut out, &self.ciphertext);
        out
    }
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        let (mut r, version) = codec::Reader::versioned(bytes, b"OWKB", NFC)?;
        let params = KdfParams::new(r.u32()?, r.u32()?)?;
        let salt = r.fixed()?;
        let nonce = r.fixed()?;
        let ciphertext = r.blob(MAX_SECRET_BYTES + 16)?;
        if ciphertext.len() < 16 {
            return Err(Error::Encoding);
        }
        let ciphertext = ciphertext.to_vec();
        r.finish()?;
        Ok(Self {
            version,
            params,
            salt,
            nonce,
            ciphertext,
        })
    }
    pub fn params(&self) -> KdfParams {
        self.params
    }
}

#[cfg(test)]
mod measurements {
    #[test]
    #[ignore = "release-mode table of what each memory costs on this machine"]
    fn cost_of_each_memory() {
        for memory in [64, 128, 256] {
            for passes in [1, 2, 4, 8, 16] {
                let Ok(p) = super::KdfParams::new(memory * 1024, passes) else {
                    continue;
                };
                let mut times: Vec<_> = (0..5)
                    .map(|_| {
                        let start = std::time::Instant::now();
                        drop(p.derive(b"openward calibration probe", &[0; 16]).unwrap());
                        start.elapsed()
                    })
                    .collect();
                times.sort();
                eprintln!("{memory} MiB, {passes} passes: median {:?}", times[2]);
            }
        }
    }
    #[test]
    #[ignore = "release-mode calibration measurement, recorded separately from the index"]
    fn calibrated_password_measurement() {
        let (params, elapsed) = super::calibrate().unwrap();
        eprintln!(
            "Argon2id calibration: {} KiB, {} passes, {elapsed:?}; target 500–1000 ms",
            params.memory_kib(),
            params.passes()
        );
        assert!(params.memory_kib() >= super::MIN_MEMORY_KIB);
        assert!(
            (std::time::Duration::from_millis(500)..=std::time::Duration::from_secs(1))
                .contains(&elapsed),
            "calibration missed the 500–1000 ms target on this runner: {elapsed:?}"
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    /// Released versions open it with the bytes they always took.
    #[test]
    fn another_cost_keeps_the_version_and_the_bytes_that_open_it() {
        let cheap = KdfParams::new(MIN_MEMORY_KIB, 1).unwrap();
        let dear = KdfParams::new(MIN_MEMORY_KIB, 2).unwrap();
        let (composed, decomposed) = ("contraseña", "contrasen\u{303}a");
        let old = PasswordBox::seal_as(1, decomposed.as_bytes(), cheap, b"c", b"secret").unwrap();
        let new = old.rewrap(composed.as_bytes(), dear, b"c").unwrap();
        assert_eq!((new.version, new.params), (1, dear));
        assert_eq!(
            new.unseal(composed.as_bytes(), b"c").unwrap().0.as_slice(),
            decomposed.as_bytes()
        );
        assert_ne!((new.salt, new.nonce), (old.salt, old.nonce));
        assert_eq!(old.rewrap(b"other", dear, b"c"), Err(Error::Credential));
        let v2 = PasswordBox::seal(decomposed.as_bytes(), cheap, b"c", b"secret").unwrap();
        assert_eq!(
            v2.rewrap(composed.as_bytes(), dear, b"c").unwrap().version,
            NFC
        );
    }
}
