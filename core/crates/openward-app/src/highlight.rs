//! The user's highlighting rules: regular expressions run over the rows on
//! the screen in every frame with output, on the thread that draws. So they
//! have a limit: `fancy-regex` runs what it can in linear time and counts
//! the steps of the rest, and a rule that takes too many is given up.
//!
//! All of them share a time in each frame. When it runs out, the rows left
//! are said to be so, for the screen to be asked for again; the ones read
//! are remembered, so each try goes further and none loses its colors.
//!
//! The rules are written for Dart's `RegExp`, which ran them before, and
//! are read as it does ([`translate`]). What is left different: `.` and
//! `[^a]` take a whole emoji and not half of it, a group that did not match
//! is not an empty `\1`, half an emoji (`\uD83D`) is an error, and what
//! Dart takes for a plain letter may mean something (`\A`, `\h`, `\p{L}`).

use std::collections::hash_map::Entry;
use std::collections::{HashMap, HashSet};
use std::hash::{BuildHasher, RandomState};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

use fancy_regex::{CompileError, Error, Regex, RegexOptionsBuilder};

/// Steps back that looking for one match may take: enough for a rule that
/// tries each pair of ends (`(\w+) \1`) in a word of a thousand columns.
const STEPS: usize = 600_000;

/// How long all the rules may take over the rows of a frame. The steps do
/// not say it all: there may be many rows, each just under the limit.
const BUDGET: Duration = Duration::from_millis(50);

/// What the exact form of a rule may take of it, as a divisor: past that,
/// the rest of the frame goes with the one that runs in linear time.
const EXACT_SHARE: u32 = 5;

/// What a frame out of time adds to the count of its pane, from which one on
/// time takes one off: with output, a short frame comes now and then between
/// the slow ones.
const LATE: u32 = 2;

/// The count at which the rule that took the most pays for it: a busy
/// machine is late now and then with any rule.
const TOO_LATE: u32 = 10;

/// Rows remembered, those of a few screens; past that, only the last one's.
const SEEN: usize = 512;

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
/// where it is in UTF-16 units, as Dart counts. One of no width, which no
/// rule gives, is a row that the frame had no time for.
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

    /// Adds to `hits` what it matches in a row, with the exact form while
    /// that does not cost more than its `share` of the frame. False if it
    /// was only for that: with time, the row may have others.
    fn find(
        &self,
        rule: u32,
        text: &str,
        run: &mut Run,
        until: Instant,
        share: Duration,
        hits: &mut Vec<Found>,
    ) -> Result<bool, Stop> {
        let mut last = true;
        if let Some(exact) = &self.exact
            && !text.is_ascii()
            && !run.linear
        {
            if run.exact <= share {
                let began = Instant::now();
                let until = until.min(began + (share - run.exact));
                match find(exact, rule, text, until, hits) {
                    Ok(()) => {
                        run.exact += began.elapsed();
                        return Ok(true);
                    }
                    // It would be so each time.
                    Err(Stop::Steps) => run.linear = true,
                    Err(Stop::Time) => run.exact = Duration::MAX,
                }
            }
            last = run.linear;
        }
        find(&self.regex, rule, text, until, hits).map(|()| last)
    }
}

/// Why a search did not end.
enum Stop {
    Steps,
    Time,
}

/// Adds to `hits` what `regex` matches in a row; nothing if it stops.
fn find(
    regex: &Regex,
    rule: u32,
    text: &str,
    until: Instant,
    hits: &mut Vec<Found>,
) -> Result<(), Stop> {
    let before = hits.len();
    // A panic in the engine is one rule less, not a screen that stops.
    let done = catch_unwind(AssertUnwindSafe(|| {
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
            let hit = hit.map_err(|_| Stop::Steps)?;
            if hit.start() < hit.end() {
                hits.push(Found {
                    row: 0,
                    rule,
                    start: unit(hit.start()),
                    end: unit(hit.end()),
                });
            }
            if Instant::now() >= until {
                return Err(Stop::Time);
            }
        }
        Ok(())
    }))
    .unwrap_or(Err(Stop::Steps));
    if done.is_err() {
        hits.truncate(before);
    }
    done
}

/// How a rule is doing.
#[derive(Default)]
struct Run {
    /// Given up.
    off: bool,
    /// Its exact form is not used any more.
    linear: bool,
    /// What its exact form took in this frame; the most there is if it did
    /// not end.
    exact: Duration,
    /// What it took in this frame.
    spent: Duration,
}

/// The late frames of a pane. Each has its count: all of them share the
/// rules, and the short frames of one say nothing of the slow ones of another.
#[derive(Default)]
struct Pane {
    /// See [`LATE`].
    late: u32,
    /// What each rule took in the late frames that still count.
    cost: Vec<Duration>,
}

struct State {
    /// One for each rule.
    runs: Vec<Run>,
    /// Those with late frames that still count.
    panes: HashMap<u32, Pane>,
    /// What was found in the last rows read. By their hash: once the app is
    /// locked, nothing of the screen may be left here.
    seen: HashMap<u64, Vec<Found>>,
}

impl State {
    /// Counts a frame of `pane`, and gives up the rule that takes the most
    /// when too many are late: only its exact form, if that was in use.
    fn close(&mut self, pane: u32, late: bool) {
        if !late {
            if let Entry::Occupied(mut entry) = self.panes.entry(pane) {
                let pane = entry.get_mut();
                let before = pane.late;
                pane.late -= 1;
                // What the late ones took fades with their count.
                for cost in &mut pane.cost {
                    *cost = *cost * pane.late / before;
                }
                if pane.late == 0 {
                    entry.remove();
                }
            }
            return;
        }
        let pane = self.panes.entry(pane).or_default();
        pane.late += LATE;
        pane.cost.resize(self.runs.len(), Duration::ZERO);
        for (cost, run) in pane.cost.iter_mut().zip(&self.runs) {
            *cost += run.spent;
        }
        if pane.late < TOO_LATE {
            return;
        }
        let running = self.runs.iter_mut().zip(&pane.cost);
        let most = running
            .filter(|(run, _)| !run.off)
            .max_by_key(|(_, cost)| **cost);
        if let Some((run, _)) = most {
            if !run.linear && run.exact > Duration::ZERO {
                run.linear = true;
            } else {
                run.off = true;
            }
        }
        // Without it, all of them start over.
        self.panes.clear();
    }
}

/// Rules ready to run. One that cannot be used keeps its place and finds
/// nothing.
pub struct Rules {
    rules: Vec<Option<Rule>>,
    hasher: RandomState,
    state: Mutex<State>,
}

impl Rules {
    /// Each rule as its pattern and whether it tells capitals apart.
    pub fn new<'a>(rules: impl IntoIterator<Item = (&'a str, bool)>) -> Self {
        let rules: Vec<_> = rules
            .into_iter()
            .map(|(pattern, case_sensitive)| Rule::read(pattern, case_sensitive).ok())
            .collect();
        let state = State {
            runs: rules.iter().map(|_| Run::default()).collect(),
            panes: HashMap::new(),
            seen: HashMap::new(),
        };
        Self {
            rules,
            hasher: RandomState::new(),
            state: Mutex::new(state),
        }
    }

    /// What the rules match in `rows`, new on the screen of `pane` (any
    /// number, the same for all its frames), by row and then by rule.
    pub fn find(&self, pane: u32, rows: &[String]) -> Matches {
        self.find_within(pane, rows, BUDGET)
    }

    fn find_within(&self, pane: u32, rows: &[String], budget: Duration) -> Matches {
        let mut state = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        let state = &mut *state;
        let hashes: Vec<u64> = rows.iter().map(|row| self.hasher.hash_one(row)).collect();
        if state.seen.len() > SEEN {
            // Not those of this frame: it may be another try, that goes on
            // from them.
            let these: HashSet<&u64> = hashes.iter().collect();
            state.seen.retain(|hash, _| these.contains(hash));
        }
        for run in &mut state.runs {
            run.exact = Duration::ZERO;
            run.spent = Duration::ZERO;
        }
        let until = Instant::now() + budget;
        let share = budget / EXACT_SHARE;
        let mut found = Vec::new();
        let mut read = false;
        let mut late = false;
        for ((row, text), hash) in (0..).zip(rows).zip(hashes) {
            let here = |hit: &Found| Found { row, ..*hit };
            let new = match state.seen.entry(hash) {
                Entry::Occupied(seen) => {
                    found.extend(seen.get().iter().map(here));
                    continue;
                }
                Entry::Vacant(new) => new,
            };
            if !late {
                read = true;
                if let Some((hits, last)) = self.read_row(text, &mut state.runs, until, share) {
                    found.extend(hits.iter().map(here));
                    if last {
                        new.insert(hits);
                    }
                    continue;
                }
                late = true;
            }
            found.push(Found {
                row,
                rule: 0,
                start: 0,
                end: 0,
            });
        }
        // One with nothing new to read says nothing of the rules.
        if read {
            state.close(pane, late);
        }
        // Nothing of one given up, not even from the rows before.
        found.retain(|m| m.start == m.end || !state.runs[m.rule as usize].off);
        let costly = (0..)
            .zip(&state.runs)
            .filter(|(_, run)| run.off)
            .map(|(rule, _)| rule)
            .collect();
        Matches { found, costly }
    }

    /// What the rules match in a row, and whether it is to be remembered
    /// ([`Rule::find`]); none if the time ran out.
    fn read_row(
        &self,
        text: &str,
        runs: &mut [Run],
        until: Instant,
        share: Duration,
    ) -> Option<(Vec<Found>, bool)> {
        let mut hits = Vec::new();
        let mut last = true;
        for ((index, rule), run) in (0..).zip(&self.rules).zip(runs) {
            let Some(rule) = rule else { continue };
            if run.off {
                continue;
            }
            let began = Instant::now();
            let done = rule.find(index, text, run, until, share, &mut hits);
            run.spent += began.elapsed();
            match done {
                Ok(done) => last &= done,
                Err(Stop::Steps) => run.off = true,
                Err(Stop::Time) => {}
            }
            if Instant::now() >= until {
                return None;
            }
        }
        Some((hits, last))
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
/// operations (`[[a]`, `[a&&b]`, `[+--]`). With `exact`, `\b` too. None if it
/// repeats something too many times.
fn translate(pattern: &str, exact: bool) -> Option<String> {
    let mut out = String::with_capacity(pattern.len() * 2);
    let mut chars = pattern.chars().peekable();
    let mut in_class = false;
    let mut dash = Dash::Itself;
    while let Some(c) = chars.next() {
        let before = dash;
        dash = match before {
            Dash::Ends => Dash::Itself,
            _ => Dash::Ranges,
        };
        match c {
            '\\' => match chars.next() {
                Some('d') => out.push_str("[0-9]"),
                Some('D') => out.push_str("[^0-9]"),
                Some('w') => out.push_str(WORD),
                Some('W') => out.push_str(NOT_WORD),
                // As a class inside, a '-' may follow it.
                Some(c @ ('s' | 'S')) if in_class => out.extend(['[', '\\', c, ']']),
                // One character with its digits.
                Some(c @ ('x' | 'u')) => {
                    out.extend(['\\', c]);
                    for _ in 0..(if c == 'x' { 2 } else { 4 }) {
                        out.extend(chars.next_if(char::is_ascii_hexdigit));
                    }
                }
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
                    dash = Dash::Itself;
                }
            }
            ']' => {
                out.push(']');
                in_class = false;
            }
            // Bare only where it makes a range: two together are an operation.
            '-' if in_class => {
                let mut next = chars.clone();
                let itself = match next.next() {
                    Some(']') => true,
                    Some('\\') => next.next().is_some_and(|c| "dDsSwW".contains(c)),
                    _ => false,
                };
                if matches!(before, Dash::Ranges) {
                    dash = Dash::Ends;
                    out.push_str(if itself { "\\-" } else { "-" });
                } else {
                    out.push_str("\\-");
                }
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

/// What a '-' is at some place of a class.
#[derive(Clone, Copy)]
enum Dash {
    /// Itself: at the beginning, or after a range.
    Itself,
    /// A range, from what is before it.
    Ranges,
    /// The end of the range that another one began.
    Ends,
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

    /// A row that the frame had no time for.
    fn left(row: u32) -> Found {
        Found {
            row,
            rule: 0,
            start: 0,
            end: 0,
        }
    }

    /// Time to spare: these are about what is found, on any machine.
    const PLENTY: Duration = Duration::from_secs(60);

    fn find(patterns: &[&str], rows: &[&str]) -> Matches {
        let rows: Vec<String> = rows.iter().map(|row| row.to_string()).collect();
        Rules::new(patterns.iter().map(|p| (*p, false))).find_within(0, &rows, PLENTY)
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
        // Each its own: one read is not read again.
        let rows: Vec<String> = (0..60)
            .map(|i| format!("{}!{i}", "a".repeat(990)))
            .collect();
        let rules = Rules::new([(r"(a+)+$", false), (r"(\w+\s*)+:", false)]);
        let began = Instant::now();
        let matches = rules.find_within(0, &rows, PLENTY);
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
    fn a_rule_late_in_too_many_frames_is_given_up() {
        let rules = Rules::new([("a", false)]);
        let rows = ["banana".to_string()];
        for _ in 1..TOO_LATE / LATE {
            // The row is said to be left, for it to be asked again.
            let matches = rules.find_within(0, &rows, Duration::ZERO);
            assert_eq!(matches.found, [left(0)]);
            assert!(matches.costly.is_empty());
        }
        let matches = rules.find_within(0, &rows, Duration::ZERO);
        assert_eq!(matches.costly, [0]);
        // And from then on it does not run.
        let matches = rules.find_within(0, &["a".to_string()], PLENTY);
        assert!(matches.found.is_empty());
        assert_eq!(matches.costly, [0]);
    }

    #[test]
    fn short_frames_between_the_late_ones_do_not_save_a_rule() {
        let rules = Rules::new([("a", false)]);
        // Each pair leaves one more in the count.
        for i in 1..TOO_LATE - 1 {
            let late = rules.find_within(0, &[format!("late {i}")], Duration::ZERO);
            let short = rules.find_within(0, &[format!("a {i}")], PLENTY);
            assert!(late.costly.is_empty() && short.costly.is_empty(), "{i}");
        }
        let late = rules.find_within(0, &["late".to_string()], Duration::ZERO);
        assert_eq!(late.costly, [0]);
    }

    #[test]
    fn each_pane_has_its_count() {
        let rules = Rules::new([("a", false)]);
        let find = |pane: u32, text: String, budget| {
            let matches = rules.find_within(pane, &[text], budget);
            matches.costly.is_empty()
        };
        // All of them late once, as when they are drawn again together.
        for pane in 0..TOO_LATE * 2 {
            assert!(find(pane, format!("late {pane}"), Duration::ZERO));
        }
        // The first one goes on, among the short frames of the others.
        for i in 2..TOO_LATE / LATE {
            assert!(find(0, format!("late again {i}"), Duration::ZERO));
            for pane in 1..TOO_LATE {
                assert!(find(pane, format!("a {i} {pane}"), PLENTY));
            }
        }
        assert!(!find(0, "late at last".into(), Duration::ZERO));
        assert!(rules.state.lock().unwrap().panes.is_empty());
    }

    #[test]
    fn what_a_late_frame_read_is_kept_for_the_next_try() {
        let rules = Rules::new([("a", false)]);
        let screen = |of: &str| -> Vec<String> { (0..60).map(|i| format!("{of} {i}")).collect() };
        for i in 0..SEEN / 60 {
            rules.find_within(0, &screen(&format!("before {i}")), PLENTY);
        }
        let now = screen("a");
        rules.find_within(0, &now[..40], PLENTY);
        assert!(rules.state.lock().unwrap().seen.len() > SEEN);
        // Those there was time for are not left again.
        let matches = rules.find_within(0, &now, Duration::ZERO);
        let left = matches.found.iter().filter(|m| m.start == m.end).count();
        assert_eq!(left, 20);
        assert_eq!(rules.state.lock().unwrap().seen.len(), 40);
    }

    #[test]
    fn frames_with_nothing_new_do_not_count() {
        let rules = Rules::new([("a", false)]);
        let seen = ["seen".to_string()];
        rules.find_within(0, &seen, PLENTY);
        for i in 1..TOO_LATE / LATE {
            rules.find_within(0, &[format!("late {i}")], Duration::ZERO);
            for _ in 0..LATE {
                assert!(rules.find_within(0, &seen, PLENTY).costly.is_empty());
            }
        }
        let late = rules.find_within(0, &["late".to_string()], Duration::ZERO);
        assert_eq!(late.costly, [0]);
    }

    #[test]
    fn a_late_frame_now_and_then_gives_nothing_up() {
        let rules = Rules::new([("a", false)]);
        for i in 0..TOO_LATE * 2 {
            let late = rules.find_within(0, &[format!("late {i}")], Duration::ZERO);
            assert_eq!(late.found, [left(0)]);
            assert!(late.costly.is_empty());
            for j in 0..LATE {
                let matches = rules.find_within(0, &[format!("a {i} {j}")], PLENTY);
                assert_eq!(matches.found.len(), 1);
                assert!(matches.costly.is_empty());
            }
        }
    }

    /// Frames as told: whether each is late, and the ms each rule takes.
    fn given_up(frames: impl IntoIterator<Item = (bool, [u64; 2])>) -> Vec<bool> {
        let mut state = State {
            runs: vec![Run::default(), Run::default()],
            panes: HashMap::new(),
            seen: HashMap::new(),
        };
        for (late, spent) in frames {
            for (run, ms) in state.runs.iter_mut().zip(spent) {
                run.spent = Duration::from_millis(ms);
            }
            state.close(0, late);
        }
        state.runs.iter().map(|run| run.off).collect()
    }

    #[test]
    fn the_rule_blamed_is_the_one_of_the_late_frames() {
        // The first one takes more in all, but never too long.
        let frames = (1..TOO_LATE).flat_map(|_| [(true, [10, 40]), (false, [45, 0])]);
        assert_eq!(given_up(frames), [false, true]);
        // Two late ones that were made up for long ago do not count.
        let before = [(true, [900, 0]); 2];
        let on_time = [(false, [1, 1]); 2 * LATE as usize];
        let since = [(true, [10, 40]); (TOO_LATE / LATE) as usize];
        let frames = before.into_iter().chain(on_time).chain(since);
        assert_eq!(given_up(frames), [false, true]);
    }

    #[test]
    fn rows_already_read_keep_theirs_in_a_late_frame() {
        let rules = Rules::new([("ok", false)]);
        let row = |text: &str| text.to_string();
        rules.find_within(0, &[row("ok"), row("no")], PLENTY);
        let matches = rules.find_within(0, &[row("new ok"), row("no"), row("ok")], Duration::ZERO);
        let ok = Found {
            row: 2,
            rule: 0,
            start: 0,
            end: 2,
        };
        assert_eq!(matches.found, [left(0), ok]);
    }

    #[test]
    fn of_several_rules_the_one_that_takes_the_most_is_given_up() {
        let rules = Rules::new([("a", false), ("b", false), ("c", false)]);
        {
            let mut state = rules.state.lock().unwrap();
            let pane = Pane {
                late: TOO_LATE - 1,
                cost: [1, 1000, 0].map(Duration::from_secs).into(),
            };
            state.panes.insert(0, pane);
        }
        let matches = rules.find_within(0, &["abc".to_string()], Duration::ZERO);
        assert_eq!(matches.costly, [1]);
        let matches = rules.find_within(0, &["abc".to_string()], PLENTY);
        let left: Vec<u32> = matches.found.iter().map(|m| m.rule).collect();
        assert_eq!(left, [0, 2]);
    }

    #[test]
    fn an_exact_form_that_costs_too_much_leaves_the_rule_on() {
        // Tried from every column, over the limit in a row this wide.
        for columns in [200, 1000] {
            let mut rows: Vec<String> = (0..60)
                .map(|i| format!("ó{}{i}", "x".repeat(columns - 3)))
                .collect();
            rows.push("ó: error, no".into());
            let rules = Rules::new([(r".*\berror\b.*", false)]);
            let matches = rules.find_within(0, &rows, PLENTY);
            assert!(matches.costly.is_empty(), "{columns}");
            let whole = Found {
                row: 60,
                rule: 0,
                start: 0,
                end: 12,
            };
            assert_eq!(matches.found, [whole], "{columns}");
        }
    }

    #[test]
    fn a_row_without_time_for_the_exact_form_is_read_again() {
        let rule = Rule::read(r"\bn\b", false).unwrap();
        let read = |run: &mut Run| {
            let mut hits = Vec::new();
            let until = Instant::now() + PLENTY;
            let last = rule.find(0, "camión n", run, until, PLENTY, &mut hits);
            (last.ok(), hits.len())
        };
        let mut run = Run {
            exact: Duration::MAX,
            ..Run::default()
        };
        // The engine takes the ó for one more letter of the word.
        assert_eq!(read(&mut run), (Some(false), 1));
        run.exact = Duration::ZERO;
        assert_eq!(read(&mut run), (Some(true), 2));
        // Once given up, there is nothing better to come.
        run.linear = true;
        assert_eq!(read(&mut run), (Some(true), 1));
    }

    #[test]
    fn late_frames_take_the_exact_form_before_the_rule() {
        let rules = Rules::new([(r"\bn\b", false)]);
        for _ in 0..TOO_LATE / LATE {
            let matches = rules.find_within(0, &["ñ n".to_string()], Duration::ZERO);
            assert!(matches.costly.is_empty());
        }
        assert!(rules.state.lock().unwrap().runs[0].linear);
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
            // A '-' beside another, in a range or not.
            (r"[+--]+", "a+,-b", &["+,-"]),
            (r"[--/]+", "a-./b", &["-./"]),
            (r"[+----/]+", "+,-./0", &["+,-./"]),
            (r"[\w--]+", "a-b.c", &["a-b", "c"]),
            (r"[\s--]+", "a - b", &[" - "]),
            (r"[.-\w]+", "/a.b-c]", &["a.b-c"]),
            (r"[\x2b-\x2d--/]+", "*+,-./0", &["+,-./"]),
            (r"[a-c-e]+", "abc-de", &["abc-", "e"]),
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
        let find = |case| {
            Rules::new([("OK", case)])
                .find_within(0, &rows, PLENTY)
                .found
        };
        assert_eq!(find(false).len(), 2);
        assert_eq!(find(true).len(), 1);
    }

    #[test]
    fn what_cannot_be_used_says_why() {
        for bad in ["(", "[", r"a\", r"\uD83D", "[a--]"] {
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
