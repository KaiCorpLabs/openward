#!/usr/bin/env bash
# Builds libghostty-vt at the pinned commit (GHOSTTY_COMMIT) into the user
# cache, where openward-ghostty's build.rs looks for it.
#
#   ./build-libghostty.sh                 # host target
#   ./build-libghostty.sh aarch64-linux-android
#   ./build-libghostty.sh --bindings      # host build + regenerate src/sys.rs
#
# Needs Zig 0.17.1 exactly (brew install zig) and git.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
commit="$(tr -d '[:space:]' < "$here/GHOSTTY_COMMIT")"
if [[ "$(uname)" == Darwin ]]; then
  cache="${OPENWARD_CACHE:-$HOME/Library/Caches/openward}"
else
  cache="${OPENWARD_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/openward}"
fi
src="$cache/ghostty/src"

bindings=false
target=native
for arg in "$@"; do
  case "$arg" in
    --bindings) bindings=true ;;
    *) target="$arg" ;;
  esac
done

zig_version="$(zig version)"
if [[ "$zig_version" != 0.17.1 ]]; then
  echo "error: Zig 0.17.1 required, found $zig_version (brew install zig)" >&2
  exit 1
fi

if [[ ! -d "$src/.git" ]]; then
  git clone --filter=blob:none https://github.com/ghostty-org/ghostty.git "$src"
fi
if ! git -C "$src" cat-file -e "$commit^{commit}" 2>/dev/null; then
  git -C "$src" fetch --quiet origin
fi
git -C "$src" -c advice.detachedHead=false checkout --quiet "$commit"

if [[ "$target" == native ]]; then
  arch="$(uname -m)"; [[ "$arch" == arm64 ]] && arch=aarch64
  os="$(uname | tr '[:upper:]' '[:lower:]')"
  case "$os" in
    darwin) os=macos ;;
    # Git Bash / MSYS on Windows: Rust's default target uses the MSVC ABI.
    mingw* | msys* | cygwin*) os=windows-msvc ;;
  esac
  name="$arch-$os"
  if [[ "$os" == windows-msvc ]]; then
    target_flag=("-Dtarget=$name")
  else
    # Any CPU of the kind, not only this one's: a library built on a newer
    # machine (a CI runner, the one that packs a release) must not stop
    # with SIGILL on an older one. A named target is baseline already.
    target_flag=("-Dcpu=baseline")
  fi
else
  name="$target"
  target_flag=("-Dtarget=$target")
fi
out="$cache/ghostty/build/${commit:0:8}/$name"
# ${a[@]+"${a[@]}"}: an empty array under `set -u` in macOS's bash 3.2.
flags=(-Demit-lib-vt=true -Doptimize=ReleaseFast ${target_flag[@]+"${target_flag[@]}"})
# What else makes the build: another Zig, other flags or another script
# make another library, though the commit and target are the same.
# sha256sum on Linux and in Git for Windows' bash; shasum on macOS.
sha256() { if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi; }
key="$({ echo "zig $zig_version"; echo "${flags[*]}"; cat "$0"; } | sha256 | cut -d' ' -f1)"
# The library is there. A glob with the folder quoted: on Windows it has
# backslashes (D:\a\_temp), and `compgen -G` reads them as escapes, so it
# never found a build and Windows rebuilt every time.
built() {
  local f
  for f in "$out"/lib/*ghostty-vt*; do
    [[ -e "$f" ]] && return 0
  done
  return 1
}
# Already built so for this commit and target.
if ! $bindings && built &&
  [[ "$(cat "$out/.build-key" 2>/dev/null)" == "$key" ]]; then
  echo "libghostty-vt: $out (cached)"
  exit 0
fi

# Zig 0.17.1 breaks when it downloads several packages at once from Ghostty's
# server: a TLS error on some networks (codeberg.org/ziglang/zig/issues/37557),
# a segmentation fault on the macOS runners since 2026-12-24, a closed
# connection on the Windows ones. So curl gets the packages the library needs
# and leaves them in Zig's cache, as `<hash>.tar.gz` with a `<hash>/` inside.
# Zig takes them from there and checks each hash before it uses them.
#
# One that is missing here, after moving to another Ghostty, Zig downloads
# itself: add it. `<build.zig.zon> <name>`, for its URL and its hash.
packages=(
  # Zig would clone this one with git, for translate_c. Same hash.
  "build.zig.zon aro"
  "build.zig.zon uucode"
  "pkg/translate-c/build.zig.zon translate_c"
  "pkg/highway/build.zig.zon highway"
  "pkg/wuffs/build.zig.zon wuffs"
)

# A field of a dependency: `field <build.zig.zon> <name> <url|hash>`.
field() {
  awk -v name=".$2" -v field=".$3" '
    { sub(/\r$/, "") }
    $1 == name && $3 == ".{" { inside = 1; next }
    inside && $1 == field { split($0, part, "\""); print part[2]; exit }
    inside && /^ *},/ { exit }
  ' "$src/$1"
}

# Zig's cache, a Unix path also on Windows.
zig_cache="$(zig env | sed -nE 's/^ *\.global_cache_dir = "(.*)",.*$/\1/p')"
if command -v cygpath >/dev/null; then
  zig_cache="$(cygpath -u "${zig_cache//\\\\/\\}")"
fi
[[ -n "$zig_cache" ]] || { echo "error: \`zig env\` does not say where its cache is" >&2; exit 1; }

fetched=()
fetch_packages() {
  local package file name url hash packed tmp
  mkdir -p "$zig_cache/p"
  for package in "${packages[@]}"; do
    file="${package% *}"
    name="${package#* }"
    url="$(field "$file" "$name" url)"
    hash="$(field "$file" "$name" hash)"
    if [[ -z "$url" || -z "$hash" ]]; then
      echo "error: no $name in Ghostty's $file: review \`packages\` in $0" >&2
      return 1
    fi
    packed="$zig_cache/p/$hash.tar.gz"
    [[ -f "$packed" ]] && continue
    tmp="$(mktemp -d)"
    curl -fsSL --retry 5 --retry-all-errors --connect-timeout 20 -o "$tmp/archive" "$url"
    mkdir "$tmp/$hash"
    tar -xf "$tmp/archive" -C "$tmp/$hash" --strip-components=1
    # Without it macOS's tar adds `._*` files, and the hash is another.
    COPYFILE_DISABLE=1 tar -czf "$tmp/packed" -C "$tmp" "$hash"
    # In place only when whole: another build may be reading the cache.
    mv "$tmp/packed" "$packed.$$"
    mv "$packed.$$" "$packed"
    rm -rf "$tmp"
    fetched+=("$packed")
  done
}

build() {
  (cd "$src" && zig build "${flags[@]}" --prefix "$out") && return 0
  # One that came wrong would stop every build after this one.
  rm -f ${fetched[@]+"${fetched[@]}"}
  return 1
}

rm -rf "$out"
fetch_packages
build
echo "$key" > "$out/.build-key"
echo "libghostty-vt: $out"

if $bindings; then
  (cd "$here/bindgen-gen" && cargo run --release -- "$out/include" "$here/src/sys.rs")
fi
