#!/usr/bin/env bash
# Adds to Flutter's bundle for Linux what installs it (app/linux/install.sh):
# the script, the menu entry, the icons, and the list of the package's files.
set -euo pipefail

bundle="${1:?usage: add-installer.sh <bundle>}"
linux="$(cd "$(dirname "$0")/../../linux" && pwd)"
id=com.hesperialabs.vaelik

mkdir -p "$bundle/share/applications" "$bundle/share/icons"
cp "$linux/install.sh" "$bundle/"
chmod 755 "$bundle/install.sh"
cp "$linux/$id.desktop" "$bundle/share/applications/"
cp -R "$linux/icons/hicolor" "$bundle/share/icons/"
mkdir -p "$bundle/share/icons/hicolor/512x512/apps"
cp "$linux/vaelik.png" "$bundle/share/icons/hicolor/512x512/apps/$id.png"
# Itself too. What is not in it, the installer neither copies nor deletes.
touch "$bundle/share/files"
(cd "$bundle" && find . ! -type d | LC_ALL=C sort > share/files)
