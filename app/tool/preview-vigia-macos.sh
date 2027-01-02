#!/bin/bash
# Private review build. No install, update of an existing copy or distribution.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ $(uname -s) != Darwin || $# != 1 ]]; then
  echo "Usage on macOS: bash tool/preview-vigia-macos.sh NEW_DIRECTORY" >&2
  exit 2
fi
# mkdir without -p deliberately refuses to reuse any previous run.
mkdir "$1"
out=$(cd "$1" && pwd -P)
bundle="$out/Vaelik Vigía.app"
# The optional, loopback-only fixture is a development example. Keep it
# outside Flutter's normal products, including during signing.
lab_build="$PWD/build/vigia-review"
(
  cd ../core
  CARGO_INCREMENTAL=0 CARGO_PROFILE_DEV_DEBUG=0 cargo build --locked --offline \
    -p vaelik-sftp --example vigia_review --target-dir "$lab_build"
)
flutter build macos --release --no-pub --target=tool/vigia_preview.dart
ditto 'build/macos/Build/Products/Release/Vaelik.app' "$bundle"
helper="$bundle/Contents/MacOS/vigia-review"
install -m 700 "$lab_build/debug/examples/vigia_review" "$helper"
codesign --force --sign - "$helper"
plist="$bundle/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string com.hesperialabs.vaelik.vigia.review "$plist"
plutil -replace CFBundleName -string 'Vaelik Vigía' "$plist"
plutil -insert CFBundleDisplayName -string 'Vaelik Vigía' "$plist"
# Only the separate copy gets a local ad hoc signature.
codesign --force --deep --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
printf '\n%s\n' "$bundle"
