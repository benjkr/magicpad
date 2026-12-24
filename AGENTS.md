# Working on MagicPad

MagicPad is a Mac menu bar app: hold right Option and slide along the top edge of the trackpad to change the
volume, press there to play or pause, or swipe under it to change songs. `README.md` says what it does for users. This file says how to work on it.

## Rules

- **Every change people can see ends with a filmed video, sent without being asked.** Test first, fast and without
  filming. Then film the whole flow from the first click to the end result. Screenshots don't replace the film.
- Look at every still and film yourself before calling something done. Cut-off text, uneven alignment and gray
  buttons are bugs.
- Dark mode first. The user mainly uses dark mode.
- The design should look like Apple made it: Liquid Glass wherever it fits, showing the real windows behind it live.
- Say what was not tested. The test Mac has no real trackpad, no Retina or 120 Hz screen, and an Intel processor.
- Commit, push and release only when the user asks. The repository is public, so keep names, email addresses,
  passwords and screenshots of the user's work out of it.
- Don't add Apple's own volume display back. The user dropped it.

## Code

| Where | What |
|---|---|
| `Sources/MagicPadCore` | Logic without Apple frameworks: slides, swipes, areas, versions, build progress, the report about a failed update. Has unit tests. |
| `Sources/MagicPad/SlideTracker.swift` | Turns fingers into volume and skipped songs on the trackpad's thread, and reports to the main thread what to show |
| `Sources/MagicPad/SystemVolume.swift` | The volume, changed in the background |
| `Sources/MagicPad/AppDelegate.swift` | Starts everything, the menu, shows what `SlideTracker` reports |
| `Sources/MagicPad/MediaControl.swift`, `PlaybackState.swift` | Play and pause, and whether something is playing: a script in `osascript` that stays open, because macOS only tells Apple's own programs |
| `Sources/MagicPad/Overlay.swift` | The popup in the corner: the volume, whose bar folds up into the play or pause symbol, and skipped songs |
| `Sources/MagicPad/Trackpads.swift` | Fingers, from the private MultitouchSupport framework |
| `Sources/MagicPad/TrackpadAreaWindow.swift`, `TrackpadScene.swift`, `Stage.swift` | The Trackpad Areas window, and what its Try button starts. The code and this file call that Practice. |
| `Sources/MagicPad/Plate.swift` | How an area looks: a plate of glass on top of the trackpad |
| `Sources/MagicPad/VolumeRegion.swift`, `SongRegion.swift` | What lights up in the volume area and the song area, and the song area's symbol |
| `Sources/MagicPad/PadCanvas.swift` | Moving and resizing what lies on the trackpad. More than the volume and song areas will come, so keep it independent of them. |
| `Sources/MagicPad/Glass.swift`, `LiveBlur.swift` | Glass and blur |
| `Sources/MagicPad/Updater.swift`, `UpdateBubble.swift`, `UpdateNotification.swift` | Check for Updates |
| `Sources/MagicPad/SystemInfo.swift` | What Copy for Agent says about the Mac when an update fails |

- It has to build with Apple's command line tools alone, without Xcode, and run on macOS 13 or later. Put newer
  features behind `#if compiler(>=6.2)` and `#available(macOS 26.0, *)`.
- Never use `@State`. In the tools for macOS 27 it is a macro whose plugin only comes with Xcode, so users can't build the update.
  0.2.5 had this mistake. Keep such values in `TrackpadModel`. Be just as careful with any other `@` or `#` that isn't used here yet.
- Responsiveness is the point of this app. The path from finger to volume never waits for the main thread. A call to
  the audio system can take longer than the time between two finger reports, so never make one on the main thread. If something falls
  behind, it skips to the latest state and never works through a queue of old ones.
- What changes with every finger movement goes in its own small `Live` object or directly into a layer, not in a `@Published` property of
  `TrackpadModel`: that redraws the whole scene. While an item on the trackpad is dragged, only its `look` changes. `resting`, which the full screen
  shows, follows when it is let go.
- `build.sh` calls the compiler directly, because `swift build` processes Apple's frameworks again for every new folder. The first build on a
  Mac still has to, later ones take seconds. The updater reads what `build.sh` prints, also the updater of older versions, so keep those texts.
- Animations: `Stage` draws each part once and hands the movement to Core Animation. Never lay out or redraw per
  frame. That is what made Practice stutter before.
- Things only tests need (`--window`, `--update`, `UPDATE_FROM`) go inside `#if DEV_BUILD`. `DEV_BUILD=1 bash build.sh`
  turns them on.

## Build and run on a Mac

```sh
bash build-run.sh            # build and start
bash build-run.sh --install  # also put it in Applications
bash build-run.sh --debug    # print what it sees
swift test                   # unit tests, needs Xcode
```

## Test on the Windows PC

The PC has a virtual Mac ([WSM](https://github.com/mxhm11cr/WSM)). The test scripts are in `build/livetest`, which git
ignores, so they exist only on that PC. Run them from that folder in Git Bash. They need Python with Pillow, and ffmpeg.

1. **Is the Mac on?** `./m.sh uptime` runs a command on it. If there is no answer, start `F:\WSM\bin\wsmd.exe` hidden and
   wait for the Mac to start. After a restart of the Mac, run `bash helpers.sh` once: its `/tmp` is empty then.
2. **Build** (about 10 seconds): `./pushbuild.sh` copies the project over and builds it twice: `~/t/app` is the normal app, `~/t/live`
   is a dev build whose fingers come from a script instead of a trackpad.
3. **Test** (about 20 seconds): `python fast.py` runs the live checks and the unit tests. All must pass. After changing
   `MagicPadCore` or its tests, first run `python mkunit.py <project folder> && bash helpers.sh`, and correct the number of tests in `fast.py`.
   Before a release, also run `bash tools27.sh <project folder>`: it builds as if with the tools for macOS 27, which the test Mac doesn't have.
4. **Test updating**, if that changed: `PROJECT=<project folder> bash updpack.sh`, then `python upd.py same`, `bad` and `good`. This uses local files. `good` takes
   about 10 seconds. Run `updpack.sh` again after `good`, because that replaces the test copy.

5. **Test the "Updated" notification**, if that changed: `python notif.py allow` and `deny`.

Good to know:

- All sessions share that Mac, its screen and `build/livetest`. While another one is at work, copy the scripts to your own worktree and
  change the folders, app id and `/tmp` files in them. Never run two tests or films at once: both then give wrong results.
- The Mac sometimes clicks a Finder window by itself, which ends Practice. That is not a bug in MagicPad. Close Finder's windows first.
- Don't control other apps with `osascript`: it opens a permission question and waits forever. Click through `vnc.py` instead.
- Quitting an app while macOS asks to allow its notifications counts as "no". The bubble then shows the message instead.
- An update build takes about 10 seconds there, and over a minute when the compiler's cache is empty. Don't stop it halfway.

## Film

| Command | Films |
|---|---|
| `python film.py glass dark "Big Sur.madesktop"` | The window, Practice and a slide (about 20 seconds) |
| `python filmarea.py dark` (or `light`) | Moving and resizing the volume area, Practice, a slide and Reset Areas (about 20 seconds) |
| `python filmplay.py dark` (or `light`) | Tapping to pause and play, and a slide right after (about 20 seconds). `-zoom.mp4` also shows the popup enlarged, `-sheet.png` its steps. |
| `python filmsongs.py dark` (or `light`) | From the menu: moving the song area, Practice, swiping both ways, and the song that plays before and after (about 40 seconds) |
| `python filmnarrow.py dark` (or `light`) | Making both areas as narrow as they go, short swipes and a slide there (about 35 seconds). `narrow-sizes.png` shows the smallest areas in dark and light. |
| `bash failpack.sh <project folder>`, then `python failtest.py film 1654,227` | An update that fails, and Copy for Agent. What it copied is in `p/prompt.txt`. |
| `python filmupd.py` | A complete update from GitHub, uncut (about 30 seconds). Needs an older release built in `~/v020` on the Mac. |
| `bash updpack.sh X.Y.Z name`, then `python filmupd.py local name` | The same for a version that isn't released yet, from local files. With a new name, macOS asks to allow notifications, like on a new Mac. |

- Films and stills land in `build/livetest/p`. Copy the good ones to `build/proof/<feature>`.
- For something new, write a script like `filmupd.py`: `vnc.py` has `record`, `stop`, `glide`, `click`, `key` and `still`.
  The pointer isn't part of the picture, so draw it in as those scripts do.
- The recorder gets about 12 pictures a second. Don't judge smoothness by a film: measure it with `mkperf.sh` and `perf.sh`,
  and dragging in the window with `dragperf.sh <project folder>`.
- Show the film in the reply, with its full path, so that it can be played there.

## Release

The app offers an update when the newest GitHub release has a higher version than its own, then builds that release's source.

1. Raise `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`. Test, commit and push.
2. `gh release create vX.Y.Z` with exactly the version from `Info.plist`. If they differ, the app offers the same update forever.
3. Update an older copy from GitHub on the test Mac and film it with `filmupd.py`.
