#!/bin/bash
# Builds MagicPad and starts it. Run on a Mac: bash build-run.sh
# Add --install to put it in Applications too, or --install <path> for another place.
# Add --debug to print what the app sees in this window.
set -euo pipefail
cd "$(dirname "$0")"

if [ "$(uname)" != Darwin ]; then
    echo "MagicPad can only be built on a Mac."
    exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
    echo "Installing Apple's command line tools. When that finishes, try again."
    xcode-select --install
    exit 1
fi

bash build.sh
app=build/MagicPad.app

if [ "${1:-}" = --install ]; then
    target=${2:-/Applications/MagicPad.app}
    if [[ "$target" != *.app ]]; then
        echo "error: $target is not the path of an app"
        exit 1
    fi
    # Copy it before anything is removed, so that a failure leaves the old one alone.
    rm -rf "$target.new"
    cp -R "$app" "$target.new"
fi

# Replace a copy that is already running. During an update that is what started this script, and
# without -a that copy would be left out.
if pkill -a -x MagicPad; then
    while pgrep -a -x MagicPad >/dev/null; do sleep 0.2; done
fi
if [ "${1:-}" = --install ]; then
    rm -rf "$target"
    mv "$target.new" "$target"
    app=$target
    echo "Installed $app"
fi

if [ "${1:-}" = --debug ]; then
    echo "Hold right Option and slide along the top of the trackpad. Press Control-C to quit."
    exec build/MagicPad.app/Contents/MacOS/MagicPad --debug
fi
open "$app"
echo "MagicPad is running: look for the trackpad icon in the menu bar."
