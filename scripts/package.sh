#!/bin/bash
# Builds a Release copy of Mac Battery Guardian and packages it as a standalone
# .app, a .zip and a .dmg in ./dist.
#
# Usage:
#   scripts/package.sh                      # ad-hoc signed (runs on this Mac)
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/package.sh
#                                           # signed for distribution (then notarize, see README)
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)
BUILD="$ROOT/build"
DIST="$ROOT/dist"
APP_NAME="MacBatteryGuardian"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

echo "▸ Building Release…"
xcodebuild \
  -project "$APP_NAME.xcodeproj" \
  -scheme "$APP_NAME" \
  -configuration Release \
  -derivedDataPath "$BUILD/DerivedData" \
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  clean build | grep -E "error:|warning: |BUILD" || true

APP="$BUILD/DerivedData/Build/Products/Release/$APP_NAME.app"
[[ -d "$APP" ]] || { echo "Build failed: $APP not found" >&2; exit 1; }

rm -rf "$DIST"
mkdir -p "$DIST"
ditto "$APP" "$DIST/$APP_NAME.app"

echo "▸ Verifying signature…"
codesign --verify --deep --strict --verbose=1 "$DIST/$APP_NAME.app"

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$DIST/$APP_NAME.app/Contents/Info.plist")

echo "▸ Creating zip…"
ditto -c -k --keepParent "$DIST/$APP_NAME.app" "$DIST/$APP_NAME-$VERSION.zip"

echo "▸ Creating dmg…"
STAGING=$(mktemp -d)
ditto "$DIST/$APP_NAME.app" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -quiet -volname "Mac Battery Guardian" -srcfolder "$STAGING" -ov -format UDZO "$DIST/$APP_NAME-$VERSION.dmg"
rm -rf "$STAGING"

echo
echo "Done:"
du -sh "$DIST"/* | sed 's|'"$ROOT"'/||'
echo
echo "Install: drag $APP_NAME.app into /Applications and open it once."
