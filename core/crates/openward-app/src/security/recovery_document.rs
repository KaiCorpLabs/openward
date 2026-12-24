//! Self-contained A4 PDF: one page of text and a vector QR, in the language
//! of the interface. No network, embedded fonts nor temporary image.
use openward_crypto::unlock::RecoveryKit;
use openward_vault::{Error, Result};
use qrcodegen::{QrCode, QrCodeEcc};
use std::fmt::Write;
use zeroize::Zeroizing;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SheetLanguage {
    Spanish,
    English,
}
/// What the sheet says around the kit. Latin-1 only: see [`text`].
struct Words {
    title: &'static str,
    keep: &'static str,
    activate: &'static str,
    made: &'static str,
    which: &'static str,
    after: [&'static str; 5],
}
const SPANISH: Words = Words {
    title: "OpenWard: kit de recuperación",
    keep: "Guarda esta hoja en privado, separada del equipo y de sus copias.",
    activate: "El kit no vale hasta que confirmes en OpenWard sus grupos 3 y 12.",
    made: "Creado el",
    which: "Huella del kit",
    after: [
        "Este kit abre el vault de este equipo sin su contraseña. No lo compartas.",
        "No contiene tus datos: guarda también una copia cifrada del vault.",
        "Si creas otro kit, este deja de abrir el vault, pero sigue abriendo sus copias antiguas.",
        "En Ajustes, Seguridad, OpenWard dice la huella del kit que vale ahora.",
        "Para usarlo, elige «Kit de recuperación» en la pantalla de bloqueo y escribe el código entero.",
    ],
};
const ENGLISH: Words = Words {
    title: "OpenWard: recovery kit",
    keep: "Keep this sheet private, away from the computer and its backups.",
    activate: "The kit is not valid until you confirm its groups 3 and 12 in OpenWard.",
    made: "Made on",
    which: "Kit fingerprint",
    after: [
        "This kit opens the vault of this computer without its password. Do not share it.",
        "It does not contain your data: keep an encrypted copy of the vault too.",
        "If you make another kit, this one no longer opens the vault, but it still opens old copies.",
        "In Settings, Security, OpenWard tells the fingerprint of the kit that is valid now.",
        "To use it, choose “Recovery kit” on the lock screen and type the whole code.",
    ],
};

fn code(kit: &RecoveryKit) -> Result<QrCode> {
    QrCode::encode_text(&kit.text(), QrCodeEcc::Quartile)
        .map_err(|_| Error::Invalid("recovery QR too large"))
}
/// Square row-major modules, with a four-module quiet border. The length is
/// always a perfect square; no identifiers or device details are included.
pub(super) fn qr(kit: &RecoveryKit) -> Result<Vec<u8>> {
    let qr = code(kit)?;
    let n = qr.size() + 8;
    Ok((0..n * n)
        .map(|i| u8::from(qr.get_module(i % n - 4, i / n - 4)))
        .collect())
}
/// A PDF string in WinAnsi, which is Latin-1 and little more: the fonts every
/// reader has need nothing else for these languages.
fn text(out: &mut String, text: &str) {
    out.push('(');
    for c in text.chars() {
        match c {
            '(' | ')' | '\\' => {
                out.push('\\');
                out.push(c);
            }
            ' '..='~' => out.push(c),
            '“' => out.push_str("\\223"),
            '”' => out.push_str("\\224"),
            '\u{a0}'..='\u{ff}' => write!(out, "\\{:03o}", c as u32).unwrap(),
            _ => unreachable!("not in WinAnsi: {c:?}"),
        }
    }
    out.push(')');
}
/// Of the form YYYY-MM-DD: nothing else from outside goes on the sheet.
fn is_date(date: &str) -> bool {
    date.len() == 10
        && date.bytes().enumerate().all(|(i, b)| match i {
            4 | 7 => b == b'-',
            _ => b.is_ascii_digit(),
        })
}
pub(super) fn pdf(
    kit: &RecoveryKit,
    language: SheetLanguage,
    date: &str,
) -> Result<Zeroizing<Vec<u8>>> {
    if !is_date(date) {
        return Err(Error::Invalid("not a date"));
    }
    let words = match language {
        SheetLanguage::Spanish => &SPANISH,
        SheetLanguage::English => &ENGLISH,
    };
    let qr = code(kit)?;
    let kit_text = kit.text();
    let groups: Vec<_> = kit_text.split('-').collect();
    let mut stream = Zeroizing::new(String::new());
    fn line(s: &mut String, font: &str, size: u32, y: u32, words: &str) {
        write!(s, "BT /{font} {size} Tf 48 {y} Td ").unwrap();
        text(s, words);
        s.push_str(" Tj ET\n");
    }
    line(&mut stream, "F1", 18, 780, words.title);
    line(&mut stream, "F1", 11, 750, words.keep);
    line(&mut stream, "F1", 11, 732, words.activate);
    line(
        &mut stream,
        "F1",
        11,
        704,
        &format!(
            "{} {date}. {}: {}",
            words.made,
            words.which,
            kit.fingerprint()
        ),
    );
    line(&mut stream, "F2", 16, 668, "OWRK1-");
    for (i, row) in groups[1..17].chunks(4).enumerate() {
        let mut row_text = Zeroizing::new(String::new());
        for group in row {
            write!(&mut *row_text, "{group}-").unwrap();
        }
        line(&mut stream, "F2", 18, 636 - i as u32 * 28, &row_text);
    }
    line(&mut stream, "F2", 12, 520, groups[17]);
    // QR contains the exact complete OWRK1 string, not a URL. White quiet zone.
    let n = qr.size();
    let scale = 4;
    let x = (595 - n * scale) / 2;
    for row in 0..n {
        for col in 0..n {
            if qr.get_module(col, row) {
                writeln!(
                    &mut *stream,
                    "{} {} {scale} {scale} re f",
                    x + col * scale,
                    292 + (n - 1 - row) * scale
                )
                .unwrap();
            }
        }
    }
    for (i, words) in words.after.iter().enumerate() {
        line(&mut stream, "F1", 11, 240 - i as u32 * 24, words);
    }
    let objects = vec![
        "<< /Type /Catalog /Pages 2 0 R >>".to_owned(),
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>".to_owned(),
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R /F2 5 0 R >> >> /Contents 6 0 R >>".to_owned(),
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>".to_owned(),
        "<< /Type /Font /Subtype /Type1 /BaseFont /Courier /Encoding /WinAnsiEncoding >>".to_owned(),
        format!("<< /Length {} >>\nstream\n{}endstream", stream.len(), *stream),
    ];
    let objects = Zeroizing::new(objects);
    let mut out = Zeroizing::new(b"%PDF-1.4\n".to_vec());
    let mut offsets = vec![0usize];
    for (i, object) in objects.iter().enumerate() {
        offsets.push(out.len());
        let encoded = Zeroizing::new(format!("{} 0 obj\n{}\nendobj\n", i + 1, object));
        out.extend(encoded.as_bytes());
    }
    let xref = out.len();
    out.extend(format!("xref\n0 {}\n0000000000 65535 f \n", offsets.len()).as_bytes());
    for offset in &offsets[1..] {
        out.extend(format!("{offset:010} 00000 n \n").as_bytes());
    }
    out.extend(
        format!(
            "trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n",
            offsets.len()
        )
        .as_bytes(),
    );
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn kit() -> RecoveryKit {
        RecoveryKit::from_secret(Zeroizing::new([42; 32]))
    }
    /// DS-161: the only paper there is of OpenWard, in its reader's language
    /// and with its accents. To look at both, set `OPENWARD_KIT_SHEETS` to a
    /// directory.
    #[test]
    fn the_sheet_is_in_one_language_and_says_which_kit_it_is() {
        let sheet = |language| pdf(&kit(), language, "2026-12-24").unwrap();
        let [spanish, english] = [SheetLanguage::Spanish, SheetLanguage::English].map(sheet);
        let has = |pdf: &[u8], text: &str| pdf.windows(text.len()).any(|w| w == text.as_bytes());
        // «recuperación» and «contraseña», in Latin-1.
        assert!(has(&spanish, "recuperaci\\363n") && has(&spanish, "contrase\\361a"));
        assert!(!has(&spanish, "recovery") && !has(&english, "recuperaci"));
        assert!(has(&english, "\\223Recovery kit\\224"));
        for pdf in [&spanish, &english] {
            assert!(pdf.is_ascii() && has(pdf, "/Encoding /WinAnsiEncoding"));
            assert!(has(pdf, "2026-12-24") && has(pdf, &kit().fingerprint()));
            for group in kit().text().split('-') {
                assert!(has(pdf, group));
            }
        }
        if let Some(dir) = std::env::var_os("OPENWARD_KIT_SHEETS") {
            for (name, pdf) in [("es.pdf", &spanish), ("en.pdf", &english)] {
                std::fs::write(std::path::Path::new(&dir).join(name), pdf.as_slice()).unwrap();
            }
        }
    }
    #[test]
    fn only_a_date_goes_on_the_sheet() {
        for date in [
            "",
            "2026-12-4",
            "24/12/2026",
            "2026-12-24) Tj",
            "2026-1a-24",
        ] {
            assert!(pdf(&kit(), SheetLanguage::English, date).is_err(), "{date}");
        }
    }
    /// Whoever compares a sheet with Settings years later finds the same.
    #[test]
    fn the_fingerprint_is_of_the_kit_and_is_not_part_of_its_code() {
        let other = RecoveryKit::from_secret(Zeroizing::new([43; 32]));
        assert_ne!(kit().fingerprint(), other.fingerprint());
        assert!(!kit().text().contains(&kit().fingerprint()));
        assert_eq!(kit().fingerprint(), "ADBF-CC91");
    }
}
