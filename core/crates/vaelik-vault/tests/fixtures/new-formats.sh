#!/usr/bin/env bash
# The names inside the data (headers, labels of the encryption, services of
# the keychain) changed all at once after 0.4, when OpenWard became Vaelik,
# and what 0.4 encrypted does not open since. So that the tests still read
# files laid out as 0.4 left them, make.sh writes them with the code of its
# tag and the names of today. This puts those names in `$1`, the tree of the
# tag. Nothing else in it changes.
set -euo pipefail
tree="${1:?usage: new-formats.sh <tree of a tag of 0.4>}"
find "$tree/core/crates" -name '*.rs' -path '*/src/*' -print0 | xargs -0 perl -pi -e '
  s/b"OW(VA|AP|DC|VK|VI|VH|LD|LF|KB|RP|KS|LU|PM)\b/b"VK$1/g;
  s/OWRK1/VKRK1/g;
  s/b"openward (?=(vault backup|envelope|device certificate|vault generation|private metadata|protected local data|local blob|local key box|calibration probe|remote account package|local recovery cache|alternate local unlock|recovery kit|Hello local KEK)\b)/b"vaelik /g;
  s/"openward-vault"/"vaelik-vault"/g;
  s/\bdev\.openward\.(ssh\.secure-enclave|local-unlock|device-only)\.v1\b/com.hesperialabs.vaelik.$1.v1/g;
'
