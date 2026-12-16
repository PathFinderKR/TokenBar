#!/bin/bash
# Builds build/TokenBar.app and build/TokenBar.dmg (Apple silicon and Intel).
set -euo pipefail
cd "$(dirname "$0")/.."

rm -rf build
app=build/TokenBar.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/dmg

for arch in arm64 x86_64; do
  xcrun --sdk macosx swiftc -O -swift-version 5 -parse-as-library \
    -target "$arch-apple-macos14.0" Sources/*.swift -o "build/TokenBar-$arch"
done
lipo -create build/TokenBar-arm64 build/TokenBar-x86_64 -output "$app/Contents/MacOS/TokenBar"

# The .icon format keeps the artwork's own colors when macOS uses dark icons.
xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 14.0 --output-format human-readable-text \
  --output-partial-info-plist build/icon.plist
test -f "$app/Contents/Resources/Assets.car"
test -f "$app/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

ditto "$app" build/dmg/TokenBar.app
ln -s /Applications build/dmg/Applications
hdiutil create -quiet -volname TokenBar -srcfolder build/dmg -format UDZO -ov build/TokenBar.dmg
echo "Created build/TokenBar.dmg"
