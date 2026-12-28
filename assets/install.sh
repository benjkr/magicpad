#!/bin/bash
# install.sh <new app> <installed app> <version> <identifier> <certificate> <permissions since>: puts a finished MagicPad in the place of
# the one that is installed, and starts it. The last three are what the Info.plist says.
#
# The updater runs the copy that is inside its program, and `build-run.sh --install` the one in the project. Both trust only what is signed with
# that certificate. Before anything is replaced, a failure leaves all as it is. After
# that, the old one comes back if the new one doesn't keep running.
set -euo pipefail

main() {
    local new=$1 target=$2 version=$3 name=$4 certificate=$5 since=$6 rule needsReset=
    rule="identifier \"$name\" and certificate leaf = H\"$certificate\""
    fits() { codesign --verify --strict --all-architectures "-R=$rule${2:-}" "$1"; }
    if [[ "$target" != *.app ]]; then
        echo "$target is not the path of an app."
        return 1
    fi

    # Where it will be, so that nothing can change between here and there. A change after this breaks the signature, and then
    # macOS doesn't give it what the user has allowed MagicPad.
    rm -rf "$target.new"
    if ! ditto "$new" "$target.new"; then
        echo "MagicPad can't write to $(dirname "$target")."
        return 1
    fi
    if ! fits "$target.new"; then
        rm -rf "$target.new"
        echo "The download isn't signed by MagicPad's developer, so it wasn't installed."
        return 1
    fi
    # An old one with a new number would have the right signature too.
    if [ "$(plutil -extract CFBundleShortVersionString raw "$target.new/Contents/Info.plist")" != "$version" ]; then
        rm -rf "$target.new"
        echo "The download is another version than $version, so it wasn't installed."
        return 1
    fi
    if [ "$("$target.new/Contents/MacOS/MagicPad" --version)" != "$version" ]; then
        rm -rf "$target.new"
        echo "The new version doesn't run on this Mac, so it wasn't installed."
        return 1
    fi
    echo "Checked $version"

    # What was allowed for a MagicPad without this certificate counts for any program with its name, and for one before that version also
    # for all others that old, with the holes they had.
    fits "$target" " and info[CFBundleShortVersionString] >= \"$since\"" 2>/dev/null || needsReset=1
    # During an update, that is what started this script. Without -a, that copy would be left out.
    if pkill -a -x MagicPad; then
        while pgrep -a -x MagicPad >/dev/null; do sleep 0.1; done
    fi
    rm -rf "$target.old"
    if [ -e "$target" ]; then mv "$target" "$target.old"; fi
    if ! mv "$target.new" "$target"; then
        goBack "$target"
        return 1
    fi
    if [ "$needsReset" ]; then
        tccutil reset All "$name" || echo "Remove MagicPad in System Settings under Privacy & Security, and allow it again."
    fi
    open "$target" || true
    for _ in $(seq 200); do
        sleep 0.1
        if pgrep -f "^$target/Contents/MacOS/MagicPad" >/dev/null; then break; fi
    done
    sleep 3
    if ! pgrep -f "^$target/Contents/MacOS/MagicPad" >/dev/null; then
        echo "The new version doesn't keep running."
        goBack "$target"
        return 1
    fi
    rm -rf "$target.old"
    echo "Installed $target"
}

goBack() {
    if [ ! -e "$1.old" ]; then return; fi
    rm -rf "$1"
    mv "$1.old" "$1"
    echo "The version before is back."
    open "$1"
}

# In one piece, because the file goes away with the old version.
main "$@"; exit
