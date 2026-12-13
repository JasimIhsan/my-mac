#!/bin/zsh
# Builds My Mac (Release) and installs it in /Applications.
#   scripts/install.sh          build and install
# To make a disk image for other Macs, use scripts/build-release.sh.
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
  MARKETING_VERSION="$(scripts/version.sh)" CURRENT_PROJECT_VERSION="$(scripts/version.sh --build)" \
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

open "$DEST"
