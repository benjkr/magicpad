<img src="assets/icon.svg" width="64" height="64" alt="">

# MagicPad

A Mac menu bar app that puts controls on your trackpad: slide along the top edge to change the volume, or swipe
under it to change songs. More than a dozen other controls can join them, wherever you want them.

Hold an **Option** key, left or right, and use a control with one finger. Without the key, the trackpad works as usual.
You can choose other keys: Command, Control or fn.

## Controls

Every control looks like how it is used: a slider with a knob, cards to swipe through, or a key to press.
Switch Apps is a slider in parts, one for each app, and Queue is a list.

| | |
|---|---|
| **Slide** to change a level | Volume, Brightness, Keyboard Light, Microphone, Night Shift, Scrubber (the place in a song or video) |
| **Slide** through your apps | Switch Apps |
| **Slide** through the songs that come next | Queue (Spotify) |
| **Swipe** for the next or previous one | Songs, Sound Output |
| **Press** or tap for one thing | Play or Pause, Mute Sound, Mute Mic, Dark Mode, Keep Awake, Lock Screen, Display Off, Mission Control, Show Desktop, Screenshot |

Volume and Songs are there from the start. Choose **Settings…** in the menu to change that. The window shows your
trackpad with its controls as plates of glass on top, above it a keyboard with the keys you can hold, and next to it a panel
like Control Center with all there are:

- Drag a control onto the trackpad to add it, or click it. Drag it off the trackpad to remove it.
- Drag it anywhere on the trackpad, and drag its edges or corners to resize it. One you put down on another goes
  next to it, and gets smaller if there is little room.
- If you make one taller than it is wide, you slide or swipe up and down on it instead of left and right. To choose that
  yourself, point at it and click the small switch on its corner. It keeps its shape.
- Click a key on the keyboard to turn it on or off. Those that are lit work, each by itself. You can choose fn, Control, and the left and right
  Option and Command keys. One always stays on.
- Changes apply when you let go and are remembered. **Reset Controls** brings back how it was at first.

Click **Try** in that window to fill the screen and see your fingers live. The pointer hides and stays put
until you press **Esc** or switch to another app. The key you hold still works as usual meanwhile.

As long as you hold the key, what you opened stays open. Lift your finger, put it down again and go on from where you were, like
scrolling: turn the volume up further, swipe to one more song or go on through your apps. It doesn't matter where your finger comes down, unless it is on
another control, which then takes over. In Queue, that only happens at the top of the list, so that you don't leave it by accident. Let go of the key to finish, and the popup closes right away. Only a pause symbol or a new song that has just come up stays until you could read it.

A popup shows what your finger does, with the cover of the song or video that is playing. On a slider, it is there as soon as you touch it. On a screen with a notch, the notch
opens into it. On other screens it comes out of the upper edge like a drop, and melts back into it.

Good to know:

- Right is more and left is less. The full length of a slider covers the whole range, however short it is. By default the level
  moves with your finger from wherever it is now. With **Jump to Finger Position** turned on in the settings, under **General**, a slider acts as a
  fixed scale: one end is 0% and the other 100%. If you turn a low, wide slider upright, your finger can go on past its end.
- Pressing the volume plays or pauses whatever is playing: the volume bar in the popup folds up into a play or pause symbol,
  depending on what you just did. A press also mutes on Microphone, and turns Night Shift on or off.
- On Switch Apps, put your finger down anywhere, and your apps come out from behind the notch, to its left and right. Without a notch, they come out of the upper edge of the screen. Slide to the right: a few millimeters bring back the app you used last, going on brings
  up older ones, and turning around goes back. Slide to the left to go straight to the last one in the row, and on from there. Let go of the key to stay in an app. If MagicPad may show your windows (see below), you see them large in the middle of the screen on the way, and your Mac only switches once, when you let go. The glass around the icon shows where you are, and flows along with your finger. Apps without a window
  are left out. All windows of an app come along. On a shorter control, the way through all apps is shorter too.
- Switch Apps can also pick a single window. After you use it for the first time, a small panel offers this and takes you to the
  right places in System Settings: macOS doesn't let apps pick a window unless you allow it under Accessibility. Since macOS 27.3, that is **System & App Protection
  Override**: click **+**, MagicPad and **Override System Protections**, then **OK** five times and **Allow**. The red warning there lists everything an
  app could do with it, and there is no smaller choice for all apps. MagicPad only lists your windows and brings them to the front. With
  **Choose Apps** instead, it works for the apps you add there and set to Always. The panel
  notices by itself when you did. **Not Now** ends it for good. Later, you can turn on **Show Windows in Switch Apps** in the settings, under **General**,
  once Switch Apps is on the trackpad. If macOS doesn't allow it, there is a button next to it that opens the panel again. While something isn't allowed, Switch Apps also has a small badge in the window with your controls: click it to see what is missing and to allow it. Once it is allowed, an app with several windows has a white dot below its icon for each of them, and its windows open below the icon. Move your finger down a little to go through them, and up again to
  go on with the apps. It shows the windows in all spaces, also in full screen, and minimized ones. Screen Recording,
  the other permission in the panel, is optional: it is for pictures of the windows. With it, you see the chosen window large in the middle of the screen, with the ones before and after it at its sides, and your Mac only goes there when you let go of the key. Without it, the small windows are drawings. The pictures stay on your Mac, are only taken while
  you use Switch Apps, and are never saved: they are only in memory, and gone a minute after you last used it.
- On Queue, put your finger down to see what Spotify plays next, and slide down the list. Let go of the key to play the song where you are. Those before
  it stay in the queue. At the lower edge of the trackpad, the list rolls on by itself, and at the upper edge back. Slide to the right to take a song out, move it up or down, and lift
  your finger to put it there. Slide to the left and lift your finger to throw it away. The list stays open meanwhile. Go back to the top if you don't want to change anything. Spotify has to be open, and new enough to come with
  its own program for this (`spotify_cli`).
- Each swipe goes one further. If a control is narrow, a shorter swipe is enough. Many music apps first go back to the start of
  the current song, like with the key on the keyboard.
- What your Mac doesn't have, like a light under the keys, says so when you use it.

## Install

Needs macOS 13 or later. This downloads the newest release, checks its signature, puts it in Applications and starts it:

```sh
git clone https://github.com/benjkr/magicpad.git
cd magicpad
bash build-run.sh --install
```

To start MagicPad with your Mac, add it in System Settings > General > Login Items. You can also download `MagicPad.zip` from the
[newest release](https://github.com/benjkr/magicpad/releases/latest) yourself. MagicPad isn't registered with Apple, so macOS then warns you about it the first time.

To build it from the source instead, run `bash build-run.sh`. It builds and starts `build/MagicPad.app`, and offers to install Apple's command line tools if
they are missing. The first time takes a minute or two.

## Update

Choose **Check for Updates…** in the menu. If there is a newer [release](https://github.com/benjkr/magicpad/releases),
MagicPad downloads it, checks it, replaces itself and restarts. A notification tells you when
it is done. Apart from this, MagicPad only goes online for the covers in Queue, see below.

Every release is signed with a certificate, and MagicPad only takes updates with the same one. The key for it isn't on GitHub, so not even someone who gets into
the account there can give you another program. The key also has a password, and no release goes out before a series of attacks on it has failed (`release/attacks`). Each release also says the SHA-256 of its download, which MagicPad compares, and you can too:
`shasum -a 256 MagicPad.zip`.

If the update fails, or the new version doesn't start, the version you have stays as it is. **Copy for Agent** then copies a prompt for a coding agent,
with the versions, the log and details about your Mac. Your user name is left out.

## If it takes too much of your Mac

In the settings, under **General**, click **Record** next to **Record Performance**. Close the window and use MagicPad as you always do. Meanwhile, its icon in the
menu bar has a red dot: click it to stop. The Finder opens with a perf file selected: copy it, and paste it into a new thread with a coding agent. It tells the agent everything it needs, like how busy
the graphics processor and the processor were with each popup, what glass and blur was on the screen, which parts of the program took the time, and which Mac you have. It has no titles, songs, names of apps or pictures in it, and your user name is left out.
A recording ends by itself after 5 minutes. The files stay on your Mac, in `~/Library/Logs/MagicPad`.

## If something doesn't work

Run this and slide with your key held:

```sh
bash build-run.sh --debug
```

It prints how many trackpads it found, whether it sees the key, and each finger's position
(`y` is above 0.8 on the volume, unless you moved it).

## How it works

- Finger positions come from Apple's private MultitouchSupport framework, because macOS has no public
  way to read them. This rules out the Mac App Store, and a macOS update could break it.
- Play/pause and changing songs go through Apple's private MediaRemote framework, for the same reason. Since macOS 15.4
  only Apple's own programs can ask it what is playing, so small scripts in Apple's `osascript` do that. They start
  and stop with MagicPad. If macOS doesn't say, the popup shows one symbol for both, and no cover.
- The queue comes from `spotify_cli`, a program inside Spotify's Mac app that Spotify doesn't document. MagicPad starts it for a moment to read or change
  the queue, and only if it is signed by Spotify. It doesn't tell the covers, so MagicPad asks Spotify's public address for link previews (`open.spotify.com/oembed`) for the songs you can see and a few
  more. That sends the number of the song, without your account or cookies. The covers are kept in `~/Library/Caches/local.magicpad/covers`. This only happens while Queue
  is on the trackpad.
- The glass shows the windows behind it live, without recording the screen. The soft blur uses a private
  layer type, and falls back to a standard material if a macOS update removes it.
- It doesn't need the permissions for Accessibility (System & App Protection Override since macOS 27.3) and Screen Recording, unless you want to pick single windows in Switch Apps. macOS
  gives them to every app with the certificate of MagicPad's releases from 0.12.0 on, so they stay after an update. What MagicPad starts doesn't get them, and covers
  are opened in a separate program that can't do anything else. A program with administrator rights on your Mac can still get around all of this. A copy that you build yourself has no
  certificate, only a name that any program could use too. So better don't allow it anything.
- The gestures are in `Sources/MagicPadCore`, and controls share them. Test it with `swift test` (needs Xcode on a Mac, and also runs on Linux).
