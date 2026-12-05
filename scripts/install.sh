#!/bin/zsh
# Builds My Mac (Release) and installs it in /Applications.
#   scripts/install.sh          build and install
#   scripts/install.sh --dmg    also make build/My Mac.dmg to install on another Mac
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="My Mac"
BUNDLE_ID="com.example.MyMac"
DEST="/Applications/$APP_NAME.app"
BUILT="build/Build/Products/Release/$APP_NAME.app"

if command -v xcodegen >/dev/null; then
  xcodegen generate --quiet
fi

COMMIT=$(git rev-parse HEAD 2>/dev/null || echo "")
[[ -n "$COMMIT" && -n "$(git status --porcelain 2>/dev/null)" ]] && COMMIT="$COMMIT-dirty"

echo "Building $APP_NAME (Release)…"
xcodebuild -project MyMac.xcodeproj -scheme MyMac -configuration Release -derivedDataPath build build \
  MYMAC_BUILD_COMMIT="$COMMIT" 2>&1 \
  | grep -E "error:|BUILD (SUCCEEDED|FAILED)" || true
[[ -d "$BUILT" ]] || { echo "Build failed: $BUILT not found" >&2; exit 1; }

# Quit the running copy (installed or from the build folder) so the new one can replace it.
osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
sleep 1
pkill -x "$APP_NAME" 2>/dev/null || true

# Only ever replace a previous install of this same app.
if [[ -d "$DEST" ]]; then
  existing=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$DEST/Contents/Info.plist" 2>/dev/null || true)
  if [[ "$existing" != "$BUNDLE_ID" ]]; then
    echo "$DEST belongs to another app ($existing). Not replacing it." >&2
    exit 1
  fi
  rm -rf "$DEST"
fi

ditto "$BUILT" "$DEST"
# Make Finder, the Dock and Spotlight pick up the new copy and its icon.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" || true
touch "$DEST"
echo "Installed $DEST"

if [[ "${1:-}" == "--dmg" ]]; then
  STAGE=$(mktemp -d)
  ditto "$DEST" "$STAGE/$APP_NAME.app"
  ln -s /Applications "$STAGE/Applications"
  rm -f "build/$APP_NAME.dmg"
  hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "build/$APP_NAME.dmg" >/dev/null
  rm -rf "$STAGE"
  echo "Disk image: build/$APP_NAME.dmg"
fi

open "$DEST"
