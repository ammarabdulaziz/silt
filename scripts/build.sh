#!/bin/bash
# Builds build/Silt.app. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/core.sh
APP=build/Silt.app; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/Silt.iconset
$SWIFT -parse-as-library -I build -L build -lSiltCore Sources/Silt/*.swift -o "$APP/Contents/MacOS/Silt" & A=$!
(swiftc scripts/icon.swift -o build/icon && build/icon build/Silt.iconset && iconutil -c icns build/Silt.iconset -o "$APP/Contents/Resources/Silt.icns") & B=$!
wait $A; wait $B
# The part that runs on a phone. scripts/helper.sh makes it.
cp Resources/phone.jar "$APP/Contents/Resources/phone.jar"
cp -R Resources/fonts "$APP/Contents/Resources/fonts"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.silt.app</string>
<key>CFBundleName</key><string>Silt</string>
<key>CFBundleExecutable</key><string>Silt</string>
<key>CFBundleIconFile</key><string>Silt</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.4</string>
<key>CFBundleVersion</key><string>6</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSDesktopFolderUsageDescription</key><string>Silt measures what is here so it can show you what takes space.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Silt measures what is here so it can show you what takes space.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Silt measures what is here so it can show you what takes space.</string>
</dict></plist>
P
codesign --force --sign - "$APP"
echo "Built $APP"
