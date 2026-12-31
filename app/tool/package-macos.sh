#!/usr/bin/env bash
# Builds Vaelik for macOS (Apple silicon and Intel) and packs it in a .dmg:
#
#   app/tool/package-macos.sh             # → app/build/Vaelik-<version>-macos.dmg
#   app/tool/package-macos.sh --snapshot  # → Vaelik-<version>+<commit>-macos.dmg
#
# app/tool/release-tap.sh then publishes it in the Homebrew tap. A package
# is only made from the tag v<version> on a clean tree, with the same
# version in pubspec.yaml and core/Cargo.toml, so every published .dmg
# matches a commit (written next to it, in <dmg>.commit). Anything else
# needs --snapshot, whose name release-tap.sh does not publish.
# macOS 13 or later (libghostty-vt targets it).
# Unsigned and not notarized (alpha): the app is signed ad hoc, so macOS
# asks before opening it the first time (see docs/plan/alfa-escritorio.md).
# Needs libghostty-vt for both architectures:
#   core/crates/vaelik-ghostty/build-libghostty.sh
#   core/crates/vaelik-ghostty/build-libghostty.sh x86_64-macos
set -euo pipefail

app_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$app_dir"
flutter=(${FLUTTER:-fvm flutter})
snapshot=false
case "${1:-}" in
  "") ;;
  --snapshot) snapshot=true ;;
  *) echo "usage: tool/package-macos.sh [--snapshot]" >&2; exit 2 ;;
esac

# 0.2.0-beta.1+2 in pubspec.yaml → 0.2.0-beta.1
version="$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)"
core="$(sed -n 's/^version = "\(.*\)"/\1/p' ../core/Cargo.toml)"
[[ "$core" == "$version" ]] ||
  { echo "error: pubspec.yaml says $version and core/Cargo.toml $core" >&2; exit 1; }
commit="$(git rev-parse HEAD)"
clean=true
[[ -z "$(git status --porcelain)" ]] || clean=false
if ! $clean; then
  git status --short >&2
  # Nobody edits there: what a step before this one rewrote would leave the
  # tag without its package, so it is said on the branch.
  [[ -z "${CI:-}" ]] || { echo "error: the CI changed the tree" >&2; exit 1; }
fi
if $snapshot; then
  name="$version+$(git rev-parse --short HEAD)"
  $clean || name="$name-dirty"
else
  $clean || { echo "error: the tree has changes (commit them, or --snapshot)" >&2; exit 1; }
  git tag --points-at HEAD | grep -qx "v$version" ||
    { echo "error: HEAD is not the tag v$version (tag it, or --snapshot)" >&2; exit 1; }
  name="$version"
fi

rustup target add aarch64-apple-darwin x86_64-apple-darwin >/dev/null
"${flutter[@]}" build macos --release

built=build/macos/Build/Products/Release/Vaelik.app
binary="$built/Contents/MacOS/Vaelik"
archs="$(lipo -archs "$binary")"
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] ||
  { echo "error: the app has $archs, not arm64 and x86_64" >&2; exit 1; }
# Check the same entry point that initRustLib() looks up in the process.
# A universal executable can still have its Rust exports stripped at link time.
probe=_frbgen_vaelik_rust_arc_increment_strong_count_RustOpaque_flutter_rust_bridgefor_generatedRustAutoOpaqueInnerLogPlayer
for arch in arm64 x86_64; do
  xcrun dyld_info -arch "$arch" -exports "$binary" |
    awk -v symbol="$probe" '$NF == symbol { found=1 } END { exit !found }' ||
    { echo "error: Rust bridge export missing from the $arch executable" >&2; exit 1; }
done
codesign --verify --deep "$built"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp -R "$built" "$stage/"
ln -s /Applications "$stage/Applications"
dmg="build/Vaelik-$name-macos.dmg"
rm -f "$dmg" "$dmg.commit"
hdiutil create -quiet -volname "Vaelik $version" -srcfolder "$stage" \
  -fs HFS+ -format UDZO "$dmg"
echo "$commit" > "$dmg.commit"
shasum -a 256 "$dmg"
echo "commit $commit"
