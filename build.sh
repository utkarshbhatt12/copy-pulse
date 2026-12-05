#!/usr/bin/env bash
# Builds CopyPulse.app for macOS.
# Usage:
#   ./build.sh                 Build for the current Mac architecture
#   ./build.sh --universal     Build a universal (arm64 + x86_64) app bundle
#   ./build.sh --install       Build, install to ~/Applications, and load LaunchAgent
#   ./build.sh --uninstall     Unload LaunchAgent and remove the installed app
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/CopyPulse.app"
DEST="$HOME/Applications/CopyPulse.app"
LABEL="com.utkarsh.copypulse"
AGENT_PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
MIN_MACOS="13.0"

UNIVERSAL=false
INSTALL=false
UNINSTALL=false

for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=true ;;
    --install)   INSTALL=true ;;
    --uninstall) UNINSTALL=true ;;
    -h|--help)
      sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Run ./build.sh --help for usage." >&2
      exit 1
      ;;
  esac
done

if [[ "$UNINSTALL" == true ]]; then
  launchctl bootout "gui/$(id -u)" "$AGENT_PLIST" >/dev/null 2>&1 || true
  rm -f "$AGENT_PLIST"
  rm -rf "$DEST"
  echo "Uninstalled CopyPulse."
  exit 0
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Error: swiftc not found. Install Xcode Command Line Tools with: xcode-select --install" >&2
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

if [[ "$UNIVERSAL" == true ]]; then
  BIN_ARM64="$BUILD_DIR/CopyPulse-arm64"
  BIN_X86="$BUILD_DIR/CopyPulse-x86_64"
  swiftc -O -swift-version 5 -target "arm64-apple-macosx$MIN_MACOS" "$ROOT/Sources/main.swift" -o "$BIN_ARM64"
  swiftc -O -swift-version 5 -target "x86_64-apple-macosx$MIN_MACOS" "$ROOT/Sources/main.swift" -o "$BIN_X86"
  lipo -create -output "$APP/Contents/MacOS/CopyPulse" "$BIN_ARM64" "$BIN_X86"
  rm -f "$BIN_ARM64" "$BIN_X86"
else
  ARCH="$(uname -m)"
  swiftc \
    -O \
    -swift-version 5 \
    -target "${ARCH}-apple-macosx${MIN_MACOS}" \
    "$ROOT/Sources/main.swift" \
    -o "$APP/Contents/MacOS/CopyPulse"
fi

cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1

echo "Built $APP"

if [[ "$INSTALL" != true ]]; then
  echo "Run with --install to install to ~/Applications and start at login."
  exit 0
fi

mkdir -p "$HOME/Applications"
rm -rf "$DEST"
cp -R "$APP" "$DEST"

mkdir -p "$HOME/Library/LaunchAgents"
cat > "$AGENT_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$LABEL</string>
	<key>ProgramArguments</key>
	<array>
		<string>$DEST/Contents/MacOS/CopyPulse</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>ProcessType</key>
	<string>Interactive</string>
	<key>LimitLoadToSessionType</key>
	<string>Aqua</string>
	<key>StandardErrorPath</key>
	<string>$HOME/Library/Logs/CopyPulse.log</string>
	<key>StandardOutPath</key>
	<string>$HOME/Library/Logs/CopyPulse.log</string>
</dict>
</plist>
PLIST

launchctl bootout "gui/$(id -u)" "$AGENT_PLIST" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST"

echo "Installed $DEST"
echo "LaunchAgent loaded: $AGENT_PLIST"
