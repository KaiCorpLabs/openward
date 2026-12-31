//! Names: of a file while it is written, and of what goes below a folder.

use std::collections::HashSet;
use std::path::{Path, PathBuf};

use crate::entry::Entry;
use crate::{Error, NAME_MAX, Result, is_name, join, takes_name};

/// The suffix of a file being written.
pub const PART: &str = ".part";

/// Where a copy of `source` (with this size and date) writes `dest` until
/// it is whole: beside it, under its [`part_name`].
pub fn part_path(dest: &str, source: &str, size: u64, modified: Option<i64>) -> String {
    let (dir, file) = dest.split_at(dest.rfind('/').map_or(0, |k| k + 1));
    format!("{dir}{}", part_name(file, source, size, modified))
}

/// The name `file` is written under until it is whole: `file.ow-<id>.part`,
/// the id naming the source as it is. Where that would be too long,
/// `.ow-<id>.part`, the id naming `file` too: two of them in a folder are
/// not taken for one.
pub(super) fn part_name(file: &str, source: &str, size: u64, modified: Option<i64>) -> String {
    let copied = source
        .bytes()
        .chain(size.to_le_bytes())
        .chain(modified.unwrap_or(i64::MIN).to_le_bytes());
    let h = fnv(copied.clone());
    let name = format!("{file}.ow-{:08x}{PART}", (h ^ (h >> 32)) as u32);
    if name.len() <= NAME_MAX {
        return name;
    }
    format!(
        ".ow-{:016x}{PART}",
        fnv(file.bytes().chain([0]).chain(copied))
    )
}

/// FNV-1a: the same in every version, so a part outlives an upgrade.
fn fnv(bytes: impl Iterator<Item = u8>) -> u64 {
    bytes.fold(0xcbf2_9ce4_8422_2325, |h, b| {
        (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3)
    })
}

/// `name` in two, for a number between them: before its extension, and the
/// extension with its dot. A folder has none, and `.tar.gz` is one.
pub(super) fn split_name(name: &str, dir: bool) -> (&str, &str) {
    let dot = match name.rfind('.') {
        Some(dot) if dot > 0 && !dir => dot,
        _ => return (name, ""),
    };
    let tar = dot.checked_sub(4).filter(|&k| {
        k > 0
            && name
                .get(k..dot)
                .is_some_and(|t| t.eq_ignore_ascii_case(".tar"))
    });
    name.split_at(tar.unwrap_or(dot))
}

/// `name` with ` (n)` before its extension, cut short where it would be
/// longer than a name can be.
pub(super) fn numbered(name: &str, dir: bool, n: u32) -> String {
    let number = format!(" ({n})");
    let room = |ext: &str| NAME_MAX.saturating_sub(number.len() + ext.len());
    let (mut stem, mut ext) = split_name(name, dir);
    // One so long that nothing goes before it is no extension.
    if stem.floor_char_boundary(room(ext)) == 0 {
        (stem, ext) = (name, "");
    }
    let stem = &stem[..stem.floor_char_boundary(room(ext))];
    format!("{stem}{number}{ext}")
}

/// The folder `rel` is in, relative to the job's (`""` is the copied item
/// itself); `None` for the item itself.
pub(super) fn parent_rel(rel: &str) -> Option<&str> {
    (!rel.is_empty()).then(|| rel.rfind('/').map_or("", |k| &rel[..k]))
}

/// `base` joined with `rel` (`""` is `base` itself).
pub(super) fn rel_join(base: &str, rel: &str) -> String {
    if rel.is_empty() {
        base.to_owned()
    } else {
        join(base, rel)
    }
}

/// `base` with `rel` (`/`-separated names) below it. A name that would lead
/// elsewhere fails, so a download never writes outside its folder.
pub(super) fn local_join(base: &Path, rel: &str) -> Result<PathBuf> {
    let mut path = base.to_owned();
    for name in rel.split('/').filter(|p| !p.is_empty()) {
        // On Windows `\` separates too, and `:` names a drive or a stream.
        if !is_name(name) || (cfg!(windows) && name.contains(['\\', ':'])) {
            return Err(Error::BadName(rel.to_owned()));
        }
        path.push(name);
    }
    Ok(path)
}

/// Those of `found` below `source` whose names this machine takes; the
/// others go to `left_out`, a folder with all it holds.
pub(super) fn namable(
    source: &str,
    mut found: Vec<(String, Entry)>,
    windows: bool,
    left_out: &mut Vec<Error>,
) -> Vec<(String, Entry)> {
    let mut out = HashSet::new();
    found.retain(|(rel, _)| {
        let inside = parent_rel(rel).is_some_and(|p| out.contains(p));
        if !inside && takes_name(crate::file_name(rel), windows) {
            return true;
        }
        if !inside {
            left_out.push(Error::BadName(join(source, rel)));
        }
        out.insert(rel.clone());
        false
    });
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry() -> Entry {
        Entry::remote("x".into(), "", &Default::default())
    }

    #[test]
    fn relative_paths() {
        assert_eq!(rel_join("/srv/app", ""), "/srv/app");
        assert_eq!(rel_join("/srv/app", "a/b.txt"), "/srv/app/a/b.txt");
        assert_eq!(
            local_join(Path::new("/tmp/x"), "a/b.txt").unwrap(),
            Path::new("/tmp/x").join("a").join("b.txt")
        );
        assert_eq!(
            local_join(Path::new("/tmp/x"), "").unwrap(),
            Path::new("/tmp/x")
        );
    }

    #[test]
    fn the_folder_an_item_goes_in() {
        assert_eq!(parent_rel(""), None);
        assert_eq!(parent_rel("a"), Some(""));
        assert_eq!(parent_rel("a/b/c.txt"), Some("a/b"));
    }

    /// A server's names never lead out of the folder a download goes to.
    #[test]
    fn downloads_stay_in_their_folder() {
        for rel in ["..", "a/../../.zshrc", "site/./x", "a/\0"] {
            assert!(local_join(Path::new("/tmp/x"), rel).is_err(), "{rel:?}");
        }
        let windows = local_join(Path::new("/tmp/x"), "a\\..\\..\\x");
        assert_eq!(windows.is_err(), cfg!(windows));
        assert_eq!(
            local_join(Path::new("/tmp/x"), "c:x").is_err(),
            cfg!(windows)
        );
    }

    /// A name this machine does not take is left out and said once; a folder
    /// with one, with all it holds.
    #[test]
    fn names_not_taken_here_are_left_out_with_what_they_hold() {
        let found = || {
            [
                "a",
                "b:c",
                "logs",
                "b:c/in",
                "b:c/deep",
                "b:c/deep/x",
                "logs/10:30.log",
                "logs/ok",
            ]
            .map(|rel| (rel.to_owned(), entry()))
            .to_vec()
        };
        let rels =
            |found: Vec<(String, Entry)>| found.into_iter().map(|(r, _)| r).collect::<Vec<_>>();
        let mut left_out = Vec::new();
        let taken = namable("/srv/app", found(), true, &mut left_out);
        assert_eq!(rels(taken), ["a", "logs", "logs/ok"]);
        assert_eq!(
            left_out,
            ["/srv/app/b:c", "/srv/app/logs/10:30.log"].map(|p| Error::BadName(p.into()))
        );
        left_out.clear();
        assert_eq!(namable("/srv/app", found(), false, &mut left_out).len(), 8);
        assert!(left_out.is_empty());
    }

    /// The part names its source: another file, size or date, another part.
    /// The value is fixed so a part left by this version resumes in the next.
    #[test]
    fn parts_name_their_source() {
        let part = |source, size, modified| part_path("/srv/big.bin", source, size, modified);
        let mine = part("/home/me/big.bin", 10, Some(1_700_000_000));
        assert_eq!(mine, part("/home/me/big.bin", 10, Some(1_700_000_000)));
        assert!(mine.starts_with("/srv/big.bin.ow-") && mine.ends_with(PART));
        assert_ne!(mine, part("/home/me/big.bin", 11, Some(1_700_000_000)));
        assert_ne!(mine, part("/home/me/big.bin", 10, Some(1_700_000_001)));
        assert_ne!(mine, part("/home/you/big.bin", 10, Some(1_700_000_000)));
        assert_ne!(mine, part("/home/me/big.bin", 10, None));
        assert_eq!(part_path("", "a", 1, None), ".ow-3a363c90.part");
    }

    /// A name that leaves no room for the suffix is written under a short
    /// one, which tells apart two files copied from the same place.
    #[test]
    fn parts_of_long_names_fit() {
        let part = |file: &str| part_path(&format!("/srv/{file}"), "/home/me/x", 10, None);
        let (fits, long) = ("n".repeat(238), "n".repeat(239));
        assert_eq!(part(&fits).len(), "/srv/".len() + NAME_MAX);
        assert!(part(&fits).starts_with(&format!("/srv/{fits}.ow-")));
        let short = part(&long);
        assert_eq!(short.len(), "/srv/.ow-0123456789abcdef.part".len());
        assert!(short.starts_with("/srv/.ow-") && short.ends_with(PART));
        assert_eq!(short, part(&long));
        assert_ne!(short, part(&format!("{long}n")));
        // Bytes count, not characters.
        assert!(part(&"ñ".repeat(120)).starts_with("/srv/.ow-"));
    }

    #[test]
    fn keep_both_names() {
        for (name, dir, split) in [
            ("report.pdf", false, ("report", ".pdf")),
            ("backup.tar.gz", false, ("backup", ".tar.gz")),
            ("a.TAR.XZ", false, ("a", ".TAR.XZ")),
            ("a.b.tar", false, ("a.b", ".tar")),
            ("v1.2", true, ("v1.2", "")),
            ("v1.2", false, ("v1", ".2")),
            (".bashrc", false, (".bashrc", "")),
            (".tar.gz", false, (".tar", ".gz")),
            ("añotar.gz", false, ("añotar", ".gz")),
            ("Makefile", false, ("Makefile", "")),
        ] {
            assert_eq!(split_name(name, dir), split, "{name}");
        }
    }

    /// The number fits in a name that is as long as it can be.
    #[test]
    fn numbers_fit_in_long_names() {
        assert_eq!(numbered("a.tar.gz", false, 1), "a (1).tar.gz");
        assert_eq!(numbered("v1.2", true, 12), "v1.2 (12)");
        let ascii = format!("{}.txt", "n".repeat(251));
        let cut = format!("{} (1).txt", "n".repeat(247));
        assert_eq!((ascii.len(), numbered(&ascii, false, 1)), (255, cut));
        // Never through a character: these take three bytes.
        let wide = format!("{}.txt", "名".repeat(83));
        let cut = format!("{} (10).txt", "名".repeat(82));
        assert_eq!((wide.len(), numbered(&wide, false, 10)), (253, cut));
        // All extension: the number goes last.
        let dots = format!("名.{}", "x".repeat(250));
        let cut = format!("名.{} (1)", "x".repeat(247));
        assert_eq!((dots.len(), numbered(&dots, false, 1)), (254, cut));
    }
}
