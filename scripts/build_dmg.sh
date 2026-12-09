#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="1.0.0"
APP_NAME="Dewey"
VOL_NAME="Dewey"
BUILD_DIR="$ROOT_DIR/build"
DERIVED_DATA="$BUILD_DIR/DerivedData"
STAGE_DIR="$BUILD_DIR/dmg-stage"
RW_DMG="$BUILD_DIR/${APP_NAME}-rw.dmg"
FINAL_DMG="$BUILD_DIR/${APP_NAME}-${VERSION}.dmg"

echo "==> Detaching any mounted $VOL_NAME volume..."
if [ -d "/Volumes/$VOL_NAME" ]; then
  hdiutil detach "/Volumes/$VOL_NAME" -force >/dev/null 2>&1 || true
fi

echo "==> Generating Xcode project & building Release..."
xcodegen >/dev/null
xcodebuild -scheme "$APP_NAME" -configuration Release -destination 'platform=macOS' -derivedDataPath "$DERIVED_DATA" build >/dev/null

APP_PATH="$DERIVED_DATA/Build/Products/Release/${APP_NAME}.app"
if [ ! -d "$APP_PATH" ]; then
  echo "Error: $APP_PATH not found" >&2
  exit 1
fi

echo "==> Preparing staging directory..."
rm -rf "$STAGE_DIR" "$RW_DMG" "$FINAL_DMG"
mkdir -p "$STAGE_DIR/.background"

cp -R "$APP_PATH" "$STAGE_DIR/"
ln -sfn /Applications "$STAGE_DIR/Applications"

echo "==> Rendering Retina DMG background..."
swift "$ROOT_DIR/scripts/render_dmg_bg.swift" "$STAGE_DIR/.background/background.png"

echo "==> Creating volume icon..."
ICONSET_DIR="$BUILD_DIR/VolumeIcon.iconset"
rm -rf "$ICONSET_DIR"
cp -R "$ROOT_DIR/App/Dewey/Assets.xcassets/AppIcon.appiconset" "$ICONSET_DIR"
rm -f "$ICONSET_DIR/Contents.json"
iconutil -c icns "$ICONSET_DIR" -o "$STAGE_DIR/.VolumeIcon.icns" || true
rm -rf "$ICONSET_DIR"

echo "==> Creating writable DMG..."
hdiutil create -volname "$VOL_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov -format UDRW \
  -fs HFS+ \
  "$RW_DMG" >/dev/null

echo "==> Configuring modern Finder layout..."
MOUNT_OUT=$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")
MOUNT_POINT=$(echo "$MOUNT_OUT" | grep -o '/Volumes/.*' | head -n 1)

if [ -n "$MOUNT_POINT" ]; then
  SetFile -a C "$MOUNT_POINT" 2>/dev/null || true

  if [ -z "${CI:-}" ]; then
    osascript <<EOF
tell application "Finder"
  tell disk "$VOL_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set pathbar visible of container window to false
    set sidebar width of container window to 0
    set bounds of container window to {240, 180, 900, 600}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 128
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.png"
    set position of item "${APP_NAME}.app" of container window to {185, 225}
    set position of item "Applications" of container window to {475, 225}
    close
    open
    update without registering applications
    delay 2
  end tell
end tell
EOF
  fi

  sync
  hdiutil detach "$MOUNT_POINT" >/dev/null
fi

echo "==> Compressing final DMG..."
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$FINAL_DMG" >/dev/null
rm -f "$RW_DMG"

echo "✅ Created modern DMG: $FINAL_DMG"

