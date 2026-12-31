#!/usr/bin/env bash
# Checks that a release APK still has what only the core calls, over JNI:
# R8 sees no use of VaultKeystore and takes it out unless told to keep it
# (app/android/app/proguard-rules.pro), and with it the vault's device key.
# The debug APK is not shrunk, so it would not show.
#
#   .github/scripts/check-android-release.sh app-release.apk
set -euo pipefail
apk="$1"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
dexdump="$(find "$sdk/build-tools" -name dexdump | sort -V | tail -1)"
[ -n "$dexdump" ] || { echo "dexdump not found in $sdk/build-tools" >&2; exit 1; }

# The class, up to where the next one starts.
class="$("$dexdump" "$apk" | awk '
  /Class descriptor/ { on = index($0, "Lcom/hesperialabs/vaelik/VaultKeystore;") }
  on')"
[ -n "$class" ] || { echo "VaultKeystore is not in $apk" >&2; exit 1; }
for method in create read remove; do
  grep -A1 "name *: '$method'" <<< "$class" |
    grep -qF "'(Ljava/lang/String;Z)[B'" ||
    { echo "VaultKeystore.$method is not in $apk" >&2; exit 1; }
done
echo "VaultKeystore and its three methods are in $apk"
