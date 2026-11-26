#!/bin/sh
# Builds the SwiftUI app and wraps it into build/PXCPlay.app (ad-hoc signed, for this Mac).
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product PXCPlayApp

APP=build/PXCPlay.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/PXCPlayApp "$APP/Contents/MacOS/PXCPlay"
cp Resources/AppIcon.icns "$APP/Contents/Resources/" # regenerate with: swift scripts/make-icon.swift

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>PXCPlay</string>
    <key>CFBundleDisplayName</key><string>PXCPlay</string>
    <key>CFBundleIdentifier</key><string>local.pxcplay.PXCPlay</string>
    <key>CFBundleExecutable</key><string>PXCPlay</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.1</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>27.2</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>PXCPlay finds your PlayStation on the local network and streams from it.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "built $APP"
