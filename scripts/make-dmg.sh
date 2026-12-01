#!/bin/bash
# Packages build/AgentCut.app into a drag-to-Applications disk image:
#   build/AgentCut-<version>.dmg
#
# Run ./build.sh first (AGENTCUT_INSTALL=0 skips installing to ~/Applications).
# macOS only: uses hdiutil, tiffutil and (optionally) Finder via osascript for the window layout.
#
# Environment:
#   AGENTCUT_DMG_LAYOUT=0          skip the Finder window layout step (plain window, still works).
#   AGENTCUT_NOTARY_PROFILE=<name> notarize + staple with a stored notarytool profile.
#                                  Needs the app signed with a Developer ID (AGENTCUT_SIGN_ID). Off by default.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="AgentCut"
APP="build/$APP_NAME.app"
[ -d "$APP" ] || { echo "error: $APP not found. Run: AGENTCUT_INSTALL=0 ./build.sh" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
VOL_NAME="$APP_NAME $VERSION"
DMG="build/$APP_NAME-$VERSION.dmg"
STAGE="build/dmg-stage"
RW_DMG="build/$APP_NAME-rw.dmg"

echo "==> Staging $APP_NAME $VERSION"
rm -rf "$STAGE" "$RW_DMG" "$DMG"
mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

BG="$STAGE/.background/background.tiff"
if [ -f Resources/dmg/background@2x.png ]; then
  tiffutil -cathidpicheck Resources/dmg/background.png Resources/dmg/background@2x.png -out "$BG" >/dev/null
else
  cp Resources/dmg/background.png "$STAGE/.background/background.png"
  BG="$STAGE/.background/background.png"
fi
BG_NAME="$(basename "$BG")"

echo "==> Creating read-write image"
SIZE_MB=$(( $(du -sm "$STAGE" | cut -f1) + 20 ))
hdiutil create -quiet -volname "$VOL_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size "${SIZE_MB}m" "$RW_DMG"

# Detach a stale mount with the same name from an earlier failed run.
if [ -d "/Volumes/$VOL_NAME" ]; then hdiutil detach -quiet -force "/Volumes/$VOL_NAME" || true; fi
MOUNT_DIR="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" | awk -F'\t' '/\/Volumes\//{print $NF; exit}')"
[ -n "$MOUNT_DIR" ] || { echo "error: could not mount $RW_DMG" >&2; exit 1; }

if [ "${AGENTCUT_DMG_LAYOUT:-1}" != "0" ]; then
  echo "==> Setting Finder window layout"
  # Icon positions match the arrow in Resources/dmg/background.png (660x400 content).
  # Window is taller than the image so the title bar and Finder's path bar never cover the hint text.
  if ! osascript <<EOF
tell application "Finder"
  tell disk "$(basename "$MOUNT_DIR")"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 570}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    set background picture of opts to file ".background:$BG_NAME"
    set position of item "$APP_NAME.app" of container window to {180, 180}
    set position of item "Applications" of container window to {480, 180}
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF
  then
    echo "warning: Finder layout failed; the DMG still works with a default window" >&2
  fi
  sync
fi

if [ -f Resources/AppIcon.png ] && [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
  cp "$APP/Contents/Resources/AppIcon.icns" "$MOUNT_DIR/.VolumeIcon.icns"
  SetFile -a C "$MOUNT_DIR" 2>/dev/null || true
fi

chmod -Rf go-w "$MOUNT_DIR" || true
hdiutil detach -quiet "$MOUNT_DIR" || hdiutil detach -quiet -force "$MOUNT_DIR"

echo "==> Compressing $DMG"
hdiutil convert -quiet "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -rf "$RW_DMG" "$STAGE"

SIGN_ID="${AGENTCUT_SIGN_ID:-}"
if [ -n "$SIGN_ID" ] && [ "$SIGN_ID" != "-" ]; then
  echo "==> Signing DMG with $SIGN_ID"
  codesign --force --sign "$SIGN_ID" "$DMG"
fi

if [ -n "${AGENTCUT_NOTARY_PROFILE:-}" ]; then
  echo "==> Notarizing (profile: $AGENTCUT_NOTARY_PROFILE)"
  xcrun notarytool submit "$DMG" --keychain-profile "$AGENTCUT_NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi

hdiutil verify -quiet "$DMG"
( cd build && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" )
echo "==> Done: $DMG"
cat "$DMG.sha256"
