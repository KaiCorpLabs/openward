#!/usr/bin/env bash
# Leaves a draft release for a version tag, with the packages of the three
# systems and their SHA256SUMS:
#
#   .github/scripts/draft-release.sh v0.4.0-beta.5 dist
#   .github/scripts/draft-release.sh v0.4.0-beta.5 dist --dry-run
#
# `dist` holds the packages, in any folders under it. It stays a draft:
# publishing it is a person's decision. Run again, it replaces the files of
# a draft that is still there, and never touches a published release.
# --dry-run checks and prints everything and calls nothing of GitHub's.
set -euo pipefail

tag="${1:?usage: draft-release.sh <tag> <folder> [--dry-run]}"
dist="${2:?usage: draft-release.sh <tag> <folder> [--dry-run]}"
dry=false
[[ "${3:-}" == --dry-run ]] && dry=true
root="$(cd "$(dirname "$0")/../.." && pwd)"
repo="${GITHUB_REPOSITORY:-hesperialabs/vaelik}"
fail() { echo "::error title=Draft release::$1" >&2; exit 1; }

[[ "$tag" == v[0-9]* ]] || fail "$tag is not a version tag"
version="${tag#v}"
built="$(sed -n 's/^version: *\([^+]*\).*/\1/p' "$root/app/pubspec.yaml")"
[[ "$version" == "$built" ]] || fail "the tag says $version and app/pubspec.yaml, $built"

# v0.2.0-beta.1 → docs/notas/v0.2.md
notes="$root/docs/notas/v$(echo "$version" | cut -d. -f1-2).md"
[[ -f "$notes" ]] || fail "no release notes at ${notes#"$root"/}"

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
# Exactly these: a missing one stops the draft, and one named after a
# commit (+abc1234) was not built from the tag. Linux's come from the
# container (linux-packages.yml), whose older glibc runs on more systems.
packages=(
  "Vaelik-$version-macos.dmg"
  "Vaelik-$version-windows-x64.zip"
  "Vaelik-$version-linux-x86_64.tar.gz"
  "Vaelik-$version-linux-aarch64.tar.gz"
)
for name in "${packages[@]}"; do
  found="$(find "$dist" -type f -name "$name")"
  [[ "$(printf '%s' "$found" | grep -c .)" == 1 ]] || fail "$name: expected one, found: ${found:-none}"
  cp "$found" "$out/"
done
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
(cd "$out" && sha256 "${packages[@]}" > SHA256SUMS)
cat "$out/SHA256SUMS"

# The notes link to docs/ with relative paths, which break on the release
# page: point them at the tagged files.
sed "s#](\.\./#](https://github.com/$repo/blob/$tag/docs/#g" "$notes" > "$out/notes.md"
files=("${packages[@]/#/$out/}" "$out/SHA256SUMS")
args=(--draft --verify-tag --title "Vaelik $version" --notes-file "$out/notes.md")
[[ "$version" == *-* ]] && args+=(--prerelease)

if $dry; then
  echo "dry run: gh release create $tag ${args[*]} ${files[*]##*/}"
  exit 0
fi
# Only what GitHub says is not there is missing: taking an answer that failed
# for that would leave a second draft of the same tag.
if ! state="$(gh release view "$tag" --repo "$repo" --json isDraft --jq .isDraft 2>"$out/error")"; then
  grep -qx 'release not found' "$out/error" || fail "cannot tell if $tag has a release: $(cat "$out/error")"
  state=none
fi
case "$state" in
  none) gh release create "$tag" --repo "$repo" "${args[@]}" "${files[@]}" ;;
  true) gh release upload "$tag" --repo "$repo" --clobber "${files[@]}" ;;
  false) fail "$tag is already published" ;;
  *) fail "GitHub answered '${state}' about $tag" ;;
esac
