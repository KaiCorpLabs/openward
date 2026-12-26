//! What a destination does with permissions. Some keep none (a FAT disk),
//! refuse to change them or say they did and did not. A copy there ends
//! well, and says it.
//!
//! It is seen on each folder a job makes, not asked of a server once: a disk
//! mounted inside another may differ.

/// What a folder just made did when it was asked to be private.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Modes {
    /// It is. `mask` is what making something there lets through; `setgid`,
    /// [`SETGID`](Self::SETGID) if the folder it is in handed that down.
    Applied { mask: u32, setgid: u32 },
    /// It refused, or shows something else.
    Ignored,
}

impl Modes {
    /// Of a folder until all it holds is copied.
    pub(crate) const PRIVATE: u32 = 0o700;
    /// What is made in the folder is its group's.
    pub(crate) const SETGID: u32 = 0o2000;

    /// The mode to leave on it, for its source's; `None`: leave it alone.
    pub(crate) fn last(self, source: Option<u32>) -> Option<u32> {
        match self {
            Self::Applied { mask, setgid } => {
                Some((source.unwrap_or(Self::PRIVATE) & mask & 0o777) | setgid)
            }
            Self::Ignored => None,
        }
    }

    /// For a folder that shows it was `born` with the mode asked and takes no
    /// other: the one to make it with again, while it is empty. It would
    /// stay closed to those who can open its source.
    pub(crate) fn instead(source: Option<u32>, born: Option<u32>) -> Option<u32> {
        let wanted = source? & 0o777;
        let closed = born.is_none_or(|b| b & 0o077 == 0);
        (closed && wanted & 0o077 != 0).then_some(wanted | Self::PRIVATE)
    }
}

/// Whether what a file or folder shows is the mode `asked`. Only who may
/// read, write and execute: a system may drop or add the special bits.
pub(crate) fn applied(asked: u32, shown: Option<u32>) -> bool {
    shown.is_some_and(|m| (m ^ asked) & 0o777 == 0)
}

/// Whether a copy was left with all its source had: permissions and date.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Kept {
    All,
    NotAll,
}

impl Kept {
    pub(crate) fn and(self, other: Self) -> Self {
        if self == Self::All { other } else { self }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_folder_ends_with_its_sources_mode_and_the_group_it_was_born_with() {
        let modes = Modes::Applied {
            mask: 0o755,
            setgid: Modes::SETGID,
        };
        assert_eq!(modes.last(Some(0o775)), Some(0o2755));
        // The source's own special bits are not copied.
        let modes = Modes::Applied {
            mask: 0o777,
            setgid: 0,
        };
        assert_eq!(modes.last(Some(0o7750)), Some(0o750));
        assert_eq!(modes.last(None), Some(0o700));
        assert_eq!(Modes::Ignored.last(Some(0o755)), None);
    }

    #[test]
    fn a_folder_left_closed_is_made_again() {
        assert_eq!(Modes::instead(Some(0o755), Some(0o700)), Some(0o755));
        // It is still to be written in.
        assert_eq!(Modes::instead(Some(0o550), Some(0o2700)), Some(0o750));
        assert_eq!(Modes::instead(Some(0o755), None), Some(0o755));
        // It shows its own; or its source is as closed.
        assert_eq!(Modes::instead(Some(0o755), Some(0o777)), None);
        assert_eq!(Modes::instead(Some(0o700), Some(0o700)), None);
        assert_eq!(Modes::instead(None, Some(0o700)), None);
    }

    #[test]
    fn what_a_folder_shows() {
        assert!(applied(0o2700, Some(0o700)));
        assert!(!applied(0o700, Some(0o777)));
        assert!(!applied(0o700, None));
    }
}
