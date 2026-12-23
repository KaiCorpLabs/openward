//! What a typed password is before Argon2id. The same accent has two
//! spellings, and which one a keyboard sends is up to the system.
use super::MAX_SECRET_BYTES;
use unicode_normalization::UnicodeNormalization;
use zeroize::Zeroizing;

/// Records that took the bytes as they were typed (up to 0.4.0-beta.5).
pub(crate) const TYPED: u8 = 1;
/// Records that take the password in NFC.
pub(crate) const NFC: u8 = 2;

/// The password in NFC. Bytes that are not text (the random key of a
/// device-only vault) and ones over the limit stay as they are.
pub fn normalize(password: &[u8]) -> Zeroizing<Vec<u8>> {
    form(password, |s, out| s.nfc().for_each(|c| out.push(c)))
}
fn form(password: &[u8], write: impl Fn(&str, &mut String)) -> Zeroizing<Vec<u8>> {
    match std::str::from_utf8(password) {
        Ok(s) if !s.is_ascii() && password.len() <= MAX_SECRET_BYTES => {
            // Neither form is over three times as long: no copy is left
            // behind by growing.
            let mut out = String::with_capacity(password.len() * 3);
            write(s, &mut out);
            Zeroizing::new(out.into_bytes())
        }
        _ => Zeroizing::new(password.to_vec()),
    }
}
/// What may have closed a record of this version, in the order to try it.
/// Only one with accents takes more than one derivation, and only when the
/// first does not open it.
pub(crate) fn candidates(password: &[u8], version: u8) -> Vec<Zeroizing<Vec<u8>>> {
    if version != TYPED {
        return vec![normalize(password)];
    }
    let mut out = vec![Zeroizing::new(password.to_vec())];
    for other in [
        normalize(password),
        form(password, |s, out| s.nfd().for_each(|c| out.push(c))),
    ] {
        if !out.contains(&other) {
            out.push(other);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_text_with_two_spellings_costs_a_second_try() {
        let tries = |p: &[u8], v| candidates(p, v).len();
        assert_eq!(tries(b"plain ascii password", TYPED), 1);
        assert_eq!(tries("sin forma: €".as_bytes(), TYPED), 1);
        assert_eq!(tries("ñ".as_bytes(), TYPED), 2);
        assert_eq!(tries("n\u{303}".as_bytes(), TYPED), 2);
        // Neither form: a mark in each spelling.
        assert_eq!(tries("ñn\u{303}".as_bytes(), TYPED), 3);
        assert_eq!(tries("ñn\u{303}".as_bytes(), NFC), 1);
        assert_eq!(tries(&[0xff; 32], TYPED), 1);
    }
    #[test]
    fn what_is_not_text_or_is_too_long_is_left_alone() {
        assert_eq!(*normalize(&[0xff; 32]), [0xff; 32]);
        let long = "n\u{303}".repeat(MAX_SECRET_BYTES);
        assert_eq!(*normalize(long.as_bytes()), long.as_bytes());
        assert!(normalize(b"").is_empty());
    }
    #[test]
    fn normalizing_never_outgrows_its_buffer() {
        // The worst cases of UAX #15 for each form, in UTF-8.
        for s in ["\u{1D160}", "\u{0390}", "\u{1F82}", "\u{FB2C}", "\u{0958}"] {
            let s = s.repeat(100);
            for out in candidates(s.as_bytes(), TYPED) {
                assert!(out.len() <= s.len() * 3, "{s:?}");
            }
        }
    }
}
