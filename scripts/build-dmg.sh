#!/bin/bash
# Builds a universal (Apple Silicon + Intel) Kväll.app and packages it as a .dmg.
# Usage: scripts/build-dmg.sh [version]
set -euo pipefail

VERSION="${1:-$(date +%Y.%m.%d)-$(git rev-parse --short HEAD 2>/dev/null || echo local)}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/Kvaell.app"
DIST_DIR="$ROOT/dist"
DMG_PATH="$DIST_DIR/Kvaell-$VERSION.dmg"

rm -rf "$BUILD_DIR" "$DIST_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$DIST_DIR"

echo "Compiling universal binary..."
swiftc -O -target arm64-apple-macos13.0 \
    -framework Cocoa -framework WebKit -framework UserNotifications \
    "$ROOT/macos/main.swift" -o "$BUILD_DIR/Kvaell-arm64"
swiftc -O -target x86_64-apple-macos13.0 \
    -framework Cocoa -framework WebKit -framework UserNotifications \
    "$ROOT/macos/main.swift" -o "$BUILD_DIR/Kvaell-x86_64"
lipo -create "$BUILD_DIR/Kvaell-arm64" "$BUILD_DIR/Kvaell-x86_64" \
    -output "$APP_DIR/Contents/MacOS/Kvaell"
chmod +x "$APP_DIR/Contents/MacOS/Kvaell"

cp "$ROOT/index.html" "$APP_DIR/Contents/Resources/index.html"

echo "Rendering app icon from the website favicon..."
swift "$ROOT/macos/make-icon.swift" "$BUILD_DIR/AppIcon.iconset"
iconutil -c icns "$BUILD_DIR/AppIcon.iconset" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
sed -e "s/__VERSION__/$VERSION/g" -e "s/__BUILD_DATE__/$BUILD_DATE/g" \
    "$ROOT/macos/Info.plist" > "$APP_DIR/Contents/Info.plist"

# Ad-hoc signature so the app can run on Apple Silicon. The app is not
# notarized, so macOS will ask users to confirm the first launch.
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "Creating $DMG_PATH..."
STAGING="$BUILD_DIR/dmg-staging"
mkdir -p "$STAGING"
cp -R "$APP_DIR" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "Kvaell" -srcfolder "$STAGING" -ov -format UDZO "$DMG_PATH"

shasum -a 256 "$DMG_PATH"
echo "Done: $DMG_PATH"
