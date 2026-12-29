#!/bin/bash
# Builds both downloads into dist/. Raise the version in scripts/build.sh and android/app/build.gradle.kts first; the page shows one for both.
set -euo pipefail
cd "$(dirname "$0")/.."
# This Mac's own key. Signed with any other one, updates can't install over the app people already have.
KEY=857463b3a405e8c4433305e5d88d735fbb9acb5a50b8f78167f05f268377f651
V=$(sed -n 's/.*CFBundleShortVersionString<\/key><string>\([^<]*\).*/\1/p' scripts/build.sh)
grep -q "versionName = \"$V\"" android/app/build.gradle.kts || { echo "The versions don't match."; exit 1; }
rm -rf dist; mkdir dist
scripts/build.sh; scripts/apk.sh
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
"$(ls -d "$SDK"/build-tools/* | tail -1)/apksigner" verify --print-certs build/Silt.apk | grep -q "$KEY" || { echo "The Android app is signed with a different key."; exit 1; }
cp build/Silt.apk dist/Silt-android.apk
STAGE=$(mktemp -d); trap 'rm -rf "$STAGE"' EXIT
ditto build/Silt.app "$STAGE/Silt.app"; ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname Silt -srcfolder "$STAGE" -format UDZO dist/Silt-mac.dmg
echo "Silt $V:"; ls -lh dist
