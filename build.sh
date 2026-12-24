#!/bin/bash
# Builds build/MagicPad.app. Run on a Mac.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --product MagicPad ${DEV_BUILD:+-Xswiftc -DDEV_BUILD}
app=build/MagicPad.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/MagicPad" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
cp assets/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "Built $PWD/$app"
