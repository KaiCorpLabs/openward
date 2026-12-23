#!/usr/bin/env bash
# Builds and runs the tests of the Linux runner's own code, which need
# neither Flutter nor a window: a C++ compiler, pkg-config, GLib's headers
# and dbus-daemon.
set -euo pipefail

runner="$(cd "$(dirname "$0")/../app/linux/runner" && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT

# The flags of the app itself (app/linux/CMakeLists.txt).
# shellcheck disable=SC2046
"${CXX:-c++}" -std=c++14 -Wall -Werror -g \
  "$runner/session_lock.cc" "$runner/session_lock_test.cc" \
  $(pkg-config --cflags --libs gio-2.0) -o "$out/session_lock_test"
"$out/session_lock_test"
