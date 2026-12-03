#!/bin/bash
# Builds build/ClaudeRotate.app for Apple silicon and Intel. No Xcode project needed.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=build/ClaudeRotate.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macosx14.0" -o "build/ClaudeRotate-$arch" mac/*.swift
done
lipo -create build/ClaudeRotate-arm64 build/ClaudeRotate-x86_64 -output "$APP/Contents/MacOS/ClaudeRotate"
cp mac/Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"
echo "Built $APP"
