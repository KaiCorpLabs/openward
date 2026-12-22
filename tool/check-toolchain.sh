#!/usr/bin/env bash
# The Flutter builds (cargokit) use the toolchain the core pins.
set -euo pipefail

cd "$(dirname "$0")/.."
toolchain="$(sed -n 's/^channel = "\(.*\)"/\1/p' core/rust-toolchain.toml)"
if grep -n 'toolchain:' core/crates/openward-ffi/cargokit.yaml | grep -v "\"$toolchain\""; then
  echo "error: cargokit.yaml does not use Rust $toolchain (core/rust-toolchain.toml)" >&2
  exit 1
fi
