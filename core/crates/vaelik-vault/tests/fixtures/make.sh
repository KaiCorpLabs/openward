#!/usr/bin/env bash
# Writes vault-<version>.sqlite with the vault code of a published tag, so
# the tests open a vault exactly as that version left it:
#
#   core/crates/vaelik-vault/tests/fixtures/make.sh v0.3.1-beta.9 0.3.1
#   core/crates/vaelik-vault/tests/fixtures/make.sh v0.3.4-beta.4 0.3.4
#   core/crates/vaelik-vault/tests/fixtures/make.sh v0.4.0-beta.5 0.4.0
#   core/crates/vaelik-vault/tests/fixtures/make.sh v0.4.0-beta.5 0.4.0-device
#   core/crates/vaelik-vault/tests/fixtures/make.sh v0.4.0-beta.5 d5-recovery
#   core/crates/vaelik-vault/tests/fixtures/make.sh v0.4.0-beta.5 d7
#
# gen-<version>.rs, with that version's types, goes into a worktree of the
# tag as an example of openward-vault and runs there. One more with each
# version that adds fields to the vault. What 0.4 encrypts has the names of
# today inside: see new-formats.sh.
set -euo pipefail

tag="${1:?usage: make.sh <tag> <version>}"
version="${2:?usage: make.sh <tag> <version>}"
here="$(cd "$(dirname "$0")" && pwd)"
gen="$here/gen-$version.rs"
[[ -f "$gen" ]] || { echo "no $gen" >&2; exit 1; }

tree="$(mktemp -d)/openward-$version"
git -C "$here" worktree add --quiet --detach "$tree" "$tag"
trap 'git -C "$here" worktree remove --force "$tree"' EXIT
case "$tag" in v0.4.*) "$here/new-formats.sh" "$tree" ;; esac
mkdir -p "$tree/core/crates/openward-vault/examples"
cp "$gen" "$tree/core/crates/openward-vault/examples/fixture.rs"
cp "$here"/items-*.rs "$tree/core/crates/openward-vault/examples/"
out="$here/vault-$version.sqlite"
# A copy, and the one in JSON beside it.
[[ "$version" == d7 ]] && out="$here/vault-d7.vaelik"
rm -f "$out" "$out.lock" "$out-shm" "$out-wal"
(cd "$tree/core" && cargo run --quiet -p openward-vault --example fixture -- "$out")
rm -f "$out.lock" "$out-shm" "$out-wal"
echo "$out from $tag"
