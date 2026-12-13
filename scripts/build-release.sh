#!/bin/zsh
# Builds a universal (Apple silicon + Intel) Release of My Mac and packs it in a disk image.
#   scripts/build-release.sh
# Writes build/release/MyMac-<version>.dmg and a .sha256 file next to it, and prints the version.
#
# Signing is optional. Without these variables the app is ad-hoc signed, which runs fine but makes
# macOS ask the user to approve it on first launch. With them, it is signed and notarized by Apple:
#   MYMAC_SIGN_IDENTITY   "Developer ID Application: Your Name (TEAMID)", already in the keychain
#   APPLE_ID, APPLE_TEAM_ID, APPLE_APP_PASSWORD   for notarization (an app-specific password)
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="My Mac"
VERSION=$(scripts/version.sh)
BUILD=$(scripts/version.sh --build)
OUT="build/release"
DMG="$OUT/MyMac-$VERSION.dmg"
DERIVED="build/release-derived"
BUILT="$DERIVED/Build/Products/Release/$APP_NAME.app"
COMMIT=$(git rev-parse HEAD)
REPO="${MYMAC_UPDATE_REPO:-JasimIhsan/my-mac}"

command -v xcodegen >/dev/null && xcodegen generate --quiet

echo "Building $APP_NAME $VERSION ($BUILD) for Apple silicon and Intel…" >&2
rm -rf "$DERIVED"
xcodebuild -project MyMac.xcodeproj -scheme MyMac -configuration Release -derivedDataPath "$DERIVED" \
  -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
  MYMAC_BUILD_COMMIT="$COMMIT" MYMAC_UPDATE_CHANNEL=release MYMAC_UPDATE_REPO="$REPO" \
  build -quiet >&2
[[ -d "$BUILT" ]] || { echo "Build failed: $BUILT not found" >&2; exit 1; }
archs=$(lipo -archs "$BUILT/Contents/MacOS/$APP_NAME")
[[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || { echo "The app isn't universal ($archs)" >&2; exit 1; }

if [[ -n "${MYMAC_SIGN_IDENTITY:-}" ]]; then
  echo "Signing with $MYMAC_SIGN_IDENTITY…" >&2
  codesign --force --deep --options runtime --timestamp --sign "$MYMAC_SIGN_IDENTITY" "$BUILT"
fi
codesign --verify --deep --strict "$BUILT"

mkdir -p "$OUT"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$BUILT" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

if [[ -n "${MYMAC_SIGN_IDENTITY:-}" ]]; then
  codesign --force --timestamp --sign "$MYMAC_SIGN_IDENTITY" "$DMG"
  if [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
    echo "Notarizing (this can take a few minutes)…" >&2
    xcrun notarytool submit "$DMG" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" \
      --password "$APPLE_APP_PASSWORD" --wait >&2
    xcrun stapler staple "$DMG" >&2
  fi
fi

(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
echo "Disk image: $DMG" >&2
echo "$VERSION"
