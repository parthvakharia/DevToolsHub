#!/bin/bash
# Builds one DMG that runs on both Apple silicon and Intel Macs. It doesn't publish anything.
#
#   Scripts/build-release.sh 0.1.0
#
# SIGN_IDENTITY picks the signing certificate. Use the same one for every release, or people will
# have to grant permissions again after updating. SIGN_IDENTITY=- makes an unsigned test build.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
IDENTITY="${SIGN_IDENTITY:-DevTools Hub Release}"
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Give a version, such as: $0 0.1.0" >&2
  exit 1
fi
if [[ "$IDENTITY" != "-" ]]; then
  if ! security find-identity -p codesigning | grep -qF "\"$IDENTITY\""; then
    echo "There's no certificate named \"$IDENTITY\" in your keychain." >&2
    exit 1
  fi
  if [[ -n "$(git status --porcelain)" ]]; then
    echo "Commit your changes first, so the release matches what's on GitHub." >&2
    exit 1
  fi
fi

OUT="build/release"
DMG="$OUT/DevToolsHub-$VERSION.dmg"
rm -rf "$OUT"
mkdir -p "$OUT/dmg"

echo "Building $VERSION for Apple silicon and Intel…"
xcodebuild -project DevToolsHub.xcodeproj -scheme DevToolsHub -configuration Release \
  -destination "generic/platform=macOS" -derivedDataPath "$OUT/derived" -quiet \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" \
  CODE_SIGN_IDENTITY=- build

APP="$OUT/dmg/DevTools Hub.app"
ditto "$OUT/derived/Build/Products/Release/DevToolsHub.app" "$APP"
# Sign here and not in xcodebuild, which would demand an Apple team for the package's resources.
codesign --force --sign "$IDENTITY" --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
for ARCH in arm64 x86_64; do
  lipo "$APP/Contents/MacOS/DevToolsHub" -verify_arch "$ARCH" || { echo "Missing $ARCH" >&2; exit 1; }
done

ln -s /Applications "$OUT/dmg/Applications"
hdiutil create -quiet -volname "DevTools Hub" -srcfolder "$OUT/dmg" -format UDZO "$DMG"
[[ "$IDENTITY" == "-" ]] || codesign --sign "$IDENTITY" --timestamp=none "$DMG"
(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" | tee "$(basename "$DMG").sha256")
echo "Ready: $DMG"
