#!/usr/bin/env bash
# The monthly round of dependencies, for a pull request of its own
# (CONTRIBUTING.md):
#
#   tool/deps.sh
#
# Moves core/Cargo.lock and app/pubspec.lock as far as the manifests let
# them: the "=" pins and the crates of vendor/ stay. Then the advisories,
# the licenses the app lists and the date in core/deny.toml, and it prints
# the jumps that are left. Dependabot only looks at the direct dependencies:
# this is what moves the rest.
#
# Cargokit's lock (app/rust_builder/cargokit) is reviewed by hand, and the
# spikes' do not ship: neither is touched. It starts from a clean tree and
# leaves the changes there, with nothing committed or pushed.
#
# Needs what tool/licenses.sh does, FVM and cargo-deny (`make setup`).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
(($# == 0)) || { echo "usage: tool/deps.sh" >&2; exit 2; }

for tool in cargo cargo-deny cargo-about fvm jq python3; do
  command -v "$tool" >/dev/null || { echo "$tool is missing: make setup" >&2; exit 1; }
done
changes="$(git status --porcelain)"
if [[ -n "$changes" ]]; then
  echo "error: there are changes without a commit; start from a clean branch" >&2
  exit 1
fi

step() { printf '\n== %s\n' "$1"; }
unfinished() {
  local status=$?
  if ((status)); then
    printf '\nerror: stopped halfway, and what had moved is in the tree.\n' >&2
    echo "Fix it, commit and run this again: the date is the last thing it writes." >&2
  fi
}
trap unfinished EXIT

step "The locks"
(cd core && cargo update)
(cd app && fvm flutter pub upgrade)

# Before the licenses: for one that is not accepted, this names the crate.
step "Advisories"
(cd core && cargo deny check)
python3 .github/scripts/check_advisories.py

step "Licenses"
# tool/licenses.sh reads the crates' sources without the network.
(cd core && cargo fetch --locked)
tool/licenses.sh

step "Jumps left: Rust"
jumps="$(cd core && cargo update --dry-run --verbose --color never 2>&1)" || {
  echo "$jumps" >&2
  exit 1
}
sed -n 's/^ *Unchanged //p' <<<"$jumps"

step "Jumps left: Flutter"
(cd app && fvm flutter pub outdated)

step "Jumps left: vendor/"
# A field of [package] in $manifest.
field() { sed -n '/^\[package\]/,/^\[/s/^'"$1"' = "\(.*\)"/\1/p' "$manifest"; }
for manifest in vendor/*/Cargo.toml; do
  name="$(field name)"
  # From the root, outside the workspace: inside it, cargo answers with the
  # version the workspace uses.
  newest="$(cargo info --quiet --color never --registry crates-io "$name" | sed -n 's/^version: //p')"
  [[ -n "$newest" ]] || { echo "error: no version of $name on crates.io" >&2; exit 1; }
  echo "$name $(field version) (newest, pre-releases included: $newest)"
done

step "The date"
# In UTC, as the check reads it.
today="$(date -u +%Y-%m-%d)"
sed -i.bak "s/lock refreshed [0-9-]*/lock refreshed $today/" core/deny.toml
rm -f core/deny.toml.bak
python3 .github/scripts/check_advisories.py --lock-age

step "Done: nothing is committed"
git status --short
