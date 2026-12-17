#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="${1:-debug}"
swift build -c "$CONFIG" --product Phase1Harness

BIN_PATH="$ROOT_DIR/.build/$CONFIG/Phase1Harness"
APP_DIR="$ROOT_DIR/.build/Phase1Harness.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES"
cp "$BIN_PATH" "$MACOS/Phase1Harness"

# Copy SwiftPM resource bundle if present
BUNDLE_PATH="$ROOT_DIR/.build/$CONFIG/NothingAudioHub_NothingAudioHubCore.bundle"
if [ -d "$BUNDLE_PATH" ]; then
    cp -R "$BUNDLE_PATH" "$RESOURCES/"
    cp -R "$BUNDLE_PATH" "$MACOS/"
fi

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Phase1Harness</string>
    <key>CFBundleIdentifier</key>
    <string>studio.mrsoldz.nothing-audio-hub.phase1</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Nothing Audio Hub Phase 1</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.4</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Nothing Audio Hub connects to your Nothing headphones over Bluetooth RFCOMM to read battery status and control ANC, Transparency, Wear Detect, and Low Latency.</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Nothing Audio Hub uses a Core Audio process tap to apply system-wide parametric EQ to audio played through your Nothing headphones.</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_DIR"
echo "Built and ad-hoc signed: $APP_DIR"
