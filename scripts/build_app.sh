#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="${1:-release}"
swift build -c "$CONFIG" --product NothingAudioHubApp

BIN_PATH="$ROOT_DIR/.build/$CONFIG/NothingAudioHubApp"
APP_DIR="$ROOT_DIR/.build/Nothing Audio Hub.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
ICONSET_DIR="$ROOT_DIR/.build/AppIcon.iconset"

rm -rf "$APP_DIR" "$ICONSET_DIR"
mkdir -p "$MACOS" "$RESOURCES"
cp "$BIN_PATH" "$MACOS/NothingAudioHubApp"

# Generate native macOS AppIcon.icns from the shared MRSOLDZ.STUDIO vector renderer
"$BIN_PATH" --generate-icon "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES/AppIcon.icns"
rm -rf "$ICONSET_DIR"

# Copy acoustic_profiles.json cleanly into Contents/Resources (strictly codesign-compliant)
cp "$ROOT_DIR/Sources/NothingAudioHubCore/Resources/acoustic_profiles.json" "$RESOURCES/acoustic_profiles.json"
BUNDLE_PATH="$ROOT_DIR/.build/$CONFIG/NothingAudioHub_NothingAudioHubCore.bundle"
if [ -d "$BUNDLE_PATH" ]; then
    cp -R "$BUNDLE_PATH" "$RESOURCES/"
fi

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Nothing Audio Hub</string>
    <key>CFBundleExecutable</key>
    <string>NothingAudioHubApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>studio.mrsoldz.nothing-audio-hub</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Nothing Audio Hub</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.4</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>MRSOLDZ.STUDIO — Independent Community Project</string>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Nothing Audio Hub connects to your Nothing headphones over Bluetooth RFCOMM to read battery level and control ANC, Transparency, Wear Detect, and Low Latency.</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Nothing Audio Hub uses a Core Audio process tap to apply clip-free 8-band parametric EQ to system audio played through your Nothing headphones.</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
echo "Built and ad-hoc signed: $APP_DIR"
