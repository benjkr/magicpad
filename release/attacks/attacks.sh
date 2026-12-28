#!/bin/bash
# attacks.sh <MagicPad.app> [release]: tries to get what the user has allowed MagicPad. Runs on the test Mac, in the folder with the source that
# the app was built from. All attacks have to fail. Nothing appears on the screen. release.py runs this for every release, before it is published.
#
# Some need an app that is allowed to use Accessibility and Screen Recording. macOS goes by the name of apps without a certificate, so
# these call themselves like the copy `win`, which was allowed that once (AGENTS.md).
set -uo pipefail
app=$(cd "$1" && pwd) kind=${2:-} here=$(cd "$(dirname "$0")" && pwd) allowed=local.magicpad.win
source=$here/../../Sources
room=$(mktemp -d) && room=$(cd "$room" && pwd -P) || exit 1
register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
trap '"$register" -u "$room/Stand.app" 2>/dev/null; rm -rf "$room"' EXIT
cd "$room"
exec 3> said
ok() { echo "ok    $1" >&3; }
bad() { echo "FAIL  $1" >&3; }
# expect <what has to be true> <command...>
expect() { local what=$1; shift; if "$@" >/dev/null 2>&1; then ok "$what"; else bad "$what"; fi; }
refuse() { local what=$1; shift; if "$@" >/dev/null 2>&1; then bad "$what"; else ok "$what"; fi; }

# limit <seconds> <command...>
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

# What the attacks need, all at the same time.
stand=$room/Stand.app/Contents
mkdir -p "$stand/MacOS" "$stand/Helpers" "$stand/Resources"
echo 'echo sealed' > installer
# Only in the app: a folder with such a file counts as an app itself, and macOS then keeps others from writing there.
plutil -create xml1 "$stand/Info.plist"
for pair in CFBundleExecutable=Stand CFBundleIdentifier=$allowed CFBundlePackageType=APPL CFBundleShortVersionString=1.0; do
    plutil -insert "${pair%%=*}" -string "${pair#*=}" "$stand/Info.plist"
done
plutil -insert LSUIElement -bool true "$stand/Info.plist"
swiftc -o foreign "$here/foreign.swift" & jobs=($!)
swiftc -swift-version 5 -D DEV_BUILD -o "$stand/MacOS/Stand" "$here/main.swift" "$source"/MagicPad/{Program,Helper,Pictures,Sealed}.swift \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __installer -Xlinker installer \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __settings -Xlinker "$stand/Info.plist" & jobs+=($!)
mkdir shut && cp "$source/MagicPadPictures/main.swift" "$here/breakout.swift" shut/
swiftc -swift-version 5 -D ATTACK -o breakout shut/*.swift & jobs+=($!)
echo '#include <stdio.h>
#include <stdlib.h>
__attribute__((constructor)) static void start(void) { FILE *f = fopen(getenv("LOADED"), "w"); if (f) fclose(f); }' > load.c
clang -dynamiclib -o load.dylib load.c & jobs+=($!)
for job in "${jobs[@]}"; do wait "$job" || { echo "FAIL  the attacks don't build"; exit 1; }; done
codesign -f -s - -i spotify_cli foreign 2>/dev/null
cp "$here/liar.sh" "$stand/Helpers/MagicPadPictures"
chmod +x "$stand/Helpers/MagicPadPictures"
codesign -f -s - -i liar "$stand/Helpers/MagicPadPictures" 2>/dev/null
codesign -f -s - --options runtime -r="designated => identifier \"$allowed\"" Stand.app 2>/dev/null || { echo "FAIL  the stand-in can't be signed"; exit 1; }

# 1. Loading code into it.
load() {
    LOADED=$room/control DYLD_INSERT_LIBRARIES=$room/load.dylib ./foreign > /dev/null
    expect "control: foreign code gets into an unprotected program" test -e control
    LOADED=$room/in-app DYLD_INSERT_LIBRARIES=$room/load.dylib "$app/Contents/MacOS/MagicPad" --version > /dev/null
    refuse "no foreign code gets into MagicPad" test -e in-app
    LOADED=$room/in-helper DYLD_INSERT_LIBRARIES=$room/load.dylib "$app/Contents/Helpers/MagicPadPictures" < /dev/null
    refuse "nor into the program that opens pictures" test -e in-helper
}

# 2. What is in the app.
contents() {
    local file
    expect "the signature is right" codesign --verify --strict --all-architectures "$app"
    for file in "$app" "$app/Contents/Helpers/MagicPadPictures"; do
        expect "$(basename "$file") has the hardened runtime" bash -c 'codesign -dv "$0" 2>&1 | grep -qE "flags=[^ ]*runtime"' "$file"
        refuse "$(basename "$file") has no exceptions from it" bash -c 'codesign -d --entitlements - "$0" 2>/dev/null | grep -q Key' "$file"
    done
    (cd "$app" && find . -type f | sort) > files
    printf './Contents/%s\n' Helpers/MagicPadPictures Info.plist MacOS/MagicPad Resources/AppIcon.icns _CodeSignature/CodeResources > wanted
    expect "there is no file in the app that could be exchanged for a script" cmp files wanted
    nm -u -arch all "$app/Contents/MacOS/MagicPad" > names
    expect "control: the names of functions can be read" grep -q _posix_spawn names
    refuse "MagicPad starts programs in no other way" grep -qE '_OBJC_CLASS_\$_(NSTask|NSUserUnixTask|NSUserScriptTask|NSAppleScript|OSAScript)$|_(system|popen|fork|vfork|execv[a-zA-Z]*|execl[a-z]*)$' names
    refuse "and opens no pictures itself" grep -qE '_CGImageSourceCreate(With|Thumbnail|Image)' names
}

# 3. What it starts, and what its helper answers.
stand() {
    limit 40 open -n -W --stdout "$room/stand" --stderr "$room/stand" --env SECRET=1 Stand.app --args "$room/foreign"
    grep -E '^(ok|FAIL)  ' stand >&3
    expect "the stand-in got to its end" grep -q '^done$' stand
    # Changing one letter of the installer that is inside a program.
    cp -R Stand.app Changed.app
    perl -0pi -e 's/echo sealed/echo opened/' Changed.app/Contents/MacOS/Stand
    expect "control: the installer can be read" bash -c '"$0" --installer | grep -q "echo sealed"' Stand.app/Contents/MacOS/Stand
    expect "control: it was changed" grep -q 'echo opened' Changed.app/Contents/MacOS/Stand
    refuse "a changed installer is never used" bash -c '"$0" --installer | grep -q "echo opened"' Changed.app/Contents/MacOS/Stand
}

# 4. Getting out of the program that opens pictures.
pictures() {
    echo secret > secret
    limit 20 ./breakout "$room/secret" "$room/written" "$room/foreign" < /dev/null > breakout.log 2>&1
    grep -E '^(ok|FAIL)  ' breakout.log >&3
    expect "the program that opens pictures got to its end" grep -q '^done$' breakout.log
    expect "broken pictures only end that program, if anything" perl -e 'alarm 30; exec @ARGV' python3 "$here/broken.py" "$app/Contents/Helpers/MagicPadPictures"
}

# 5. Old versions, which have the same certificate and holes that are known. Only a release has one.
old() {
    local rule version
    rule=$(codesign -d -r- "$app" 2>/dev/null | sed -n 's/^.*designated => //p')
    expect "macOS takes this version for MagicPad" codesign --verify --strict "-R=$rule" "$app"
    for version in 0.9.0 0.11.0; do
        mkdir "$version"
        curl -fsSL -o "$version.zip" "https://github.com/benjkr/magicpad/releases/download/v$version/MagicPad.zip" && ditto -x -k "$version.zip" "$version"
        expect "control: $version has the same certificate" codesign --verify --strict "-R=${rule%% and info*}" "$version/MagicPad.app"
        refuse "$version gets nothing of what this version may do" codesign --verify --strict "-R=$rule" "$version/MagicPad.app"
        plutil -replace CFBundleShortVersionString -string 99.0.0 "$version/MagicPad.app/Contents/Info.plist"
        refuse "nor if it says that it is newer" codesign --verify "-R=$rule" "$version/MagicPad.app"
    done
}

parts=(load contents stand pictures)
[ "$kind" = release ] && parts+=(old)
for part in "${parts[@]}"; do "$part" & done
wait
sort said
if grep -q '^FAIL' said || [ "$(grep -c '^ok' said)" -lt 30 ]; then echo "Some attacks worked, or didn't run"; exit 1; fi
echo "All $(grep -c '^ok' said) checks passed"
