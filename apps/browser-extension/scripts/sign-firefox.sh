#!/bin/bash
# Has Mozilla sign the Firefox zip from build-release.sh, so Firefox keeps the extension after it quits.
# It isn't listed on Mozilla's site. Mozilla accepts each version only once.
#
#   WEB_EXT_API_KEY=… WEB_EXT_API_SECRET=… scripts/sign-firefox.sh 0.1.0
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
OUT="$PWD/build/release"
NAME="DevToolsHub-Firefox-$VERSION"
if [[ -z "${WEB_EXT_API_KEY:-}" || -z "${WEB_EXT_API_SECRET:-}" ]]; then
  echo "Set WEB_EXT_API_KEY and WEB_EXT_API_SECRET to the keys from addons.mozilla.org." >&2
  exit 1
fi
if ! [[ -f "$OUT/$NAME.zip" ]]; then
  echo "Run scripts/build-release.sh $VERSION first." >&2
  exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/extension" "$WORK/signed"
unzip -q "$OUT/$NAME.zip" -d "$WORK/extension"
# Mozilla asks for the source, because the build bundles it.
git archive --format=zip --output="$WORK/source.zip" HEAD
cat > "$WORK/metadata.json" <<JSON
{ "version": { "approval_notes": "To build it, use Node.js 24: npm ci && EXTENSION_VERSION=$VERSION npm run build. The result is in dist-firefox." } }
JSON

npx --no-install web-ext sign --no-input --no-config-discovery --channel=unlisted \
  --source-dir="$WORK/extension" --artifacts-dir="$WORK/signed" \
  --upload-source-code="$WORK/source.zip" --amo-metadata="$WORK/metadata.json"

SIGNED=("$WORK"/signed/*.xpi)
[[ -f "${SIGNED[0]}" ]] || { echo "Mozilla didn't return a signed file." >&2; exit 1; }
mv "${SIGNED[0]}" "$OUT/$NAME.xpi"
rm "$OUT/$NAME.zip" "$OUT/$NAME.zip.sha256" # The signed file replaces it.
(cd "$OUT" && shasum -a 256 "$NAME.xpi" | tee "$NAME.xpi.sha256")
echo "Ready: build/release/$NAME.xpi"
