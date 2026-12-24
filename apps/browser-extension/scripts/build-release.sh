#!/bin/bash
# Builds the extension and zips it: one zip for Chrome and Edge, one for Firefox. It doesn't publish anything.
#
#   scripts/build-release.sh 0.1.0
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Give a version, such as: $0 0.1.0" >&2
  exit 1
fi

OUT="$PWD/build/release"
rm -rf "$OUT"
mkdir -p "$OUT"

EXTENSION_VERSION="$VERSION" npm run build
# The manifest must be at the top of the zip, not inside a folder. Firefox and the browsers' stores need that.
package() {
  local ZIP="DevToolsHub-$2-$VERSION.zip"
  (cd "$1" && zip -qrX "$OUT/$ZIP" . -x "*.DS_Store")
  (cd "$OUT" && shasum -a 256 "$ZIP" | tee "$ZIP.sha256")
  echo "Ready: build/release/$ZIP"
}
package dist Chrome
package dist-firefox Firefox
