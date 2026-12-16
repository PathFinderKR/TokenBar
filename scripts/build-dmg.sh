#!/bin/bash
# Builds build/TokenBar.app and build/TokenBar.dmg (Apple silicon and Intel).
set -euo pipefail
cd "$(dirname "$0")/.."

rm -rf build
app=build/TokenBar.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset build/dmg

for arch in arm64 x86_64; do
  xcrun --sdk macosx swiftc -O -swift-version 5 -parse-as-library \
    -target "$arch-apple-macos14.0" Sources/*.swift -o "build/TokenBar-$arch"
done
lipo -create build/TokenBar-arm64 build/TokenBar-x86_64 -output "$app/Contents/MacOS/TokenBar"

for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out "build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

ditto "$app" build/dmg/TokenBar.app
ln -s /Applications build/dmg/Applications
hdiutil create -quiet -volname TokenBar -srcfolder build/dmg -format UDZO -ov build/TokenBar.dmg
echo "Created build/TokenBar.dmg"
