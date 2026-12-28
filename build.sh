#!/bin/bash
# Builds "Camera Control Desk.app" in this folder. Needs Apple's Command Line Tools
# (install with: xcode-select --install). Xcode itself isn't required.
set -euo pipefail
cd "$(dirname "$0")"

APP="Camera Control Desk.app"
EXE="CameraControlDesk"
MIN_MACOS="13.0"

if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "The Swift compiler wasn't found. Install Apple's Command Line Tools with:"
    echo "    xcode-select --install"
    exit 1
fi

rm -rf build "$APP"

# Put the app together and sign it in a temporary folder. In a folder that iCloud
# syncs (such as Documents), macOS adds Finder attributes to .app folders, and
# codesign refuses to sign those.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p build "$STAGE/$APP/Contents/MacOS" "$STAGE/$APP/Contents/Resources"

# Build for both Apple Silicon and Intel Macs, then join them.
for ARCH in arm64 x86_64; do
    xcrun -sdk macosx swiftc -O -swift-version 5 \
        -target "${ARCH}-apple-macos${MIN_MACOS}" \
        -import-objc-header Sources/NDITypes.h \
        -o "build/${EXE}-${ARCH}" Sources/*.swift
done
lipo -create -output "$STAGE/$APP/Contents/MacOS/$EXE" "build/${EXE}-arm64" "build/${EXE}-x86_64"

cp Info.plist "$STAGE/$APP/Contents/Info.plist"
iconutil -c icns AppIcon.iconset -o "$STAGE/$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature so macOS will run it on this Mac.
codesign --force --sign - "$STAGE/$APP"
ditto "$STAGE/$APP" "$APP"

echo "Built $(pwd)/$APP"
