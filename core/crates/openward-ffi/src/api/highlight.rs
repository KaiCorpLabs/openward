//! The user's highlighting rules, run over the rows of a frame. The app's
//! own stay in Dart (`app/lib/terminal/highlight.dart`).

use flutter_rust_bridge::frb;
use openward_app::highlight::{Problem, Rules, check};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RuleProblemKind {
    /// Not a regular expression for this engine.
    Unreadable,
    /// It matches nothing at all, everywhere.
    Empty,
    TooBig,
}

/// Why a rule cannot be used.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RuleProblem {
    pub kind: RuleProblemKind,
    /// What the engine says, in English, when it cannot read it.
    pub message: String,
}

#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RulePattern {
    pub pattern: String,
    pub case_sensitive: bool,
}

#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RuleMatches {
    /// Row, rule, start and end of each match, one after another: rows and
    /// rules by their place, the ends in UTF-16 units.
    pub found: Vec<u32>,
    /// The rules that cost too much, of which nothing is in `found`.
    pub costly: Vec<u32>,
}

/// Rules ready to run.
#[frb(opaque)]
pub struct RuleSet {
    rules: Rules,
}

impl RuleSet {
    /// One that cannot be used keeps its place and finds nothing.
    #[frb(sync)]
    pub fn new(rules: Vec<RulePattern>) -> Self {
        Self {
            rules: Rules::new(rules.iter().map(|r| (r.pattern.as_str(), r.case_sensitive))),
        }
    }

    /// All the rows of a frame at once. `pane` is any number, the same for
    /// all the frames of a pane: each has its own late ones.
    #[frb(sync)]
    pub fn find(&self, pane: u32, rows: Vec<String>) -> RuleMatches {
        let matches = self.rules.find(pane, &rows);
        RuleMatches {
            found: matches
                .found
                .iter()
                .flat_map(|m| [m.row, m.rule, m.start, m.end])
                .collect(),
            costly: matches.costly,
        }
    }
}

/// Why a rule cannot be used, as its editor says while it is typed; none if
/// it can.
#[frb(sync)]
pub fn rule_problem(pattern: String, case_sensitive: bool) -> Option<RuleProblem> {
    check(&pattern, case_sensitive).map(|problem| {
        let (kind, message) = match problem {
            Problem::Unreadable(why) => (RuleProblemKind::Unreadable, why),
            Problem::Empty => (RuleProblemKind::Empty, String::new()),
            Problem::TooBig => (RuleProblemKind::TooBig, String::new()),
        };
        RuleProblem { kind, message }
    })
}
