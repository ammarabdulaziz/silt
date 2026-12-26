#!/bin/bash
# Builds the Android app into build/Silt.apk. "test" runs its checks, "install" puts it on the connected phone.
set -euo pipefail
cd "$(dirname "$0")/.."
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
if [ "${1:-}" = test ]; then cd android; exec ./gradlew -q --console=plain :app:testDebugUnitTest; fi
(cd android && ./gradlew -q --console=plain :app:assembleRelease)
mkdir -p build; cp android/app/build/outputs/apk/release/app-release.apk build/Silt.apk; ls -lh build/Silt.apk
# Only for the main user: without --user, adb also installs into Samsung's Dual Messenger, which shows up as a second Silt.
if [ "${1:-}" = install ]; then adb ${2:+-s "$2"} install -r --user 0 build/Silt.apk; fi
