#!/usr/bin/env bash
# Writes protected-<version>/ with the code of a published tag, so the tests
# read the history and the recordings exactly as that version left them:
#
#   core/crates/vaelik-app/tests/fixtures/make.sh v0.4.0-beta.5 0.4.0
#
# gen-protected-<version>.rs goes into a worktree of the tag as a test of
# openward-app, which sees what the crate keeps to itself, and runs there. The
# files are kept with `.bin` at the end: git ignores `*.key`. The names inside
# them are those of today: see new-formats.sh, beside the vaults.
set -euo pipefail

tag="${1:?usage: make.sh <tag> <version>}"
version="${2:?usage: make.sh <tag> <version>}"
here="$(cd "$(dirname "$0")" && pwd)"
gen="$here/gen-protected-$version.rs"
[[ -f "$gen" ]] || { echo "no $gen" >&2; exit 1; }

work="$(mktemp -d)"
tree="$work/openward-$version"
git -C "$here" worktree add --quiet --detach "$tree" "$tag"
trap 'git -C "$here" worktree remove --force "$tree"; rm -rf "$work"' EXIT
"$here/../../../vaelik-vault/tests/fixtures/new-formats.sh" "$tree"
mkdir -p "$work/data"
cp "$gen" "$tree/core/crates/openward-app/src/fixture.rs"
printf '\n#[cfg(test)]\nmod fixture;\n' >> "$tree/core/crates/openward-app/src/lib.rs"
(cd "$tree/core" && OPENWARD_FIXTURE="$work/data" \
  cargo test --quiet -p openward-app --lib fixture::protected -- --exact)
out="$here/protected-$version"
rm -rf "$out"
mkdir -p "$out/logs"
for file in vault.db history.json logs/config.json; do
  cp "$work/data/$file" "$out/$file.bin"
done
for file in "$work"/data/logs/*-*; do
  cp "$file" "$out/logs/$(basename "$file").bin"
done
echo "$out from $tag"
