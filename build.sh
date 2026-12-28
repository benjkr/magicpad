#!/bin/bash
# Builds build/MagicPad.app for this Mac. Run on a Mac. With ARCHS="arm64 x86_64" in front, it runs on all Macs.
#
# This calls the compiler directly instead of through `swift build`. That would process Apple's
# frameworks again for every new copy of the source, which takes a minute or two. The compiler itself
# remembers them, so only the first build on a Mac is slow.
set -euo pipefail
cd "$(dirname "$0")"

app=build/MagicPad.app
sources=$PWD/Sources
system=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
rm -rf build/objects "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
name=$(plutil -extract CFBundleIdentifier raw Info.plist)
programs=()
helpers=()

for arch in ${ARCHS:-$(uname -m)}; do
    objects=$PWD/build/objects/$arch
    mkdir -p "$objects/core" "$objects/app"
    compile=(swiftc -O -swift-version 5 -target "$arch-apple-macosx$system")
    cd "$objects/core"
    "${compile[@]}" -c -wmo -parse-as-library -module-name MagicPadCore \
        -emit-module -emit-module-path "$objects/MagicPadCore.swiftmodule" "$sources"/MagicPadCore/*.swift
    cd "$objects/app"
    "${compile[@]}" -c -enable-batch-mode -j "$(sysctl -n hw.ncpu)" -module-name MagicPad -I "$objects" \
        ${DEV_BUILD:+-DDEV_BUILD} "$sources"/MagicPad/*.swift
    cd "$sources/.."
    # The installer and the settings are inside the program, where nobody can change them: see Sealed.swift.
    "${compile[@]}" -o "$objects/MagicPad" "$objects"/core/*.o "$objects"/app/*.o \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __installer -Xlinker assets/install.sh \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __settings -Xlinker Info.plist
    programs+=("$objects/MagicPad")
    "${compile[@]}" -module-name MagicPadPictures -o "$objects/MagicPadPictures" "$sources"/MagicPadPictures/main.swift
    helpers+=("$objects/MagicPadPictures")
done

lipo -create -output "$app/Contents/MacOS/MagicPad" "${programs[@]}"
lipo -create -output "$app/Contents/Helpers/MagicPadPictures" "${helpers[@]}"
cp Info.plist "$app/Contents/"
cp assets/AppIcon.icns "$app/Contents/Resources/"
# With another name than MagicPad, so that it has none of its permissions.
codesign --force --sign - --options runtime --identifier "$name.pictures" "$app/Contents/Helpers/MagicPadPictures"
# Without a certificate, macOS would take every build for another app, and forget each time what the user has allowed.
# So this says that it is the one with this identifier. A release gets a certificate instead, see release/release.py.
# With the hardened runtime, no other program can load its own code into MagicPad or look into its memory, and so use what the
# user has allowed.
codesign --force --sign - --options runtime -r="designated => identifier \"$name\"" "$app"
echo "Built $PWD/$app"
