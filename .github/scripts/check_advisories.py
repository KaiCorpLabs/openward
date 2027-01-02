#!/usr/bin/env python3
"""What `cargo deny check` leaves out, from the root of the repository:

- The exceptions of core/deny.toml get old. Each says when it was reviewed
  («reviewed 2026-11-28»); after 90 days this fails until someone looks at it
  again and dates it.
- The crates in vendor/. cargo-deny only looks up those that come from a
  registry, so an advisory for a vendored one goes unseen. This reads the same
  RustSec database, which `cargo deny check` leaves in ~/.cargo/advisory-dbs.

With --lock-age it only looks at the day core/deny.toml says the locks were
last refreshed as a whole («lock refreshed 2027-01-02»), and fails after 45
days: the reminder to run tool/deps.sh.
"""

import argparse
import datetime
import pathlib
import re
import sys
import tomllib

MAX_AGE = datetime.timedelta(days=90)
MAX_LOCK_AGE = datetime.timedelta(days=45)


def stale(deny, today):
    """The exceptions with no review, or one too old."""
    problems = []
    entries = deny.split("ignore = [", 1)[1].split("\n]", 1)[0]
    # Each entry: the comment above it and its line.
    for entry in re.findall(r"((?:^\s*#.*\n)*)^\s*\{ id = \"([^\"]+)\"(.*)$", entries, re.M):
        comment, name, rest = entry
        dates = re.findall(r"[Rr]eviewed\s+(?:#\s*)?(\d{4}-\d{2}-\d{2})", comment + rest)
        if not dates:
            problems.append(f"{name}: no «reviewed <date>»")
            continue
        last = max(datetime.date.fromisoformat(d) for d in dates)
        if today - last > MAX_AGE:
            problems.append(f"{name}: last reviewed {last}, over {MAX_AGE.days} days ago")
    return problems


def lock_age(deny, today):
    """What is wrong with the day the locks were last refreshed."""
    dates = re.findall(r"lock refreshed[ \t]+(\S+)", deny)
    if len(dates) != 1:
        return [f"core/deny.toml: one «lock refreshed <date>» expected, {len(dates)} found"]
    try:
        last = datetime.datetime.strptime(dates[0], "%Y-%m-%d").date()
    except ValueError:
        return [f"core/deny.toml: «lock refreshed {dates[0]}» is not a date"]
    if last > today:
        return [f"core/deny.toml: locks refreshed {last}, in the future"]
    if today - last > MAX_LOCK_AGE:
        return [f"locks refreshed {last}, over {MAX_LOCK_AGE.days} days ago: run tool/deps.sh"]
    return []


def _version(text):
    """A semver, in order: a pre-release goes before its release."""
    core, _, pre = text.strip().split("+")[0].partition("-")
    numbers = [int(n) for n in core.split(".")]
    numbers += [0] * (3 - len(numbers))
    parts = [(0, int(p), "") if p.isdigit() else (1, 0, p) for p in pre.split(".")] if pre else []
    return (numbers, 0 if pre else 1, parts)


def matches(version, requirement):
    """Whether `version` meets a requirement such as «>= 0.44.1, < 0.50»."""
    v = _version(version)
    for part in requirement.split(","):
        op, wanted = re.fullmatch(r"\s*(>=|<=|>|<|=|\^)?\s*(\S+)\s*", part).groups()
        w = _version(wanted)
        if op in (None, "^"):
            # The same leftmost number that is not zero.
            numbers = [int(n) for n in wanted.split("-")[0].split(".")]
            fixed = next((i for i, n in enumerate(numbers) if n), len(numbers) - 1) + 1
            ok = v >= w and v[0][:fixed] == w[0][:fixed]
        else:
            ok = {">=": v >= w, "<=": v <= w, ">": v > w, "<": v < w, "=": v == w}[op]
        if not ok:
            return False
    return True


def advisories(db, name, version):
    """The advisories for `name` that `version` has no fix for."""
    found = []
    for path in sorted((db / "crates" / name).glob("*.md")):
        data = tomllib.loads(path.read_text(encoding="utf-8").split("```toml", 1)[1].split("```", 1)[0])
        if data["advisory"].get("withdrawn"):
            continue
        versions = data.get("versions", {})
        safe = versions.get("patched", []) + versions.get("unaffected", [])
        if not any(matches(version, r) for r in safe):
            found.append(data["advisory"]["id"])
    return found


def vendored(root, db, ignored):
    problems = []
    for manifest in sorted((root / "vendor").glob("*/Cargo.toml")):
        package = tomllib.loads(manifest.read_text(encoding="utf-8"))["package"]
        name, version = package["name"], package["version"]
        found = advisories(db, name, version)
        print(f"vendor/{name} {version}: {', '.join(found) or 'no advisories'}")
        problems += [f"{name} {version}: {a}, not in deny.toml" for a in found if a not in ignored]
    return problems


def report(problems):
    for problem in problems:
        print(f"::error title=Advisories::{problem}")
    return 1 if problems else 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--lock-age", action="store_true", help="only when the locks were last refreshed")
    args = parser.parse_args()
    root = pathlib.Path(__file__).resolve().parents[2]
    deny = (root / "core" / "deny.toml").read_text(encoding="utf-8")
    if args.lock_age:
        return report(lock_age(deny, datetime.datetime.now(datetime.timezone.utc).date()))
    ignored = {e["id"] for e in tomllib.loads(deny)["advisories"]["ignore"]}
    problems = stale(deny, datetime.date.today())
    dbs = [d for d in (pathlib.Path.home() / ".cargo" / "advisory-dbs").glob("*") if (d / "crates").is_dir()]
    if dbs:
        problems += vendored(root, dbs[0], ignored)
    else:
        problems.append("no RustSec database: run `cargo deny check` first")
    return report(problems)


if __name__ == "__main__":
    sys.exit(main())
