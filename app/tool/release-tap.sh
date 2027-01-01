#!/usr/bin/env bash
# Publishes the macOS package in the Hesperia Labs Homebrew tap, where
# `brew install/upgrade --cask hesperialabs/tap/vaelik` takes it from:
#
#   app/tool/package-macos.sh
#   app/tool/release-tap.sh
#
# The .dmg goes up as a release of the tap (vaelik-v<version>) and the cask
# points there: a release of this repository starts as a draft (see ci.yml),
# which Homebrew cannot download. A package already
# published is never replaced: a different build needs a new version.
# Needs the tap (brew tap hesperialabs/tap) and gh with push access to it.
set -euo pipefail

app_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$app_dir"

# 0.2.0-beta.1+2 in pubspec.yaml → 0.2.0-beta.1
version="$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)"
dmg="build/Vaelik-$version-macos.dmg"
[[ -f "$dmg" ]] || { echo "no $dmg: run tool/package-macos.sh first" >&2; exit 1; }
# The commit it was built from, which package-macos.sh checked was the tag.
[[ -f "$dmg.commit" ]] || { echo "no $dmg.commit: run tool/package-macos.sh again" >&2; exit 1; }
commit="$(cat "$dmg.commit")"
sha="$(shasum -a 256 "$dmg" | cut -d' ' -f1)"

repo=hesperialabs/homebrew-tap
tap="$(brew --repo hesperialabs/tap)"
cask="$tap/Casks/vaelik.rb"
tag="vaelik-v$version"
[[ -z "$(git -C "$tap" status --porcelain)" ]] ||
  { echo "the tap at $tap has uncommitted changes" >&2; exit 1; }
git -C "$tap" pull --quiet --ff-only
# Before anything is published: what follows only updates a cask that is there.
[[ -f "$cask" ]] || { echo "no $cask: write it in the tap first" >&2; exit 1; }

if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
  published="$(gh release view "$tag" --repo "$repo" --json assets \
    -q ".assets[] | select(.name == \"$(basename "$dmg")\") | .digest")"
  if [[ -z "$published" ]]; then
    gh release upload "$tag" "$dmg" --repo "$repo"
  elif [[ "$published" != "sha256:$sha" ]]; then
    echo "$tag already has a different $(basename "$dmg"); bump the version" >&2
    exit 1
  fi
else
  pre=()
  [[ "$version" == *-* ]] && pre=(--prerelease)
  gh release create "$tag" "$dmg" --repo "$repo" --target main ${pre[@]+"${pre[@]}"} \
    --latest=false --title "Vaelik $version" --notes "$(cat <<EOF
Paquete de macOS de Vaelik $version para el cask \`vaelik\` de este tap.

\`\`\`sh
brew install --cask hesperialabs/tap/vaelik    # o brew upgrade --cask …
\`\`\`

sha256 \`$sha\`, compilado desde el commit \`$commit\` (tag \`v$version\`).
EOF
)"
fi

sed -E -i '' \
  -e "s/^  version \".*\"/  version \"$version\"/" \
  -e "s/^  sha256 \".*\"/  sha256 \"$sha\"/" "$cask"
brew style --cask hesperialabs/tap/vaelik
# Downloads what the cask points to and checks that it is this package. Not
# with brew fetch: it refuses a cask that this Mac has not been told to trust.
url="$(sed -n 's/^  url "\(.*\)"$/\1/p' "$cask" | sed "s/#{version}/$version/g")"
[[ "$(curl -fsSL "$url" | shasum -a 256 | cut -d' ' -f1)" == "$sha" ]] ||
  { echo "$url is not $dmg" >&2; exit 1; }

if ! git -C "$tap" diff --quiet -- "$cask"; then
  git -C "$tap" commit --quiet -m "vaelik $version" -- "$cask"
fi
git -C "$tap" push --quiet origin main
echo "vaelik $version in hesperialabs/tap ($sha)"
