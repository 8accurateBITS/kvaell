#!/bin/bash
# Builds an unsigned, sideloadable Kväll.ipa (sign it with AltStore,
# SideStore or Sideloadly). Usage: scripts/build-ipa.sh [version]
set -euo pipefail

VERSION="${1:-$(date +%Y.%m.%d)-$(git rev-parse --short HEAD 2>/dev/null || echo local)}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build-ios"
APP_DIR="$BUILD_DIR/Payload/Kvaell.app"
DIST_DIR="$ROOT/dist"
IPA_PATH="$DIST_DIR/Kvaell-$VERSION.ipa"

rm -rf "$BUILD_DIR"
mkdir -p "$APP_DIR" "$DIST_DIR"

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "Compiling for iOS (arm64)..."
swiftc -O -sdk "$SDK_PATH" -target arm64-apple-ios16.0 \
    -framework UIKit -framework WebKit -framework UserNotifications \
    "$ROOT/ios/main.swift" -o "$APP_DIR/Kvaell"
chmod +x "$APP_DIR/Kvaell"

cp "$ROOT/index.html" "$APP_DIR/index.html"
BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
sed -e "s/__VERSION__/$VERSION/g" -e "s/__BUILD_DATE__/$BUILD_DATE/g" \
    "$ROOT/ios/Info.plist" > "$APP_DIR/Info.plist"

echo "Rendering app icon from the website favicon..."
swift "$ROOT/ios/make-icon.swift" "$APP_DIR"

# Ad-hoc signature; sideloading tools re-sign with your own certificate.
codesign --force --sign - "$APP_DIR" || true

echo "Creating $IPA_PATH..."
rm -f "$IPA_PATH"
(cd "$BUILD_DIR" && zip -qr "$IPA_PATH" Payload)

shasum -a 256 "$IPA_PATH"
echo "Done: $IPA_PATH"
