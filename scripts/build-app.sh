#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build/release"
APP_DIR="$ROOT_DIR/dist/TrueMac.app"

echo "🔨 Building TrueMac & truemac-smc-helper (release)..."
cd "$ROOT_DIR"
swift build -c release

echo "📦 Packaging $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BUILD_DIR/TrueMac" "$APP_DIR/Contents/MacOS/TrueMac"
cp "$BUILD_DIR/truemac-smc-helper" "$APP_DIR/Contents/MacOS/truemac-smc-helper"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
if [ -f "$ROOT_DIR/Resources/donate-qr.jpg" ]; then
    cp "$ROOT_DIR/Resources/donate-qr.jpg" "$APP_DIR/Contents/Resources/donate-qr.jpg"
fi

chmod +x "$APP_DIR/Contents/MacOS/TrueMac" "$APP_DIR/Contents/MacOS/truemac-smc-helper"

SIGN_KC="$HOME/.truemac-signing/truemac-signing.keychain-db"
SIGN_ID="TrueMac Local Signing"
if [ -f "$SIGN_KC" ] && security unlock-keychain -p truemac "$SIGN_KC" 2>/dev/null \
   && security find-identity -p codesigning "$SIGN_KC" | grep -q "$SIGN_ID"; then
    # Stable self-signed identity => designated requirement no longer depends on the CDHash,
    # so the Accessibility (TCC) grant survives every rebuild.
    echo "🔏 Signing TrueMac.app with stable local identity \"$SIGN_ID\"..."
    codesign --force --deep --sign "$SIGN_ID" --keychain "$SIGN_KC" "$APP_DIR"
else
    echo "🔏 Ad-hoc signing TrueMac.app (Accessibility must be re-granted after each rebuild)..."
    codesign --force --deep --sign - "$APP_DIR"
fi

touch "$APP_DIR"
echo "✅ Done! App bundle created at: $APP_DIR"
