//! Portable `OWVA`: authenticated whole-archive encryption, independent of
//! paths. Version 1 carries the password box, and so is as strong as the
//! password; version 2 leaves it out and only the kit opens it.
use crate::{
    Error, VaultKey, codec,
    hierarchy::{VaultHeader, VaultIdentity},
    unlock::{Purpose, RecoveryKit, UnlockBox},
};
use chacha20poly1305::{
    KeyInit, XChaCha20Poly1305, XNonce,
    aead::{Aead, Payload},
};
use zeroize::Zeroizing;

pub const MAX_PAYLOAD: usize = 64 * 1024 * 1024;
pub const MAX_ARCHIVE: usize = MAX_PAYLOAD + 17 * 1024;

/// What opens an archive.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Opens {
    PasswordOrKit = 1,
    KitOnly = 2,
}
impl Opens {
    /// As the file says it, before anything in it is verified.
    pub fn of(bytes: &[u8]) -> Result<Self, Error> {
        match codec::Reader::versioned(bytes, b"OWVA", Self::KitOnly as u8)?.1 {
            1 => Ok(Self::PasswordOrKit),
            _ => Ok(Self::KitOnly),
        }
    }
}

fn key(vault: &VaultKey, opens: Opens) -> Result<Zeroizing<[u8; 32]>, Error> {
    let mut out = Zeroizing::new([0; 32]);
    hkdf::Hkdf::<sha2::Sha256>::from_prk(vault.secret())
        .map_err(|_| Error::Authentication)?
        .expand(
            match opens {
                Opens::PasswordOrKit => b"openward vault backup v1\0",
                Opens::KitOnly => b"openward vault backup v2\0",
            },
            out.as_mut(),
        )
        .map_err(|_| Error::Authentication)?;
    Ok(out)
}
pub fn seal(
    header: &VaultHeader,
    recovery: &[u8],
    vault: &VaultKey,
    clear: &[u8],
    opens: Opens,
) -> Result<Vec<u8>, Error> {
    if clear.len() > MAX_PAYLOAD || recovery.len() > 512 {
        return Err(Error::Limit);
    }
    // Require a valid portable kit wrapper, never an OS-bound native record.
    if UnlockBox::from_bytes(recovery)?.purpose() != Purpose::Recovery {
        return Err(Error::Context);
    }
    let mut out = codec::record_v(b"OWVA", opens as u8);
    match opens {
        Opens::PasswordOrKit => codec::blob(&mut out, &header.to_bytes()),
        Opens::KitOnly => codec::blob(&mut out, &header.identity().to_bytes()),
    }
    codec::blob(&mut out, recovery);
    let mut nonce = [0; 24];
    getrandom::fill(&mut nonce).map_err(|_| Error::Randomness)?;
    out.extend(nonce);
    let k = key(vault, opens)?;
    let ct = XChaCha20Poly1305::new((&*k).into())
        .encrypt(
            &XNonce::from(nonce),
            Payload {
                msg: clear,
                aad: &out,
            },
        )
        .map_err(|_| Error::Authentication)?;
    out.extend(ct);
    Ok(out)
}
pub fn open(bytes: &[u8], credential: &[u8], use_kit: bool) -> Result<Zeroizing<Vec<u8>>, Error> {
    if bytes.len() > MAX_ARCHIVE {
        return Err(Error::Limit);
    }
    let opens = Opens::of(bytes)?;
    let (mut r, _) = codec::Reader::versioned(bytes, b"OWVA", opens as u8)?;
    let h = r.blob(16 * 1024)?;
    let recovery = r.blob(512)?;
    let nonce: [u8; 24] = r.fixed()?;
    let prefix = 5 + 2 + h.len() + 2 + recovery.len() + 24;
    if bytes.len() < prefix + 16 {
        return Err(Error::Encoding);
    }
    let recovery = UnlockBox::from_bytes(recovery)?;
    let (identity, header) = match opens {
        Opens::PasswordOrKit => {
            let header = VaultHeader::from_bytes(h)?;
            (header.identity().clone(), Some(header))
        }
        Opens::KitOnly => (VaultIdentity::from_bytes(h)?, None),
    };
    let keys = if use_kit {
        let kit =
            RecoveryKit::parse(std::str::from_utf8(credential).map_err(|_| Error::Credential)?)?;
        recovery.open_with_kit(&identity, &kit)?
    } else {
        // No password closed it, so none opens it.
        header.ok_or(Error::Credential)?.unlock(credential)?
    };
    let k = key(&keys.vault, opens)?;
    XChaCha20Poly1305::new((&*k).into())
        .decrypt(
            &XNonce::from(nonce),
            Payload {
                msg: &bytes[prefix..],
                aad: &bytes[..prefix],
            },
        )
        .map(Zeroizing::new)
        .map_err(|_| Error::Authentication)
}
