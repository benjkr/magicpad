<img src="assets/icon.svg" width="64" height="64" alt="">

# MagicPad

A Mac menu bar app that turns the top edge of the trackpad into a volume slider, and the part right under it
into a place to swipe to the next or previous song. You can move both anywhere on the trackpad.

Hold the **right Option** key and slide one finger along the top edge: right is louder, left is quieter.
Sliding the full width covers the whole range. Press or tap once instead of sliding to play or pause
whatever is playing: the volume bar in the popup folds up into a play or pause symbol, depending on what you
just did. Without the key, the trackpad works as usual.

To change songs, hold right Option and swipe in the area right under that: from left to right for the next song,
from right to left for the previous one. Each swipe skips one song. If you make the area narrow, a shorter swipe is enough. Many music apps first go back to the start of
the current song, like with the key on the keyboard.

By default the volume moves with your finger from wherever it is now. With **Jump to Finger Position**
turned on in the menu, the edge acts as a fixed scale: far left is 0% and far right is 100%.

To see or change where the areas are, choose **Trackpad Areas…** in the menu. The window shows your trackpad with
the volume area and the song area as plates of glass on top. Drag them anywhere on the trackpad, and drag their
edges or corners to resize them. An area you put down on the other one goes next to it. The full width of the volume
area always covers the whole volume range. Changes apply when you let go and are remembered. **Reset Areas** puts
both back.

Click **Try** in that window to fill the screen and see your fingers live. The pointer hides and stays put
until you press **Esc** or switch to another app. Right Option still works as usual meanwhile.

## Install

Needs macOS 13 or later. This builds MagicPad on your Mac, puts it in Applications and starts it:

```sh
git clone https://github.com/benjkr/magicpad.git
cd magicpad
bash build-run.sh --install
```

The first time takes a minute or two, because Apple's compiler has to get ready. After that, building takes seconds.
The script offers to install Apple's command line tools if they are missing. Without `--install`, it only
builds and starts `build/MagicPad.app`. To start MagicPad with your Mac, add it in
System Settings > General > Login Items.

## Update

Choose **Check for Updates…** in the menu. If there is a newer [release](https://github.com/benjkr/magicpad/releases),
MagicPad downloads its source, builds it on your Mac, replaces itself and restarts. A notification tells you when
it is done. MagicPad only goes online when you choose this.

If the update fails, the version you have stays as it is. **Copy for Agent** then copies a prompt for a coding agent,
with the versions, the log and details about your Mac and its developer tools. Your user name is left out.

## If something doesn't work

Run this and slide with right Option held:

```sh
bash build-run.sh --debug
```

It prints how many trackpads it found, whether it sees the key, and each finger's position
(`y` is above 0.8 in the standard volume area).

## How it works

- Finger positions come from Apple's private MultitouchSupport framework, because macOS has no public
  way to read them. This rules out the Mac App Store, and a macOS update could break it.
- Play/pause and changing songs go through Apple's private MediaRemote framework, for the same reason. Since macOS 15.4
  only Apple's own programs can ask it whether something is playing, so a small script in Apple's `osascript` does that. It starts
  and stops with MagicPad. If macOS doesn't say, the popup shows one symbol for both.
- The glass shows the windows behind it live, without recording the screen. The soft blur uses a private
  layer type, and falls back to a standard material if a macOS update removes it.
- It is designed not to need the Accessibility permission.
- The slide logic is in `Sources/MagicPadCore`. Test it with `swift test` (needs Xcode on a Mac, and also runs on Linux).
