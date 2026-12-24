# Compiles the engine into build/. Sourced by the other scripts.
mkdir -p build
# The macOS 27 SDK needs a SwiftUI plugin that only ships with Xcode, so use the 26 one when it is there.
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
[ -d "$SDK" ] || SDK=$(xcrun --show-sdk-path)
SWIFT="swiftc -sdk $SDK -O -swift-version 5 -target arm64-apple-macosx26.0"
$SWIFT -whole-module-optimization -parse-as-library -emit-library -static -emit-module -module-name SiltCore -emit-module-path build/SiltCore.swiftmodule Sources/SiltCore/*.swift -o build/libSiltCore.a
