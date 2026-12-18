#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="$ROOT_DIR/dist/TrueMac.app"
VOL_NAME="True Mac"
DMG_OUT="$ROOT_DIR/dist/TrueMac-v1.0.0-macOS.dmg"
RW_DMG="$ROOT_DIR/dist/.TrueMac-rw.dmg"
STAGE_DIR="$ROOT_DIR/dist/.dmg-stage"

if [ ! -d "$APP_PATH" ]; then
    echo "❌ Missing $APP_PATH. Run ./scripts/build-app.sh first."
    exit 1
fi

echo "💿 Staging DMG contents with Applications shortcut..."
rm -rf "$STAGE_DIR" "$RW_DMG" "$DMG_OUT"
mkdir -p "$STAGE_DIR"
cp -R "$APP_PATH" "$STAGE_DIR/TrueMac.app"
ln -s /Applications "$STAGE_DIR/Applications"

echo "💿 Creating writable DMG..."
hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGE_DIR" -ov -format UDRW "$RW_DMG" >/dev/null

ATTACH_OUT=$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")
MOUNT_POINT=$(echo "$ATTACH_OUT" | awk '/\/Volumes\// { idx=index($0, "/Volumes/"); print substr($0, idx); exit }')
DEVICE=$(echo "$ATTACH_OUT" | awk 'NR==1 { print $1 }')

if [ -n "$MOUNT_POINT" ]; then
    echo "🎨 Arranging DMG Finder window ($MOUNT_POINT)..."
    osascript <<APPLESCRIPT || true
tell application "Finder"
    tell disk "$VOL_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {240, 200, 800, 540}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 104
        set text size of opts to 13
        set position of item "TrueMac.app" of container window to {155, 165}
        set position of item "Applications" of container window to {405, 165}
        close
        open
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT
    sync
    hdiutil detach "$DEVICE" -quiet || hdiutil detach "$DEVICE" -force -quiet || true
fi

echo "📦 Compressing final read-only DMG..."
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$DMG_OUT" >/dev/null
rm -rf "$STAGE_DIR" "$RW_DMG"

echo "✅ DMG created: $DMG_OUT"
ls -lh "$DMG_OUT"
