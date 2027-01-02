#!/usr/bin/env bash
# GitHub Actions validates pull requests and releases. To reproduce failures
# on this machine, use one of the following commands:
#
#   tool/ci.sh           # full local suite on macOS
#   tool/ci.sh --quick   # without the window tests, for each commit
#   tool/ci.sh --check   # exit 0 if HEAD has a full passing run
#
# Everything it checks, GitHub Actions does too, except what needs a Mac
# with Xcode: the core and the app for iOS, and the window tests on macOS,
# of which Actions runs only some. A change to either, try it here.
#
# A full run on a clean tree leaves a note on HEAD (git notes --ref=ci),
# which --check looks for. The S2 test servers are started and stopped
# here, and the SSH tests fail instead of skipping without them.
#
# Needs Zig 0.17.1, FVM, cargo-deny, and podman (or docker); the window tests
# need macOS. They stall while someone uses the Mac ("Failed to foreground
# app"), so each runs under a time limit.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mode=full
case "${1:-}" in
  "") ;;
  --quick) mode=quick ;;
  --check)
    note="$(git notes --ref=ci show HEAD 2>/dev/null || true)"
    if [[ "$note" == "ok full "* ]]; then
      echo "ci: $note"
      exit 0
    fi
    echo "ci: no full passing run for $(git rev-parse --short HEAD) (tool/ci.sh)" >&2
    exit 1
    ;;
  *) echo "usage: tool/ci.sh [--quick | --check]" >&2; exit 2 ;;
esac

started="$(date +%s)"
step() { printf '\n== %s (%ss)\n' "$1" "$(($(date +%s) - started))"; }
# Kills a command that runs longer than $1 seconds.
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

# A window test stalls when its app cannot come to the front ("Failed to
# foreground app", while someone uses the Mac). Runs `limit "$@"` and, each
# time the output goes quiet for 25 s, brings the app under test to the
# front: only the one already running, never a new one on the real data.
window_test() {
  local log pid quiet app=build/macos/Build/Products/Debug/Vaelik.app
  log="$(mktemp)"
  limit "$@" > >(tee "$log") 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    sleep 5
    quiet=$(($(date +%s) - $(stat -f %m "$log")))
    if ((quiet >= 25)) && pgrep -f "$app/Contents/MacOS/Vaelik" >/dev/null; then
      open "$app"
      touch "$log"
    fi
  done
  local status=0
  wait "$pid" || status=$?
  rm -f "$log"
  return "$status"
}

# Whether this run tested HEAD as committed.
clean=true
[[ -z "$(git status --porcelain)" ]] || clean=false

# Building the spikes rewrites their lock files (the version of the core's
# crates they use): those that were as committed are put back at the end.
spike_locks=()
for lock in spikes/s1-terminal/termbench/Cargo.lock spikes/s2-ssh/sshprobe/Cargo.lock; do
  git diff --quiet -- "$lock" && spike_locks+=("$lock")
done
restore_locks() {
  if ((${#spike_locks[@]})); then
    git -C "$root" checkout -- "${spike_locks[@]}"
  fi
}
trap restore_locks EXIT

step "the CI's scripts"
python3 -m unittest discover -s .github/scripts
python3 .github/scripts/check_old_name.py
python3 .github/scripts/check_links.py

step "libghostty-vt"
core/crates/vaelik-ghostty/build-libghostty.sh

step "Rust: format and lints"
tool/check-toolchain.sh
(cd core && cargo fmt --all -- --check)
(cd core && cargo clippy --locked --workspace --all-targets -- -D warnings)
(cd core && cargo clippy --locked -p vaelik-term --features alacritty --all-targets -- -D warnings)

step "Rust: mobile targets compile"
# The whole core, as the Android and iOS apps build it (docs/plan/movil.md):
# libghostty-vt for each target, Xcode's clang for iOS and the NDK's for
# Android (aws-lc, SQLite).
mobile=(aarch64-apple-ios aarch64-apple-ios-sim aarch64-linux-android x86_64-linux-android)
zig_target() {
  case "$1" in
    aarch64-apple-ios) echo aarch64-ios ;;
    aarch64-apple-ios-sim) echo aarch64-ios-simulator ;;
    *) echo "$1" ;;
  esac
}
(cd core && rustup target add "${mobile[@]}" >/dev/null)
ndk="${ANDROID_NDK_HOME:-$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/ndk/* 2>/dev/null | sort -V | tail -1)}"
ndk_bin="$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin 2>/dev/null | head -1)"
if [[ -z "$ndk_bin" ]]; then
  echo "error: Android NDK not found (ANDROID_NDK_HOME)" >&2
  exit 1
fi
for target in "${mobile[@]}"; do
  core/crates/vaelik-ghostty/build-libghostty.sh "$(zig_target "$target")" >/dev/null
  env_vars=()
  if [[ "$target" == *-android ]]; then
    var="${target//-/_}"
    env_vars=("CC_$var=$ndk_bin/$target"28-clang "AR_$var=$ndk_bin/llvm-ar")
  fi
  (cd core && env "${env_vars[@]+"${env_vars[@]}"}" cargo check --workspace --target "$target")
done

step "Rust: dependencies"
(cd core && cargo deny check)
python3 .github/scripts/check_advisories.py
# What the app lists as the core's licenses is what it ships.
tool/licenses.sh --check

step "Spikes: lints"
(cd spikes/s1-terminal/termbench && cargo fmt -- --check && cargo clippy --all-targets -- -D warnings)
(cd spikes/s2-ssh/sshprobe && cargo fmt -- --check && cargo clippy --all-targets -- -D warnings && cargo test)
make bench

step "S2 test servers"
runtime="${S2_RUNTIME:-$(command -v podman || command -v docker || true)}"
[[ -n "$runtime" ]] || { echo "error: podman or docker required" >&2; exit 1; }
export S2_RUNTIME="$runtime"
machine=false
if [[ "$(basename "$runtime")" == podman && "$(uname)" == Darwin ]] && ! podman info >/dev/null 2>&1; then
  podman machine start
  machine=true
fi
cleanup() {
  "$root/spikes/s2-ssh/servers/down.sh"
  if $machine; then podman machine stop >/dev/null 2>&1 || true; fi
  restore_locks
}
trap cleanup EXIT
spikes/s2-ssh/servers/up.sh
export VAELIK_REQUIRE_SERVERS=1

step "Rust: tests"
(cd core && cargo test --locked --workspace)
(cd core && cargo test --locked -p vaelik-term --features alacritty)
(cd spikes/s2-ssh/sshprobe && cargo run --release -- matrix)

step "App: analysis and unit tests"
cd app
fvm flutter pub get --enforce-lockfile >/dev/null
fvm flutter analyze
fvm dart format --output=none --set-exit-if-changed lib test integration_test tool
fvm flutter test test/

if [[ "$mode" == full ]]; then
  if [[ "$(uname)" != Darwin ]]; then
    echo "error: the window tests run on macOS; use --quick here" >&2
    exit 1
  fi
  shots="${VAELIK_SHOTS:-${TMPDIR:-/tmp}/vaelik-shots}"
  defines=(--dart-define=VAELIK_REQUIRE_SERVERS=true "--dart-define=VAELIK_SHOTS=$shots")
  # mobile_test: the phone's layout on the desktop; on a simulator or an
  # emulator it also tries the phone's keychain (docs/plan/movil.md).
  for test in ffi_test ui_test a11y_test mobile_test; do
    step "App: integration_test/$test.dart"
    window_test 1800 fvm flutter test "integration_test/$test.dart" -d macos "${defines[@]}"
  done
  step "App: gallery"
  window_test 1800 fvm flutter drive -d macos --driver=test_driver/integration_test.dart \
    --target=integration_test/gallery_test.dart "${defines[@]}"
  # The phones' apps build (cargokit builds the core for them too).
  step "App: Android and iOS builds"
  fvm flutter build apk --debug --target-platform android-arm64
  fvm flutter build ios --simulator --debug
fi
cd "$root"

step "Done"
if [[ "$mode" == full ]] && $clean; then
  git notes --ref=ci add -f -m "ok full $(date -u +%Y-%m-%dT%H:%M:%SZ)" HEAD
  echo "ci: noted on $(git rev-parse --short HEAD)"
elif [[ "$mode" == full ]]; then
  echo "ci: passed, but the tree has changes: not noted on HEAD"
fi
