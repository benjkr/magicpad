#!/bin/bash
# Builds build/MagicPad.app. Run on a Mac.
#
# This calls the compiler directly instead of through `swift build`. That would process Apple's
# frameworks again for every new copy of the source, which takes a minute or two. The compiler itself
# remembers them, so only the first build on a Mac is slow.
set -euo pipefail
cd "$(dirname "$0")"

app=build/MagicPad.app
objects=$PWD/build/objects
sources=$PWD/Sources
rm -rf "$objects"
mkdir -p "$objects/core" "$objects/app"

system=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
compile=(swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx$system")

# The updater follows its progress by what is printed here, so keep these texts the same.
cd "$objects/core"
"${compile[@]}" -c -wmo -parse-as-library -module-name MagicPadCore \
    -emit-module -emit-module-path "$objects/MagicPadCore.swiftmodule" "$sources"/MagicPadCore/*.swift
echo "Compiling MagicPadCore is done"
cd "$objects/app"
"${compile[@]}" -c -enable-batch-mode -j "$(sysctl -n hw.ncpu)" -module-name MagicPad -I "$objects" \
    ${DEV_BUILD:+-DDEV_BUILD} "$sources"/MagicPad/*.swift
echo "Compiling MagicPad is done"
cd "$sources/.."

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
"${compile[@]}" -o "$app/Contents/MacOS/MagicPad" "$objects"/core/*.o "$objects"/app/*.o
cp Info.plist "$app/Contents/"
cp assets/AppIcon.icns "$app/Contents/Resources/"
# Without a certificate, macOS would take every build for another app, and forget after each update what the user has
# allowed. So this says that it is the one with this identifier.
codesign --force --sign - -r="designated => identifier \"$(plutil -extract CFBundleIdentifier raw Info.plist)\"" "$app"
echo "Built $PWD/$app"
