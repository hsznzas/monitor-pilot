#!/bin/zsh
# Builds Monitor Pilot.app without Xcode.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/MonitorPilot.app
VERSION=$(tr -d ' \n' < VERSION)
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
swiftc -O -target arm64-apple-macos14.0 -parse-as-library Sources/*.swift -o build/mp-arm64
swiftc -O -target x86_64-apple-macos14.0 -parse-as-library Sources/*.swift -o build/mp-x86_64
lipo -create build/mp-arm64 build/mp-x86_64 -output "$APP/Contents/MacOS/MonitorPilot"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Monitor Pilot</string>
  <key>CFBundleIdentifier</key><string>com.hassan.monitorpilot</string>
  <key>CFBundleExecutable</key><string>MonitorPilot</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSLocationUsageDescription</key><string>Warmth uses your location to know when the sun rises and sets.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Warmth uses your location to know when the sun rises and sets.</string>
  <key>NSAppleEventsUsageDescription</key><string>Warmth can switch macOS to the dark theme at sunset and back at sunrise.</string>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>Monitor Pilot link</string>
    <key>CFBundleURLSchemes</key><array><string>monitorpilot</string></array>
  </dict></array>
</dict></plist>
EOF
codesign --force --sign - "$APP"
echo "Built $APP ($VERSION, build $BUILD)"
