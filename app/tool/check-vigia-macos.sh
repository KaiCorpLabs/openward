#!/bin/bash
# Exercise the desktop with native Rust and only the bundled loopback example.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
case "$(uname -s)/$(uname -m)" in
  Darwin/arm64) arch=aarch64 ;;
  Darwin/x86_64) arch=x86_64 ;;
  *) echo "The review tool requires macOS" >&2; exit 2 ;;
esac
lib="$PWD/build/macos/Build/Intermediates.noindex/Runner.build/Release/Runner.build"
export VIGIA_TEST_LIB="$lib/$arch-apple-darwin/release/libvaelik_ffi.dylib"
export VIGIA_TEST_EXAMPLE="$PWD/build/vigia-review/debug/examples/vigia_review"
if [[ ! -x $VIGIA_TEST_EXAMPLE || ! -f $VIGIA_TEST_LIB ]]; then
  echo "Build the local preview first with tool/preview-vigia-macos.sh" >&2
  exit 1
fi
# Set HOME before Flutter starts. No changes to the developer's home, SSH
# agent, personal key files or application support directories.
export PUB_CACHE="${PUB_CACHE:-$HOME/.pub-cache}"
export FLUTTER_SUPPRESS_ANALYTICS=true
root="$(mktemp -d)/Vaelik-Vigia-$(uuidgen)"
mkdir -m 700 "$root" "$root/home" "$root/tmp"
export VAELIK_REVIEW_ROOT="$root" HOME="$root/home" ZDOTDIR="$root/home"
export SSH_AUTH_SOCK="$root/no-agent" TMPDIR="$root/tmp/"
flutter test --no-pub --no-version-check -r expanded tool/vigia_review_test.dart "$@"
