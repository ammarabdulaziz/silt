#!/bin/bash
# Builds Resources/phone.jar, the part of Silt that runs on an Android phone. Only needed after changing phone/Helper.java.
# Needs Java and the Android SDK. The result is kept in git, so building Silt itself needs neither.
set -euo pipefail
cd "$(dirname "$0")/.."
SDK=${ANDROID_HOME:-$HOME/Library/Android/sdk}
LIB=$(ls -d "$SDK"/platforms/android-*/android.jar | sort -V | head -1); TOOLS=$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)
rm -rf build/helper; mkdir -p build/helper Resources
javac -nowarn --release 11 -cp "$LIB" -d build/helper phone/Helper.java
"$TOOLS/d8" --release --min-api 30 --lib "$LIB" --output Resources/phone.jar $(find build/helper -name '*.class')
ls -l Resources/phone.jar
