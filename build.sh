#!/bin/bash
# Builds AgentCut.app, installs it to ~/Applications and prints the MCP setup.
# Requires macOS 15+ and Xcode or the Command Line Tools (xcode-select --install).
#
# Environment:
#   AGENTCUT_ARCHS=universal   build arm64 + x86_64 (needs full Xcode). Default: this Mac's arch.
#   AGENTCUT_INSTALL=0         only assemble build/AgentCut.app, do not install or quit the running app.
#   AGENTCUT_VERSION=0.1.1     stamp this version into the bundle (CFBundleShortVersionString).
#   AGENTCUT_SIGN_ID=<name>    codesign identity (see below).
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="AgentCut"
DEST="$HOME/Applications"
INSTALL="${AGENTCUT_INSTALL:-1}"

ARCH_FLAGS=()
case "${AGENTCUT_ARCHS:-}" in
  ""|native) ARCH_FLAGS=(--arch "$(uname -m)") ;;
  universal) ARCH_FLAGS=(--arch arm64 --arch x86_64) ;;
  *)         for a in ${AGENTCUT_ARCHS}; do ARCH_FLAGS+=(--arch "$a"); done ;;
esac

echo "==> Building (${ARCH_FLAGS[*]}, release)"
swift build -c release "${ARCH_FLAGS[@]}"
BIN="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

echo "==> Assembling $APP_NAME.app"
APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/AgentCut" "$APP/Contents/MacOS/AgentCut"
if [ -f "$BIN/agentcut-mcp" ]; then MCP_BIN="$BIN/agentcut-mcp"; else MCP_BIN="$BIN/AgentCutMCP"; fi
cp "$MCP_BIN" "$APP/Contents/MacOS/agentcut-mcp"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp CHANGELOG.md "$APP/Contents/Resources/CHANGELOG.md"   # shown in Updates
if [ -n "${AGENTCUT_VERSION:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $AGENTCUT_VERSION" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${AGENTCUT_BUILD_NUMBER:-$AGENTCUT_VERSION}" "$APP/Contents/Info.plist"
fi

if [ -f Resources/AppIcon.png ]; then
  ICONSET="build/AppIcon.iconset"
  rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

# Signing: a stable identity keeps macOS permissions across rebuilds.
# Set AGENTCUT_SIGN_ID to a certificate name (see: security find-identity -v -p codesigning).
SIGN_ID="${AGENTCUT_SIGN_ID:-}"
if [ -z "$SIGN_ID" ] && security find-identity -p codesigning 2>/dev/null | grep -q "AgentCut Local Signing"; then
  SIGN_ID="AgentCut Local Signing"   # created by create-signing-identity.command; keeps permissions across rebuilds
fi
SIGN_ID="${SIGN_ID:--}"
echo "==> Signing with identity: $SIGN_ID"
codesign --force --sign "$SIGN_ID" "$APP/Contents/MacOS/agentcut-mcp"
codesign --force --sign "$SIGN_ID" --identifier com.amiros.agentcut "$APP"
codesign --verify --deep --strict "$APP"

if [ "$INSTALL" = "0" ]; then
  echo "==> Built $APP (not installed)"
  exit 0
fi

echo "==> Installing to $DEST"
mkdir -p "$DEST"
pkill -x "$APP_NAME" 2>/dev/null || true
pkill -x StepReel 2>/dev/null || true  # quit the app under its old name
rm -rf "$DEST/$APP_NAME.app"
cp -R "$APP" "$DEST/"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/$APP_NAME.app" || true

MCP="$DEST/$APP_NAME.app/Contents/MacOS/agentcut-mcp"
cat <<EOF

Done: $DEST/$APP_NAME.app

Next:
  1. open "$DEST/$APP_NAME.app"
  2. Grant Screen Recording and Accessibility when asked (System Settings > Privacy & Security),
     then quit and reopen AgentCut once.
  3. Connect Claude:
       Claude Code:     claude mcp add agentcut -s user -- "$MCP"
       Claude Desktop:  add to ~/Library/Application Support/Claude/claude_desktop_config.json
                        "agentcut": { "command": "$MCP" }

Note: with ad-hoc signing (no AGENTCUT_SIGN_ID) macOS may ask for permissions again after each rebuild.
EOF
