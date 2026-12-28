#!/bin/bash
# Builds MagicPad and starts it. Run on a Mac: bash build-run.sh
# Add --debug to print what the app sees in this window.
#
# bash build-run.sh --install downloads the finished MagicPad of this version instead and puts it in Applications, or in
# another place: --install <path>. It is signed, so macOS knows it again after an update. The updaters up to 0.8.0 run this.
set -euo pipefail
cd "$(dirname "$0")"

if [ "$(uname)" != Darwin ]; then
    echo "MagicPad only runs on a Mac."
    exit 1
fi

if [ "${1:-}" = --install ]; then
    version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
    folder=$(mktemp -d)
    trap 'rm -rf "$folder"' EXIT
    # Another place for tests. What comes from there has to have the same signature.
    from=${MAGICPAD_FROM:-https://github.com/benjkr/magicpad/releases/download/v$version}
    echo "Downloading MagicPad $version"
    curl -fsSL -o "$folder/MagicPad.zip" "$from/MagicPad.zip" || {
        echo "MagicPad $version can't be downloaded."
        exit 1
    }
    echo "SHA-256: $(shasum -a 256 "$folder/MagicPad.zip" | cut -d ' ' -f 1)"
    ditto -x -k "$folder/MagicPad.zip" "$folder"
    # The updaters up to 0.8.0 wait for this word.
    echo "Built elsewhere, now installing"
    setting() { plutil -extract "$1" raw Info.plist; }
    bash assets/install.sh "$folder/MagicPad.app" "${2:-/Applications/MagicPad.app}" "$version" \
        "$(setting CFBundleIdentifier)" "$(setting ReleaseCertificate)" "$(setting PermissionsSince)"
    exit
fi

if ! xcode-select -p >/dev/null 2>&1; then
    echo "Installing Apple's command line tools. When that finishes, try again."
    xcode-select --install
    exit 1
fi

bash build.sh
app=build/MagicPad.app
if pkill -a -x MagicPad; then
    while pgrep -a -x MagicPad >/dev/null; do sleep 0.2; done
fi
if [ "${1:-}" = --debug ]; then
    echo "Hold Option and slide along the top of the trackpad. Press Control-C to quit."
    exec build/MagicPad.app/Contents/MacOS/MagicPad --debug
fi
open "$app"
echo "MagicPad is running: look for the trackpad icon in the menu bar."
