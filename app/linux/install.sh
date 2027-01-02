#!/usr/bin/env bash
# Installs Vaelik for you alone, without root, from the unpacked package:
#
#   ./install.sh              # or again, from a newer package, to update
#   ./install.sh --uninstall  # also ~/.local/lib/vaelik/install.sh --uninstall
#
# The app goes to ~/.local/lib/vaelik, its command to ~/.local/bin, and its
# menu entry and icons to ~/.local/share. Your data is in none of them, and
# neither installing nor uninstalling touches it.
set -euo pipefail

id=com.hesperialabs.vaelik
fail() { echo "error: $1" >&2; exit 1; }

# The folder is one this script made, and holds nothing else: it is going to
# be replaced or deleted, and somebody may have put their data in it.
only_ours() {
  local others
  [[ -d "$app" && ! -L "$app" && -f "$app/share/files" ]] \
    || fail "$app is not an installation of Vaelik: move it elsewhere and try again"
  others="$(cd "$app" && find . ! -type d | LC_ALL=C sort | LC_ALL=C comm -23 - share/files)"
  [[ -z "$others" ]] \
    || fail "$app holds files that Vaelik did not put there: move them elsewhere and try again"$'\n'"$others"
}

not_running() {
  local exe
  for exe in /proc/[0-9]*/exe; do
    if [[ "$exe" -ef "$app/vaelik" ]]; then fail "Vaelik is open: close it and try again"; fi
  done
}

# Beside the app, to put it in its place, or out of it, in one step.
make_tmp() {
  tmp="$(mktemp -d "$lib/.vaelik.XXXXXX")"
  trap clean_up EXIT
}

# Whatever stops it halfway, the version that was there comes back.
clean_up() {
  if [[ -d "$tmp/old" && ! -e "$app" ]]; then mv "$tmp/old" "$app" || return; fi
  rm -rf "$tmp"
}

install_app() {
  local here entry icon line
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  [[ -f "$here/vaelik" && -f "$here/share/files" ]] || fail "run it from the unpacked package"
  # What the menu entry's Exec cannot hold, not even in quotes, without
  # desktops disagreeing on how to read it.
  case "$app" in
    *[\"\`\$\\%]* | *$'\n'*) fail "the path of your home folder has characters that a menu entry cannot hold" ;;
  esac
  # With no folder of its own yet, the app takes one named «vaelik» here as
  # its data's: installed in it, uninstalling would delete the vault.
  mkdir -p "$lib" "$bin" "$share/applications"
  [[ ! "$lib" -ef "$share" ]] || fail "XDG_DATA_HOME is $share, where Vaelik would keep its data inside the app"
  if [[ -e "$app" || -L "$app" ]]; then only_ours; fi
  not_running

  # Only the package's own files, whatever else is in its folder by now, and
  # all of them before the version that was there moves.
  make_tmp
  mkdir "$tmp/new"
  tar -C "$here" -cf - -T "$here/share/files" | tar -C "$tmp/new" -xf - || fail "the package is not complete"
  if [[ -e "$app" ]]; then mv "$app" "$tmp/old"; fi
  mv "$tmp/new" "$app"

  for icon in "$app"/share/icons/hicolor/*/apps/"$id.png"; do
    line="${icon#"$app"/share/}"
    mkdir -p "$share/${line%/*}"
    cp "$icon" "$share/$line"
  done
  # Desktops look for new icons when the folder's date changes.
  touch "$share/icons/hicolor"
  entry="$share/applications/$id.desktop"
  while IFS= read -r line; do
    case "$line" in Exec=*) line="Exec=\"$app/vaelik\"" ;; esac
    printf '%s\n' "$line"
  done < "$app/share/applications/$id.desktop" > "$tmp/entry"
  mv "$tmp/entry" "$entry"

  echo "Vaelik is installed in $app, and in the menu of applications."
  if [[ -e "$bin/vaelik" || -L "$bin/vaelik" ]] && [[ "$(readlink "$bin/vaelik")" != "$app/vaelik" ]]; then
    echo "$bin/vaelik was there already and stays as it is."
  else
    ln -sf "$app/vaelik" "$bin/vaelik"
    case ":$PATH:" in
      *":$bin:"*) ;;
      *) echo "To open it as «vaelik» in a terminal, add $bin to your PATH." ;;
    esac
  fi
  echo "To uninstall it: \"$app/install.sh\" --uninstall"
}

uninstall_app() {
  if [[ -e "$app" || -L "$app" ]]; then
    only_ours
    not_running
    make_tmp
    mv "$app" "$tmp/gone"
  fi
  if [[ "$(readlink "$bin/vaelik")" == "$app/vaelik" ]]; then rm -f "$bin/vaelik"; fi
  rm -f "$share/applications/$id.desktop" "$share"/icons/hicolor/*/apps/"$id.png"
  echo "Vaelik is uninstalled. Your data is still in $share/$id, if you ever opened it."
}

# In a function, read whole before it starts: it deletes its own file.
main() {
  [[ "$EUID" != 0 ]] || fail "run it as yourself, without sudo: it installs Vaelik for you alone"
  [[ "${HOME:-}" == /* ]] || fail "HOME is not set"
  # Vaelik refuses to keep its data under folders that others can write to,
  # which is how some systems would have them made.
  umask 022
  lib="$HOME/.local/lib"
  app="$lib/vaelik"
  bin="$HOME/.local/bin"
  share="${XDG_DATA_HOME:-}"
  # A relative one does not count, says the specification.
  [[ "$share" == /* ]] || share="$HOME/.local/share"
  case "$#:${1:-}" in
    0:) install_app ;;
    1:--uninstall) uninstall_app ;;
    *) echo "usage: install.sh [--uninstall]" >&2; exit 2 ;;
  esac
  exit
}
main "$@"
