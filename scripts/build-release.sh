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

# The disk image opens as a designed installer window: the app on the left, Applications on the
# right, an arrow between them. Finder lays the window out on the writable image (scripts/dmg/layout.applescript);
# if Finder can't be scripted, the image still works, just without the design.
mkdir -p "$OUT"
WORK=$(mktemp -d)
DEVICE=""
trap '[[ -n "$DEVICE" ]] && hdiutil detach "$DEVICE" -quiet 2>/dev/null; rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"
mkdir -p "$STAGE/.background" "$WORK/mnt"
ditto "$BUILT" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
swift scripts/dmg/background.swift "$WORK" >&2
tiffutil -cathidpicheck "$WORK/background.png" "$WORK/background@2x.png" -out "$STAGE/.background/background.tiff" 2>/dev/null
icon=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIconFile" "$BUILT/Contents/Info.plist" 2>/dev/null || echo AppIcon)
[[ -f "$BUILT/Contents/Resources/${icon%.icns}.icns" ]] && cp "$BUILT/Contents/Resources/${icon%.icns}.icns" "$STAGE/.VolumeIcon.icns"

# Build writable, mark the custom volume icon, then compress.
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg" >/dev/null 2>&1
DEVICE=$(hdiutil attach "$WORK/rw.dmg" -nobrowse -noautoopen -mountpoint "$WORK/mnt" | awk 'NR==1 {print $1}')
if [[ -f "$WORK/mnt/.VolumeIcon.icns" ]]; then
  # Finder info with the "has custom icon" flag (0x0400) set.
  xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "$WORK/mnt"
fi
if osascript scripts/dmg/layout.applescript "$WORK/mnt" >&2; then
  sleep 2   # let Finder finish writing .DS_Store
else
  echo "warning: Finder couldn't lay out the installer window; using the plain layout" >&2
fi
rm -rf "$WORK/mnt/.fseventsd"
hdiutil detach "$DEVICE" -quiet
DEVICE=""
rm -f "$DMG"
hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null 2>&1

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
