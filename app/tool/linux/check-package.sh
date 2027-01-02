#!/usr/bin/env bash
# Whether a package for Linux works on the oldest system that is supported:
#
#   app/tool/linux/check-package.sh app/build/Vaelik-<version>-linux-<arch>.tar.gz
#
# First, what each of its binaries asks of glibc and libstdc++, which is
# printed also when it is right. Then the package opens in a container
# (podman or docker) of that system, without anything to build with: as it
# is unpacked, and installed from its menu entry; once, however often it is
# opened; and as big as it was left. Needs objdump (binutils).
set -euo pipefail

# The oldest system supported: these three change together. The versions are
# what the image's libc6 and libstdc++6 give.
MIN_IMAGE=docker.io/library/ubuntu:22.04@sha256:f8094bc50f643efc04935a4bc01e4050c7e117cfaefc6653c8215aa876f7762f
MIN_GLIBC=2.35
MIN_GLIBCXX=3.4.30

fail() {
  echo "::error title=Linux package::$1" >&2
  exit 1
}

# --- On this machine: what it asks for.

newest() { LC_ALL=C sort -Vu | tail -n 1; }

# Version $1 is newer than $2.
newer() { [[ "$1" != "$2" && "$(printf '%s\n' "$1" "$2" | newest)" == "$1" ]]; }

# The versions of $1 (GLIBC, GLIBCXX…) in the text $2, one per line. Packed
# relocations ask for a name of their own, which glibc has since 2.36.
versions() {
  sed 's/GLIBC_ABI_DT_RELR/GLIBC_2.36/g' <<< "$2" | { grep -oE "\b$1_[0-9][0-9.]*" || true; } \
    | sed "s/^$1_//" | LC_ALL=C sort -Vu
}

measure() {
  local folder="$1" row='%-36s %-8s %-8s %s\n' file name needs kind version limit symbols
  local glibc='' glibcxx='' over=()
  # shellcheck disable=SC2059
  printf "$row" '' GLIBC GLIBCXX CXXABI
  while IFS= read -r -d '' file; do
    name="${file#"$folder"/}"
    # The versions a file needs, and not those of its symbols: they are what
    # the loader looks for before it runs anything, weak symbols or not.
    needs="$(objdump -p "$file")"
    # shellcheck disable=SC2059
    printf "$row" "$name" "$(versions GLIBC "$needs" | newest)" \
      "$(versions GLIBCXX "$needs" | newest)" "$(versions CXXABI "$needs" | newest)"
    glibc="$(printf '%s\n' "$glibc" "$(versions GLIBC "$needs")" | newest)"
    glibcxx="$(printf '%s\n' "$glibcxx" "$(versions GLIBCXX "$needs")" | newest)"
    for kind in GLIBC GLIBCXX; do
      limit="$MIN_GLIBC"
      [[ "$kind" == GLIBC ]] || limit="$MIN_GLIBCXX"
      for version in $(versions "$kind" "$needs"); do
        newer "$version" "$limit" || continue
        symbols="$(objdump -T "$file" \
          | awk -v v="${kind}_$version" 'NF > 1 { s = $(NF - 1); gsub(/[()]/, "", s); if (s == v) printf " %s", $NF }')"
        over+=("$name asks for ${kind}_$version:${symbols:- no symbol of its own}")
      done
    done
  done < <(find "$folder" -type f \( -name vaelik -o -name '*.so*' \) -print0 | sort -z)
  [[ -n "$glibc" ]] || fail "no binary of the package says which glibc it needs"
  echo "The package needs glibc $glibc and GLIBCXX ${glibcxx:-none}; supported from $MIN_GLIBC and $MIN_GLIBCXX."
  if ((${#over[@]})); then
    printf '%s\n' "${over[@]}" >&2
    fail "it needs a newer system than the oldest supported: ${over[0]}"
  fi
}

check() {
  local package="$1" runtime self arch host platform=()
  runtime="${RUNTIME:-$(command -v podman || command -v docker || true)}"
  [[ -n "$runtime" ]] || fail "podman or docker required"
  package="$(cd "$(dirname "$package")" && pwd)/$(basename "$package")"
  self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  arch="${package##*-linux-}"
  arch="${arch%.tar.gz}"
  host="$(uname -m)"
  [[ "$host" != arm64 ]] || host=aarch64
  [[ "$arch" == "$host" ]] || platform=(--platform "linux/${arch/x86_64/amd64}")

  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  tar -xzf "$package" -C "$tmp"
  measure "$tmp/Vaelik"

  # Unlabeled for SELinux, as in package-linux.sh.
  "$runtime" run --rm ${platform[@]+"${platform[@]}"} --security-opt label=disable \
    -v "$package:/package.tar.gz:ro" -v "$self:/check-package.sh:ro" \
    "$MIN_IMAGE" bash /check-package.sh --in-container
}

# --- In the container, as root: a desktop's libraries, and a user.

prepare() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get -qq -o APT::Update::Error-Mode=any -o Acquire::Retries=2 update
  # What the app needs, and then what this check does.
  apt-get -qq -o Acquire::Retries=2 install -y --no-install-recommends \
    libgtk-3-0 libstdc++6 libegl1 libgles2 libgl1 libgl1-mesa-dri fonts-dejavu-core \
    xvfb x11-utils openbox wmctrl dbus libglib2.0-bin desktop-file-utils >/tmp/apt.log 2>&1 \
    || { cat /tmp/apt.log; fail "the packages that the check needs were not installed"; }
  # Only root can make it, and X needs it.
  mkdir -p -m 1777 /tmp/.X11-unix
  useradd --create-home tester
  exec runuser -u tester -- env -i PATH=/usr/bin:/bin HOME=/home/tester LANG=C.UTF-8 \
    DISPLAY=:99 LIBGL_ALWAYS_SOFTWARE=1 \
    dbus-run-session -- bash /check-package.sh --as-user
}

# --- In the container, as a user: it opens.

log=/tmp/vaelik.log

# Runs the rest until it is true, $1 seconds at most.
wait_for() {
  local end=$((SECONDS + $1))
  shift
  until "$@" >/dev/null 2>&1; do
    ((SECONDS < end)) || return 1
    sleep 0.2
  done
}

# The app's windows that can be seen: it shows them with its first frame.
windows() {
  local id
  for id in $(xwininfo -root -tree | awk '$2 == "\"Vaelik\":" { print $1 }'); do
    if [[ "$(xwininfo -id "$id" 2>/dev/null)" == *"Map State: IsViewable"* ]]; then echo "$id"; fi
  done
}

# The processes that run the file $1.
processes() {
  local exe
  for exe in /proc/[0-9]*/exe; do
    if [[ "$exe" -ef "$1" ]]; then
      exe="${exe#/proc/}"
      echo "${exe%/exe}"
    fi
  done
}

# The app in $1 is up, and the core opened its data, in $2.
is_open() { [[ -n "$(processes "$1/vaelik")" && -n "$(windows)" && -s "$2/vault.db" ]]; }
is_closed() { [[ -z "$(processes "$1/vaelik")" && -z "$(windows)" ]]; }

app_failed() {
  echo "--- what the app said" >&2
  tail -n 50 "$log" >&2
  fail "$1"
}

must_open() {
  wait_for 60 is_open "$1" "$2" || app_failed "$3: in 60 s there is no window, or no vault"
  # Not one that goes away at once.
  sleep 2
  is_open "$1" "$2" || app_failed "$3: it opened, and closed by itself"
  echo "ok: $3"
}

must_close() {
  local pid
  for pid in $(processes "$1/vaelik"); do kill "$pid"; done
  wait_for 15 is_closed "$1" || app_failed "it does not close"
}

contents() { (cd "$1" && find . -type f -exec sha256sum {} + | sort); }

as_unpacked() {
  local package="$1" data
  data="$(mktemp -d)"
  VAELIK_DATA="$data" "$package/vaelik" >"$log" 2>&1 &
  must_open "$package" "$data" "opens as it is unpacked"
  must_close "$package"
}

has_windows() { [[ "$(windows | wc -l)" -eq "$1" ]]; }

# With the app in $1 open on the folder of its user's data.
opens_once() {
  local app="$1" code=0 other
  # It answers by ending, which a second window does not do.
  timeout 10 "$app/vaelik" >>"$log" 2>&1 || code=$?
  ((code == 0)) || app_failed "opened again, it ends with $code and not 0 (124: it stayed open)"
  sleep 2
  has_windows 1 || app_failed "opened again, there are $(windows | wc -l) windows"
  echo "ok: opened again, it is the same window"

  # Another profile is another Vaelik.
  other="$(mktemp -d)"
  VAELIK_DATA="$other" "$app/vaelik" >>"$log" 2>&1 &
  wait_for 60 has_windows 2 || app_failed "with VAELIK_DATA there is no second window"
  wait_for 15 test -s "$other/vault.db" || app_failed "with VAELIK_DATA there is no second vault"
  echo "ok: with VAELIK_DATA there are two"
}

as_installed() {
  local package="$1" app entry data class window before left
  # A new home, and with a space: the menu entry has to quote it.
  export HOME="$HOME/a home"
  mkdir "$HOME"
  app="$HOME/.local/lib/vaelik"
  entry="$HOME/.local/share/applications/com.hesperialabs.vaelik.desktop"
  data="$HOME/.local/share/com.hesperialabs.vaelik"

  "$package/install.sh"
  desktop-file-validate "$entry" || fail "the menu entry is not valid"
  # As the menu does it: GLib reads the entry and runs its Exec.
  gio launch "$entry" >"$log" 2>&1 || app_failed "the menu entry does not run"
  must_open "$app" "$data" "opens from its menu entry"

  class="$(sed -n 's/^StartupWMClass=//p' "$entry")"
  window="$(windows | head -n 1)"
  # GTK gives two, the second with a capital; desktops look at both.
  [[ "$(xprop -id "$window" WM_CLASS)" == *"\"$class\""* ]] \
    || fail "the window is not its menu entry's: $(xprop -id "$window" WM_CLASS)"
  echo "ok: the window is its menu entry's"

  opens_once "$app"

  if "$app/install.sh" --uninstall 2>/dev/null; then fail "it was uninstalled while open"; fi
  must_close "$app"

  before="$(contents "$data")"
  "$package/install.sh" >/dev/null
  "$app/install.sh" --uninstall
  [[ "$(contents "$data")" == "$before" ]] || fail "installing or uninstalling changed the data"
  left="$(find "$HOME/.local" ! -type d ! -path "$data/*")"
  [[ -z "$left" && ! -e "$app" ]] || fail "uninstalling leaves: $app $left"
  echo "ok: updated and uninstalled, and only the data is left"
}

size() {
  xwininfo -id "$(windows | head -n 1)" | awk '$1 == "Width:" { w = $2 } $1 == "Height:" { print w "x" $2 }'
}
is_sized() { [[ "$(size)" == "$1" ]]; }
must_be_sized() { wait_for 10 is_sized "$1" || app_failed "$2: the window is $(size), not $1"; }
resize() {
  wmctrl -i -r "$(windows | head -n 1)" -e "0,-1,-1,${1/x/,}"
  must_be_sized "$1" "resized"
}

# What window.ini, $1, says: width, height and maximized.
is_saved() { [[ "$(sed -n 's/^\(width\|height\|maximized\)=//p' "$1" | xargs)" == "$2" ]]; }
is_maximized() { [[ "$(xprop -id "$(windows | head -n 1)" _NET_WM_STATE)" == *_NET_WM_STATE_MAXIMIZED_VERT* ]]; }

maximize() { wmctrl -i -r "$(windows | head -n 1)" -b "$1,maximized_vert,maximized_horz"; }

# As its user does, and not with a signal: the app has something to do then.
close_window() {
  wmctrl -i -c "$(windows | head -n 1)"
  wait_for 15 is_closed "$1" || app_failed "its window does not close"
}

# With the data that as_installed left. It needs a window manager, which is
# who maximizes and closes windows.
remembers_its_window() {
  local package="$1" data="$HOME/.local/share/com.hesperialabs.vaelik" saved
  saved="$data/window.ini"
  openbox --sm-disable >/tmp/openbox.log 2>&1 &
  wait_for 15 wmctrl -m || { cat /tmp/openbox.log; fail "there is no window manager"; }

  echo "not what it expects" >"$saved"
  "$package/vaelik" >"$log" 2>&1 &
  must_open "$package" "$data" "opens with a broken window.ini"
  must_be_sized 1280x720 "with a broken window.ini"
  resize 1000x700
  wait_for 5 is_saved "$saved" "1000 700 false" || app_failed "the new size is not saved: $(cat "$saved")"
  # And what changes just before closing.
  resize 1100x650
  sleep 0.2
  close_window "$package"
  is_saved "$saved" "1100 650 false" || app_failed "the last size is not saved: $(cat "$saved")"

  "$package/vaelik" >"$log" 2>&1 &
  must_open "$package" "$data" "opens again after resizing it"
  must_be_sized 1100x650 "opened again"
  close_window "$package"

  "$package/vaelik" >"$log" 2>&1 &
  must_open "$package" "$data" "opens to be maximized"
  maximize add
  wait_for 10 is_maximized || app_failed "it does not maximize"
  wait_for 5 is_saved "$saved" "1100 650 true" || app_failed "maximized, it is not saved so: $(cat "$saved")"
  close_window "$package"

  "$package/vaelik" >"$log" 2>&1 &
  must_open "$package" "$data" "opens again after maximizing it"
  wait_for 10 is_maximized || app_failed "it was maximized, and is not"
  sleep 1
  is_saved "$saved" "1100 650 true" || app_failed "maximized, it forgets its size: $(cat "$saved")"
  maximize remove
  must_be_sized 1100x650 "no longer maximized"
  close_window "$package"
  is_saved "$saved" "1100 650 false" || app_failed "no longer maximized, it is not saved so: $(cat "$saved")"
  echo "ok: it remembers its size, and that it was maximized"
}

open_it() {
  Xvfb "$DISPLAY" -screen 0 1920x1200x24 >/tmp/xvfb.log 2>&1 &
  wait_for 15 xwininfo -root || { cat /tmp/xvfb.log; fail "there is no screen to open it on"; }
  tar -xzf /package.tar.gz -C "$HOME"
  # Here, because as_installed moves HOME.
  local package="$HOME/Vaelik"
  as_unpacked "$package"
  as_installed "$package"
  remembers_its_window "$package"
}

case "${1:-}" in
  --in-container) prepare ;;
  --as-user) open_it ;;
  *.tar.gz) check "$1" ;;
  *) echo "usage: check-package.sh <package.tar.gz>" >&2; exit 2 ;;
esac
