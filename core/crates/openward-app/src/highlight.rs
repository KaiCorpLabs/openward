//! The user's highlighting rules: regular expressions run over the rows on
//! the screen in every frame with output, on the thread that draws. So they
//! have a limit: `fancy-regex` runs what it can in linear time and counts
//! the steps of the rest, and a rule that takes too many is given up.
//!
//! The rules are written for Dart's `RegExp`, which ran them before, and
//! are read as it does ([`translate`]). What is left different: `.` and
//! `[^a]` take a whole emoji and not half of it, a group that did not match
//! is not an empty `\1`, half an emoji (`\uD83D`) is an error, and what
//! Dart takes for a plain letter may mean something (`\A`, `\h`, `\p{L}`).

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::time::{Duration, Instant};

use fancy_regex::{CompileError, Error, Regex, RegexOptionsBuilder};

/// Steps back that looking for one match may take: enough for a rule that
/// tries each pair of ends (`(\w+) \1`) in a word of a thousand columns.
const STEPS: usize = 600_000;

/// How long a rule may take over the rows of a frame. The steps do not say
/// it all: there may be many matches, each just under the limit.
const PATIENCE: Duration = Duration::from_millis(250);

/// The size of a rule once compiled: bytes for what runs in linear time,
/// instructions for the rest.
const BYTES: usize = 1 << 20;
const INSTRUCTIONS: usize = 50_000;

/// Digits in `{n}`: no row has ten thousand columns.
const COUNT_DIGITS: usize = 4;

const WORD: &str = "[0-9A-Za-z_]";
const NOT_WORD: &str = "[^0-9A-Za-z_]";
/// `\b` and `\B` with those letters: the engine's own take any alphabet's.
const EDGE: &str = "(?:(?<=[0-9A-Za-z_])(?![0-9A-Za-z_])|(?<![0-9A-Za-z_])(?=[0-9A-Za-z_]))";
const NO_EDGE: &str = "(?:(?<=[0-9A-Za-z_])(?=[0-9A-Za-z_])|(?<![0-9A-Za-z_])(?![0-9A-Za-z_]))";

/// Why a rule cannot be used.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Problem {
    /// Not a regular expression for this engine, which says why.
    Unreadable(String),
    /// It matches nothing at all, everywhere: it would color nothing.
    Empty,
    TooBig,
}

/// A match: the row and the rule by their place in what was given, and
/// where it is in UTF-16 units, as Dart counts.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Found {
    pub row: u32,
    pub rule: u32,
    pub start: u32,
    pub end: u32,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Matches {
    pub found: Vec<Found>,
    /// The rules that reached a limit, of which nothing is in `found`.
    pub costly: Vec<u32>,
}

struct Rule {
    regex: Regex,
    /// For rows with something else than ASCII, where [`EDGE`] is not the
    /// engine's edge; it cannot run in linear time, so only for those.
    exact: Option<Regex>,
}

impl Rule {
    fn read(pattern: &str, case_sensitive: bool) -> Result<Self, Problem> {
        catch_unwind(|| Self::build(pattern, case_sensitive))
            .unwrap_or_else(|_| Err(Problem::Unreadable("the engine failed".into())))
    }

    fn build(pattern: &str, case_sensitive: bool) -> Result<Self, Problem> {
        let plain = translate(pattern, false).ok_or(Problem::TooBig)?;
        let exact = translate(pattern, true).filter(|exact| *exact != plain);
        let regex = build(plain, case_sensitive).map_err(problem)?;
        if regex.is_match("").unwrap_or(false) {
            return Err(Problem::Empty);
        }
        Ok(Self {
            regex,
            // One that does not take it (an edge inside a lookbehind) stays
            // with the engine's edges.
            exact: exact.and_then(|exact| build(exact, case_sensitive).ok()),
        })
    }

    /// Adds its matches to `found`; false if it reached a limit.
    fn find(&self, rule: u32, rows: &[String], patience: Duration, found: &mut Vec<Found>) -> bool {
        let began = Instant::now();
        for (row, text) in (0..).zip(rows) {
            let text = text.as_str();
            let regex = match &self.exact {
                Some(exact) if !text.is_ascii() => exact,
                _ => &self.regex,
            };
            // The last byte looked at and its place in UTF-16.
            let mut at = (0, 0);
            let mut unit = |byte: usize| {
                if byte < at.0 {
                    at = (0, 0);
                }
                at = (byte, at.1 + text[at.0..byte].encode_utf16().count() as u32);
                at.1
            };
            for hit in regex.find_iter(text) {
                let Ok(hit) = hit else { return false };
                if hit.start() < hit.end() {
                    found.push(Found {
                        row,
                        rule,
                        start: unit(hit.start()),
                        end: unit(hit.end()),
                    });
                }
                if began.elapsed() >= patience {
                    return false;
                }
            }
            if began.elapsed() >= patience {
                return false;
            }
        }
        true
    }
}

/// Rules ready to run. One that cannot be used keeps its place and finds
/// nothing.
pub struct Rules(Vec<Option<Rule>>);

impl Rules {
    /// Each rule as its pattern and whether it tells capitals apart.
    pub fn new<'a>(rules: impl IntoIterator<Item = (&'a str, bool)>) -> Self {
        Self(
            rules
                .into_iter()
                .map(|(pattern, case_sensitive)| Rule::read(pattern, case_sensitive).ok())
                .collect(),
        )
    }

    /// What the rules match in `rows`, by rule and then by row.
    pub fn find(&self, rows: &[String]) -> Matches {
        self.find_within(rows, PATIENCE)
    }

    fn find_within(&self, rows: &[String], patience: Duration) -> Matches {
        let mut matches = Matches::default();
        for (index, rule) in (0..).zip(&self.0) {
            let Some(rule) = rule else { continue };
            let before = matches.found.len();
            // A panic in the engine is one rule less, not a screen that stops.
            let done = catch_unwind(AssertUnwindSafe(|| {
                rule.find(index, rows, patience, &mut matches.found)
            }));
            if !done.unwrap_or(false) {
                matches.found.truncate(before);
                matches.costly.push(index);
            }
        }
        matches
    }
}

/// Why the rule cannot be used; none if it can.
pub fn check(pattern: &str, case_sensitive: bool) -> Option<Problem> {
    Rule::read(pattern, case_sensitive).err()
}

fn build(pattern: String, case_sensitive: bool) -> Result<Regex, Error> {
    RegexOptionsBuilder::new()
        .case_insensitive(!case_sensitive)
        .backtrack_limit(STEPS)
        .delegate_size_limit(BYTES)
        .max_prog_size(INSTRUCTIONS)
        .build(pattern)
}

fn problem(error: Error) -> Problem {
    match error {
        // Without its place, which is that of the translation.
        Error::ParseError(_, why) => Problem::Unreadable(why.to_string()),
        Error::CompileError(why) => match &*why {
            CompileError::PatternTooComplex => Problem::TooBig,
            CompileError::InnerError(inner) if inner.size_limit().is_some() => Problem::TooBig,
            why => Problem::Unreadable(why.to_string()),
        },
        error => Problem::Unreadable(error.to_string()),
    }
}

/// `pattern`, which says what it says to Dart, as this engine has to be told
/// it: `\d` and `\w` are only ASCII's, and a class has no classes inside nor
/// operations (`[[a]`, `[a&&b]`). With `exact`, `\b` too. None if it repeats
/// something too many times.
fn translate(pattern: &str, exact: bool) -> Option<String> {
    let mut out = String::with_capacity(pattern.len() * 2);
    let mut chars = pattern.chars().peekable();
    let mut in_class = false;
    while let Some(c) = chars.next() {
        match c {
            '\\' => match chars.next() {
                Some('d') => out.push_str("[0-9]"),
                Some('D') => out.push_str("[^0-9]"),
                Some('w') => out.push_str(WORD),
                Some('W') => out.push_str(NOT_WORD),
                Some('b') if exact && !in_class => out.push_str(EDGE),
                Some('B') if exact && !in_class => out.push_str(NO_EDGE),
                // The edges of a word, for the engine.
                Some(c @ ('<' | '>')) => out.push(c),
                Some(c @ ('&' | '~')) if in_class => push_once(&mut out, c),
                Some(c) => out.extend(['\\', c]),
                None => out.push('\\'),
            },
            '[' if in_class => out.push_str("\\["),
            '[' => {
                let not = chars.next_if_eq(&'^').is_some();
                if chars.next_if_eq(&']').is_some() {
                    // Anything, and nothing.
                    out.push_str(if not { r"[\s\S]" } else { r"[^\s\S]" });
                } else {
                    out.push_str(if not { "[^" } else { "[" });
                    in_class = true;
                }
            }
            ']' => {
                out.push(']');
                in_class = false;
            }
            // Two together are an operation.
            '&' | '~' if in_class => push_once(&mut out, c),
            '{' if !in_class => {
                let counts: String = chars
                    .clone()
                    .take_while(|c| c.is_ascii_digit() || *c == ',')
                    .collect();
                if counts.split(',').any(|n| n.len() > COUNT_DIGITS) {
                    return None;
                }
                // `{,3}` is those four characters.
                out.push_str(if counts.starts_with(',') { "\\{" } else { "{" });
            }
            c => out.push(c),
        }
    }
    Some(out)
}

fn push_once(out: &mut String, c: char) {
    if !out.ends_with(c) {
        out.push(c);
    }
}

#[cfg(test)]
mod tests {
    use openward_measure::measured;

    use super::*;

    /// Time to spare: these are about what is found, on any machine.
    const PLENTY: Duration = Duration::from_secs(60);

    fn find(patterns: &[&str], rows: &[&str]) -> Matches {
        let rows: Vec<String> = rows.iter().map(|row| row.to_string()).collect();
        Rules::new(patterns.iter().map(|p| (*p, false))).find_within(&rows, PLENTY)
    }

    /// What `pattern` takes of `row`, as Dart would cut it.
    fn taken(pattern: &str, row: &str) -> Vec<String> {
        assert_eq!(check(pattern, false), None, "{pattern}");
        let units: Vec<u16> = row.encode_utf16().collect();
        let matches = find(&[pattern], &[row]);
        assert!(matches.costly.is_empty(), "{pattern}");
        matches
            .found
            .iter()
            .map(|m| String::from_utf16(&units[m.start as usize..m.end as usize]).unwrap())
            .collect()
    }

    #[test]
    fn tm_102_nested_repeats_take_no_time() {
        let rows: Vec<String> = (0..60).map(|_| format!("{}!", "a".repeat(999))).collect();
        let rules = Rules::new([(r"(a+)+$", false), (r"(\w+\s*)+:", false)]);
        let began = Instant::now();
        let matches = rules.find_within(&rows, PLENTY);
        let took = began.elapsed();
        measured("TM-102", "ms for 60 rows of 1000 columns", took.as_millis());
        assert_eq!(matches, Matches::default());
        // Letter by letter it would be 2^999 steps for each.
        assert!(took < Duration::from_secs(20), "{took:?}");
    }

    #[test]
    fn a_rule_that_goes_back_too_many_times_is_given_up() {
        let row = "ab".repeat(40);
        let costly = r"(a|b|ab)*(?!d)c";
        assert_eq!(check(costly, false), None);
        // The others go on, and it leaves nothing, not even of other rows.
        let matches = find(&["a", costly, "ok"], &["abc ok", &row]);
        assert_eq!(matches.costly, [1]);
        assert!(matches.found.iter().all(|m| m.rule != 1));
        assert_eq!(matches.found.iter().filter(|m| m.rule == 0).count(), 41);
        assert_eq!(matches.found.iter().filter(|m| m.rule == 2).count(), 1);
    }

    #[test]
    fn a_rule_that_takes_too_long_is_given_up() {
        let rules = Rules::new([("a", false)]);
        let rows = ["banana".to_string()];
        let matches = rules.find_within(&rows, Duration::ZERO);
        assert!(matches.found.is_empty());
        assert_eq!(matches.costly, [0]);
    }

    #[test]
    fn a_doubled_word_as_wide_as_a_screen_is_within_the_limit() {
        let word = "x".repeat(1000);
        let row = format!("{word} {word}");
        assert_eq!(taken(r"(\w+) \1", &row), [row.as_str()]);
        assert!(taken(r"(\w+) \1", &word).is_empty());
    }

    #[test]
    fn matches_say_their_row_their_rule_and_their_utf16_units() {
        let matches = find(&["ok", "(", r"\d+"], &["é 😀 ok 12", "", "7"]);
        let found = |row, rule, start, end| Found {
            row,
            rule,
            start,
            end,
        };
        assert_eq!(
            matches.found,
            [found(0, 0, 5, 7), found(0, 2, 8, 10), found(2, 2, 0, 1)]
        );
        assert!(matches.costly.is_empty());
    }

    #[test]
    fn rules_are_read_as_dart_reads_them() {
        let cases: &[(&str, &str, &[&str])] = &[
            (r"\d+", "٣ 12", &["12"]),
            (r"\w+", "camión", &["cami", "n"]),
            (r"\W", "aó", &["ó"]),
            // An edge beside a letter that is not ASCII's.
            (r"\bn\b", "camión n", &["n", "n"]),
            (r"\Bmi", "camión mi", &["mi"]),
            (r"\bretry\b", "Retry retrying", &["Retry"]),
            // Inside a class.
            (r"[\w-.]+", "a-b.c!", &["a-b.c"]),
            (r"[\D]+", "12ab", &["ab"]),
            (r"[[:]+", "a[:b", &["[:"]),
            (r"[a&&b]+", "a&b", &["a&b"]),
            (r"[\&\&a]+", "a&b", &["a&"]),
            (r"[^]", "é", &["é"]),
            // Escapes and braces that are the character itself.
            (r"\<none\>", "<none>", &["<none>"]),
            (r"\/dev\/\w+", "/dev/sda", &["/dev/sda"]),
            (r"x{,3}", "x{,3}", &["x{,3}"]),
            (r"\{\w+\}", "{id}", &["{id}"]),
            (r"\u00e9+", "éé", &["éé"]),
            // Capitals of any alphabet, and what only a backtracker does.
            ("ñu", "ÑU", &["ÑU"]),
            (r"(\w+) \1", "que que", &["que que"]),
            (r"(?<=port )\d+", "port 22", &["22"]),
            (r"ERROR.*", "at 3: error, no", &["error, no"]),
            (r"failed$", "failed: 2 failed", &["failed"]),
        ];
        for (pattern, row, what) in cases {
            assert_eq!(taken(pattern, row), *what, "{pattern} on {row}");
        }
    }

    #[test]
    fn capitals_count_only_if_asked() {
        let rows = ["ok OK".to_string()];
        let find = |case| Rules::new([("OK", case)]).find_within(&rows, PLENTY).found;
        assert_eq!(find(false).len(), 2);
        assert_eq!(find(true).len(), 1);
    }

    #[test]
    fn what_cannot_be_used_says_why() {
        for bad in ["(", "[", r"a\", r"\uD83D"] {
            assert!(
                matches!(check(bad, false), Some(Problem::Unreadable(why)) if !why.is_empty()),
                "{bad}"
            );
        }
        assert_eq!(check("x*", false), Some(Problem::Empty));
        assert_eq!(check("", false), Some(Problem::Empty));
        assert_eq!(check(r"(\w{1000}){1000}", false), Some(Problem::TooBig));
        assert_eq!(check("a{10000}", false), Some(Problem::TooBig));
        assert_eq!(check("a{999,}", false), None);
    }
}
