# Working on MagicPad

MagicPad is a Mac menu bar app: hold Option, left or right, or another key that the user chose, and use the controls on the trackpad, like sliding along its top edge
for the volume or swiping under it to change songs. More can be dragged onto it from an arsenal. `README.md` says what it does for users. This file says how to work on it.

## Rules

- **Every change people can see ends with a filmed video, sent without being asked.** Test first, fast and without
  filming. Then film the whole flow from the first click to the end result. Screenshots don't replace the film.
  Don't film or show updating, unless the update panel or how updating works changed.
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
| `Sources/MagicPadCore` | Logic without Apple frameworks: controls, gestures, areas, versions, the report about a failed update. Has unit tests. |
| `Sources/MagicPadCore/Control.swift` | All controls there are, with their names and texts, and which gesture each one uses |
| `Sources/MagicPadCore/ControlBoard.swift` | Which control a finger uses, if there are several, and which one stays open when it lifts |
| `Sources/MagicPadCore/PadGesture.swift`, `SlideGesture.swift`, `ChooseGesture.swift`, `SwipeGesture.swift`, `PressGesture.swift`, `ListGesture.swift` | The gestures. Controls share them. `ChooseGesture` goes through a row of things, like apps, and `ListGesture` through a long list, where things can also be moved and thrown away. Both only finish when the key is let go. |
| `Sources/MagicPad/ControlActions.swift` | What each control changes on the Mac. The files it uses do the work, like `DisplayBrightness.swift` or `SystemActions.swift`. |
| `Sources/MagicPad/LevelControl.swift` | What all sliders have in common: changing a level in the background |
| `Sources/MagicPad/SlideTracker.swift` | Feeds fingers to `ControlBoard` and changes levels on the trackpad's thread, and reports to the main thread what to show |
| `Sources/MagicPad/AppDelegate.swift` | Starts everything, the menu, shows what `SlideTracker` reports |
| `Sources/MagicPad/AppSwitcher.swift`, `AppRow.swift` | Switch Apps: which apps there are and bringing them to the front, on the trackpad's thread and queues, and the popup with their icons: the notch grows to both sides, barely higher than it is, and small icons come out from behind it to its left and right. The user chose this out of eight designs, because it should open and close like a liquid, as the queue does, and found everything larger too big, also black with colors in it. The popup is there as soon as a finger touches, before it moves: it draws its icons then, and from there on only layers move. Once it is out, the row never moves or turns around, which the user really disliked: the app where the user is stands on the left, and to the left of it the finger goes round to the last one. A finger that lifts without having chosen anything takes the row away again, also while the key is held. All icons stay in front of the glass around the chosen one: one that changed sides would flash. The windows drop down out of their app like a tab: one graphite shape is around the icon and its windows, on a black one that flows out of the row (`LiquidOutline`). The user chose this color out of six, and no glass. It is centered below the icon and only as wide as it has to be, also past the end of the row. The user chose that out of five designs, after a panel in the middle below the notch, which didn't show whose windows these are and got too wide when it had to reach the app. In the tab, the name of the app is a title: the bubble loses its glass there, and glides back out below an app without windows. Both sides of the notch are always as wide: the user found an uneven row bad. Where there is no notch, there is no gap between the icons, and `MeltingBody` draws the row. A new size of Apple's glass takes milliseconds, so every name below the row has its own piece of it, drawn when the finger comes down. |
| `Sources/MagicPad/AppWindows.swift`, `WindowPictures.swift`, `WindowCard.swift` | The windows of an app in Switch Apps: asking for them and raising one, through Accessibility, pictures of them, through Screen Recording, and how they look in the popup. Off until the user turns it on. A picture takes about 40 ms on the test Mac, so those for the first three apps and the last one are taken when the finger comes down. |
| `Sources/MagicPad/WindowPreview.swift` | The chosen window of Switch Apps, large in the middle of the screen, as soon as the finger has moved, with the one before and the one after it at its sides. The user wanted this because bringing apps to the front on the way was slower than the finger, and chose the carousel out of three designs: smooth, snappy and without motion sickness. So nothing follows the finger between two steps, nothing goes past its goal, and with a quick finger, nothing slides: only the one in the middle changes, in place. While it is there (`hasPreviews`), nothing comes to the front before the key is let go. Without Screen Recording, it isn't there, and the apps come to the front on the way. |
| `Sources/MagicPadCore/ListedWindow.swift`, `Sources/MagicPad/Spaces.swift` | Which windows are in other spaces. An app doesn't say that itself, so they come from the list that macOS has for everyone. |
| `Sources/MagicPad/PermissionGuide.swift`, `Permissions.swift`, `Sources/MagicPadCore/WindowsOffer.swift` | The panel that offers these windows and helps to allow what they need, what it asks macOS and opens in System Settings, and when it comes up by itself. It asks macOS once a second what is allowed, but only while it is open. |
| `Sources/MagicPad/PermissionBadge.swift` | The badge on Switch Apps in the Controls window while something isn't allowed, and what a click on it opens: a drop of glass that is pulled out of the badge and stays attached to it, with one short line of text and a button that leads to that panel. The user chose this out of three designs, because before that, nothing showed where the bubble came from. Orange if windows need it, gray after Not Now or if only pictures are missing. |
| `Sources/MagicPad/WindowDots.swift` | The dots below an icon in Switch Apps, one for each window of an app that has several. They use the same list as the windows below the icon, so they are only there when that is turned on. |
| `Sources/MagicPad/LiquidBody.swift`, `Sources/MagicPadCore/LiquidOutline.swift` | Glass in the shape of several boxes that flow together like drops: the drawer of Queue, and the drop around the chosen one there and in Switch Apps. A line around them masks a blur, which takes about 1.5 ms for each picture. A single box needs no mask, only round corners. Apple's own merging glass took 3 for a row of icons alone. |
| `Sources/MagicPadCore/StickyDrop.swift` | The drop of glass around the chosen one: a body, which leans toward the finger, and a tail that comes just behind. It gets a little longer on its way but stays one drop: with a tail that held on and a thread that tore, the user found it way too sticky. To the windows, it goes down first and then to the side. The core calls the way to the windows up, whichever way it is on the screen: only `height(of:)` in `ChooseGesture.swift` says that the finger goes down for it. |
| `Sources/MagicPadCore/SongList.swift` | Queue: what Spotify's program says, how the list is after a change, and what to tell it. The queue can change while a finger is on it, so commands go by the song and not by its place. |
| `Sources/MagicPad/SongQueue.swift` | Queue: runs `spotify_cli` from inside Spotify's app, which nothing documents, and keeps track of what comes next. One run takes a while, so the list is read before it is needed. |
| `Sources/MagicPad/Program.swift` | The only way in which MagicPad starts other programs: without passing on what the user has allowed it, and if wanted only with the right signature, as for `spotify_cli` |
| `Sources/MagicPad/Sealed.swift` | The installer and the settings that are inside MagicPad's program, where nobody can change them |
| `Sources/MagicPad/Pictures.swift`, `Sources/MagicPadPictures` | Opens covers in a small program of its own, which has no permissions and shuts itself in. MagicPad only gets the pixels. |
| `Sources/MagicPad/SongCovers.swift` | Queue: the covers, from Spotify's public address for link previews. Only for the songs that can be seen and a few more. |
| `Sources/MagicPad/QueueDrawer.swift`, `QueueView.swift` | Queue: the popup, a black card out of the notch and a drawer of glass behind it. Rows exist only while they can be seen, and their texts are drawn once. |
| `Sources/MagicPad/RowMotion.swift` | Moving for every picture on the screen, and the springs of what else moves in the popup |
| `Sources/MagicPad/MediaControl.swift`, `PlaybackState.swift` | Play and pause, and whether something is playing: a script in `osascript` that stays open, because macOS only tells Apple's own programs |
| `Sources/MagicPad/Overlay.swift` | The popup: a level, whose bar folds up into the play or pause symbol, skipped songs, and short messages. This decides what it shows, where and for how long: when the key is let go, a level goes at once, and what has only just come up stays until it could be read (`linger`). The user chose this instead of a setting for the delay. |
| `Sources/MagicPad/Popup.swift`, `PopupLayout.swift` | The window of the popup, and where everything is on it: black out of the notch, or out of the upper edge of screens without one. |
| `Sources/MagicPad/PopupView.swift`, `LevelBar.swift`, `Motion.swift` | What is on the popup, as layers. Core Animation moves it. |
| `Sources/MagicPad/Sprint.swift` | The arrows of a skipped song: they duck, dash out at the front with a trail, and come back in from behind. The user chose this out of five designs. They fade out before the name of the song, which can be long. |
| `Sources/MagicPad/NotchBody.swift` | Where the notch is, and the black shape that comes out of it |
| `Sources/MagicPad/MeltingBody.swift` | The black shape where there is no notch: a drop that opens into the card, and melts back into the upper edge with the cover in its middle. It moves as if there was a notch, plus a short movement from the drop to there, because the user wants both to be done at the same time. It must never stop at a notch that isn't there, and the user found sliding out or only shrinking too plain. |
| `Sources/MagicPad/NowPlaying.swift`, `Helper.swift` | The song that is playing and its cover, and a program that stays open to answer questions, like the script in `osascript` that this and `PlaybackState.swift` ask |
| `Sources/MagicPad/OwnSpace.swift` | A space of its own above all others, so that the popup and what catches clicks are also there over apps in full screen |
| `Sources/MagicPad/HeldKeys.swift`, `Sources/MagicPadCore/TriggerKey.swift` | Which keys can be held and which of them are. Both Option keys at first. Only keys that nobody writes with are there, because the user wants that, so no Shift. At least one stays on. macOS gives the number of the left key for the right one too, and leaves the bit of fn set after an arrow key: see the comments before changing how they are read. |
| `Sources/MagicPad/Trackpads.swift` | Fingers, from the private MultitouchSupport framework |
| `Sources/MagicPad/SettingsWindow.swift`, `TrackpadScene.swift`, `Stage.swift` | The Settings window with its two tabs. In Controls, which this file also calls the Controls window, the trackpad and the arsenal, and what its Try button starts. The code and this file call that Practice. |
| `Sources/MagicPad/Keyboard.swift` | The faded keyboard above the trackpad in Controls, so that it is clear what the trackpad is, and where the user chooses which keys to hold: a click turns one on or off, those that are on are lit, and the text below the trackpad says what a click does. Only the keys that can be chosen say what they are. It is smaller than it would be next to a real trackpad, always, so that all of them are in the window. The user chose that over a row of keys in General and a keyboard that only zoomed out after a click. The space bar is one key shorter than on a real one, so that the others can be larger. No key looks like glass. While one of them is held, soft white light runs from it through the gaps between the keys. |
| `Sources/MagicPad/GeneralPage.swift` | The tabs, and the page General with the switches. The user doesn't want settings in the menu: new ones belong here, with a demo above the switch. Only the keys to hold are in Controls, on the keyboard. |
| `Sources/MagicPad/SettingDemos.swift` | Those demos: a finger that isn't there uses the app's own trackpad, slider and popup of Switch Apps, through `ControlBoard`. The user wants them to change by themselves when the app does. So never draw something for them that the app has already, and let the finger go on until something has happened, not to a fixed place. They never stop, which the user chose, but have at most 60 pictures a second, all at the same time: `DemoClock` moves everything, and `DemoBeat` makes SwiftUI's springs wait for it, which would otherwise go on at 120 in between. Drawing them with fewer pixels took the graphics processor longer, and was blurry. |
| `Sources/MagicPad/Plate.swift` | How a control looks: a plate of glass on top of the trackpad |
| `Sources/MagicPad/ControlRegion.swift`, `ControlSymbols.swift` | What lights up in a control for each gesture, and the symbols |
| `Sources/MagicPad/ControlFace.swift` | What is on the plate and shows how to use it: a knob on a slider, one of the parts of a divided slider, cards to swipe through, or a key to press. The knob shows the real level, which `ControlsWindow` asks for once a second while it is open. |
| `Sources/MagicPad/ControlMover.swift`, `ControlItem.swift`, `PadCanvas.swift` | Moving, resizing and turning controls, dragging them on and off, and flying back to their tile |
| `Sources/MagicPad/Arsenal.swift` | The panel with all controls, next to the trackpad. What is on the trackpad leaves its place there empty. |
| `Sources/MagicPad/Glass.swift`, `LiveBlur.swift` | Glass and blur |
| `Sources/MagicPad/Updater.swift`, `UpdateBubble.swift`, `UpdateNotification.swift` | Check for Updates |
| `assets/install.sh` | Puts a finished MagicPad in the place of the installed one, if its signature is right, and brings the old one back if the new one doesn't keep running. `build.sh` puts it inside MagicPad's program for the updater, and `build-run.sh --install` runs it too. |
| `release/release.py`, `sign.swift` | Builds, signs and publishes a release, see below |
| `release/attacks` | Tries to get what the user has allowed MagicPad. Every release has to withstand it. |
| `Sources/MagicPad/SystemInfo.swift` | What Copy for Agent says about the Mac when an update fails, and a perf file about any Mac |
| `Sources/MagicPad/PerformanceRecorder.swift`, `RecorderCard.swift` | Record Performance: when it reads the counters, the file, and the card in General. While it records, the icon in the menu bar has a red dot, which the user wants, and a click on it ends that, so there is nothing new in the menu. Then the Finder shows the file, because the user wants to copy it there and paste it into a new thread, and not have it on the clipboard. |
| `Sources/MagicPad/ResourceMeter.swift`, `LayerCensus.swift` | What it reads: processor, graphics processor and energy, and what is expensive to draw in MagicPad's windows |
| `Sources/MagicPadCore/PerformanceReport.swift`, `CallTree.swift` | The perf file, and what is left of `sample`'s output without all the waiting |

- It has to build with Apple's command line tools alone, without Xcode, and run on macOS 13 or later. Put newer
  features behind `#if compiler(>=6.2)` and `#available(macOS 26.0, *)`.
- Never use `@State`. In the tools for macOS 27 it is a macro whose plugin only comes with Xcode, so nobody without Xcode can build it.
  0.2.5 had this mistake. Keep such values in `TrackpadModel`. Be just as careful with any other `@` or `#` that isn't used here yet.
- A new control needs a case in `ControlKind` (its raw value is saved, so never change it), a symbol in `ControlSymbols.swift`, a line in
  `ControlActions.swift`, and room in the arsenal, whose height is fixed in `WindowLayout`. Under a button there is room for two short lines. A new gesture needs a type like `SwipeGesture`, a case in `GestureKind`,
  and what the compiler then asks for: something that lights up and something in `ControlFace.swift`.
- A lifted finger isn't the end: a control that did something stays open until the key is let go (`isOpen` in `PadGesture`), and the next finger goes on
  with it. `GestureEvent.lifted` is the finger, `ended` is the key. What should only happen once, like choosing from a list, belongs to the end. The trackpad reports nothing
  without a finger, so `SlideTracker.check()` looks at the key meanwhile.
- A finger on another control takes over from what is open. Only the queue keeps all fingers while a song below the first one is chosen: going through it takes
  several fingers, and one that came down on Songs closed it, which looked like a bug to the user.
- The arsenal is drawn twice, in the window and in the full screen that grows out of it. So it has no state of its own, only what is in `TrackpadModel`.
- Show a panel that belongs in every space with `showInEverySpace()`. `.canJoinAllSpaces` alone isn't enough: on the user's Mac it left out
  apps that were in full screen before MagicPad started. The test Mac doesn't do that, so `spaces.py` can't catch it there unless that option is taken out.
  It then lies above everything, also menus and notifications. So `PermissionGuide`, which stays open for a while, doesn't use it.
- The Settings window has an empty toolbar, which only moves the buttons that close it down to the middle of the tabs, and makes its corners rounder.
- Don't rely on `NSPopover` closing itself (`.transient`): while another app is the active one, it misses clicks. `UpdateBubble` watches for clicks itself.
- Nothing may ask for a permission, with one exception that the user chose: Show Windows in Switch Apps, which is off at first. It needs
  Accessibility, and Screen Recording for pictures, without which the windows are drawings. Only `PermissionGuide` asks for them, after a click on one of its buttons. It
  comes up by itself once as an offer, and while windows are turned on but not allowed. Not Now turns them off, so that nobody is asked again. After that, only the badge on Switch Apps in the Controls window says so. Private frameworks are fine, if a missing function only turns off its control.
- Since macOS 27.3, Accessibility is only for apps like screen readers. Others need System & App Protection Override, either for all apps, after a red warning
  with five things to confirm, or only for apps that the user adds one by one (Choose Apps). The user wants new apps to work by themselves, so the panel leads to the first.
  `AXIsProcessTrusted()` is already true if one app is allowed, and the others then answer nothing. So `AppWindows` asks for all apps and for each one, with constants
  that it looks up by name. It never talks to an app that is set to Ask First, because macOS would interrupt the user each time. The test Mac has macOS 26, so there this
  is only pretended: `defaults write local.magicpad.<name> needsOverride -bool true`, and `accessibility:some` in `pretend`.
- macOS only lets apps with the Accessibility permission bring a single window of another app to the front. Without it,
  `_SLPSSetFrontProcessWithOptions` with a window's number only brings its app to the front, `SLPSPostEventRecordTo` fails with 1002,
  and windows have no titles. `SLSOrderWindow` fails with 1000. What works without it is Apple's own overview of an app's windows (`CoreDockSendNotification` with
  `com.apple.expose.front.awake`), but then the user has to click one. Even `sudo` can't give the permission.
- MagicPad's own panels have no title, and `AppSwitcher` leaves out its windows without one. Otherwise MagicPad would be an app in the row while such a panel is open.
- Trying to read another app's windows puts MagicPad in the list under Accessibility without a question. For Screen Recording there is no such way:
  macOS opens its own question the first time, and only that adds MagicPad to the list. Two of these questions would cover each other, so `PermissionGuide` waits for the first.
- A program that is running may not hear that it was just allowed to record the screen, and since macOS 27.3 also not that it may control other apps. So `Permissions.swift` starts a second
  MagicPad with `--is-allowed`, which only answers that and quits. If that one may do more, the panel offers a restart. The test Mac has macOS 26, so there this can only be checked for the screen.
- macOS gives what the user has allowed MagicPad to every app that fits the requirement in its signature. In a release, that is the identifier and the certificate, whose
  SHA-1 is `ReleaseCertificate` in `Info.plist`, and that the version isn't older than `PermissionsSince`. If one of the first two changes, macOS forgets the permissions, and installed copies refuse the update. So never change them. `build.sh`
  only signs with the identifier, which any program can use, so never allow such a copy anything on the user's Mac.
- Whoever gets into MagicPad gets what the user has allowed it: the screen, and since macOS 27.3 everything. So:
  - Never save pictures or titles of windows, and never print them outside `#if DEV_BUILD`: anyone can start MagicPad with `--debug`.
  - Keep the hardened runtime in `build.sh`. Without it, any program can load code into MagicPad.
  - What an app starts with `Process` counts as that app and gets its permissions, also if someone has exchanged the file. So never use it: `Program` is for everything, also for Apple's programs.
  - macOS doesn't stop other programs from changing the files in MagicPad.app, not even in Applications, and the permissions stay. Only the program itself is safe, because macOS
    ends it when it gets to a part that was changed. So never run a script from the app or trust a file in it. What decides something belongs in `Sealed`.
  - Never open a picture, or anything else that comes from outside and isn't plain text, in MagicPad itself. Any website that plays something decides what its cover is. Use `Pictures`.
  - Old versions have the right certificate too. If one had a hole that gives away the permissions, raise `PermissionsSince` to the version that closes it. Then macOS doesn't take older ones
    for MagicPad any more. The user has to allow it again once, so only do it for that. 0.12.0 did, because before it, a changed `install.sh` got everything.
  - Check a new way to attack in `release/attacks`, with a control that shows that the attack works on something that isn't protected.
  - The user decided that updates are built and signed on this PC and not on their Mac: a program that runs there as the user could change the source during a build.
    The key of the certificate is in `~/.magicpad` on this PC, encrypted for the Windows user and with a password that only the user knows. Never ask for it in the chat, and never copy the key anywhere, print it, or put it in the project, on GitHub or in a file on the Mac.
  - `install.sh` trusts nothing about a download but its signature, and then checks that its version is the promised one, because an old release has the right signature too.
    The hash in the release finds damaged downloads. It can't stop someone who can change the release, because that person can change the hash as well.
  - macOS remembers the requirement from when the user allowed something. What was allowed for a MagicPad without the certificate (up to 0.8.0) counts for its name alone, and before
    `PermissionsSince` for all old versions. So `install.sh` resets it once, and the new version does it itself when it starts, for updates that an older `install.sh` has done.
- macOS says that a minimized window is a dialog (`AXDialog`). An app doesn't list its windows in other spaces: the user, who has most apps in full screen, saw none at all because of that.
  `AppWindows` remembers those that it has seen once, and raising one of them goes to its space. For one that it has never seen, `makeMain` tells the app about a click on it,
  and then its main window is that one. Apps only do that while they aren't in front, so MagicPad steps in front of them for 30 ms.
- Switch only once. While macOS is on its way from one space to another, it ignores the next switch now and then.
- Take no pictures of windows from the moment something comes to the front: on the beta of macOS 27.4, that froze the whole Mac for users of AltTab.
- Responsiveness is the point of this app. The path from finger to volume never waits for the main thread. A call to
  the audio system can take longer than the time between two finger reports, so never make one on the main thread. If something falls
  behind, it skips to the latest state and never works through a queue of old ones.
- `NSRunningApplication` looks like it knows its own number, name and kind, but asks another process for them. That takes milliseconds, and
  hundreds of them while an app is starting. So `AppSwitcher.App` asks once, and never on the main thread or with the lock during a slide.
- What changes with every finger movement goes in its own small `Live` object or directly into a layer, not in a `@Published` property of
  `TrackpadModel`: that redraws the whole scene. While an item on the trackpad is dragged, only its `look` changes. `resting`, which the full screen
  shows, follows when it is let go.
- `build.sh` calls the compiler directly, because `swift build` processes Apple's frameworks again for every new folder. The first build on a
  Mac still has to, later ones take seconds. Updaters up to 0.8.0 run
  `build-run.sh --install <app>` from the source of the new release and wait for the line that starts with "Built ", so keep both.
- Every blur, shadow, mask, masked gradient and group with an opacity is drawn into pictures of its own, again for each picture on the screen in which something
  moves near it, also if it never changes itself. Keep what stays the same with `drawnOnce()` (`Glass.swift`), which cuts off what reaches past its frame by more
  than `edge`. Never use it for glass, or for what changes while it moves: then it is drawn again each time. There, cut the shape itself (`CutLine`), or use a
  corner radius instead of a mask (`LiquidBody`). In 0.14.0, pointing at a control in Controls took 430 of these pictures for each frame, and now it is about 50.
- Animations: `Stage` draws each part once and hands the movement to Core Animation. Never lay out or redraw per
  frame. That is what made Practice stutter before.
- Things only tests need (`--window`, `--update`, `UPDATE_FROM`) go inside `#if DEV_BUILD`. `DEV_BUILD=1 bash build.sh`
  turns them on.

## Performance recordings

A file called `MagicPad-perf-….md` is from Record Performance on the user's Mac. It shows what takes resources there, which the test Mac can't. To work with one:

1. Start with "What stands out". Compare each scene with "Nothing", and go by the graphics processor's time and not only by its percentage.
2. WindowServer draws the glass. So if it is busy, look at the pieces of blur and their sizes in that scene: a large one that is hardly visible costs as much as one that is. A blur is drawn again whenever
   something behind it or in it changes. Then look at what moves: views with many frames, and animations without an end.
3. If MagicPad's own processor time is high, go by the functions. `???` is code of Apple's that has no names.
4. Change it, check with `sim` that it looks the same, and compare how much both versions have to draw: `python sim.py run <name> <scene> --times` says how many passes and pixels
   Core Animation takes for each frame, and `SIM_ENV=PASSES=1` in front lists them by size. That is the same each time, with `retina` in the scene as on the user's Mac. To find
   out what a pass is for, take one thing out. Times and percentages on the test Mac say little, because its graphics card changes its speed all the time.
   `rectest.py` still shows whether recording works.
5. Tell the user which number should go down, and ask for a new recording. Only that shows whether it did.

- A scene gets its name from `scene` in `Overlay`, `AppRow`, `QueueDrawer`, `PermissionGuide` and `SettingsWindow`. Something new that can be on the screen needs one too, in `prepareRecorder` in `AppDelegate.swift`.
- Anything that moves by itself for every picture has to use `Ticker`, or its frames are missing in the file.
- The file must not have anything private in it: no titles, songs, names of apps or pictures. It stays in `~/Library/Logs/MagicPad`, where any program can read it.
- Watts come from Apple's private IOReport, which only Macs with Apple silicon fill in. The test Mac doesn't, so there they are always missing.
  Since macOS 27, those of the processor stand still for apps without a private entitlement, so the file leaves them out.

## Build and run on a Mac

```sh
bash build-run.sh            # build and start
bash build-run.sh --install  # download the finished release of this version and put it in Applications
bash build-run.sh --debug    # print what it sees
swift test                   # unit tests, needs Xcode
```

## Check

Run this after every change. It takes 3 to 8 seconds and needs no lock, because nothing appears on the test Mac's screen:

```sh
python sim/check.py        # the unit tests, and only the checks that the change affects
python sim/check.py all    # all of them, once before a commit
```

- It uses the whole app in the simulation (see below), with fingers, clicks and keys. Waiting takes no time there, and the result doesn't depend on how busy the Mac is.
- It knows from the last complete run which lines each group of checks uses, so nobody has to choose. That is in `build/reach.json` of the main folder, for all worktrees.
- The checks are in `sim/checks/checks.py`. A new feature gets one for each thing that a person would notice, not for every case: rules about areas and gestures
  belong in the unit tests. Keep a group under two seconds, and plant the mistake once to see that the check finds it.
- If one fails, `build/check` has a picture of that moment. It is never only bad luck: the same code gives the same result.
- **Live tests are the exception.** What talks to macOS is replaced in the simulation, so check.py says at the end which live test a change needs (`Only live: ...`).
  Run those and no others. All of them only run before a release, which also shows whether the simulation still behaves like a real Mac.

## Test live on the Windows PC

The PC has a virtual Mac ([WSM](https://github.com/mxhm11cr/WSM)). The test scripts are in `build/livetest`, which git
ignores, so they exist only on that PC. Run them from that folder in Git Bash. They need Python with Pillow, and ffmpeg.

1. **Is the Mac on?** `./m.sh uptime` runs a command on it. If there is no answer, start `F:\WSM\bin\wsmd.exe` hidden and
   wait for the Mac to start. If it doesn't within a minute, run `F:\WSM\bin\wsmlaunch.exe com.apple.finder`. After a restart of the Mac, run `bash helpers.sh` once: its `/tmp` is empty then.
2. **Build** (about 10 seconds): `bash try.sh <name> <project folder>` builds `~/t/<name>` there: a dev build whose fingers come from a
   script instead of a trackpad. Its app id and `/tmp` files have the name in them, so sessions with different names don't disturb each other.
3. **Test**, but only what `sim/check.py` asks for: `python fast2.py <project folder> <name>` runs the live checks and the unit tests, one after another.
   Builds and simulations at the same time make them fail for no reason. To run only
   some, put their names first: `python fast2.py arsenal keep <project folder> <name>`. A script of your own starts with `Rig` in `rig.py`,
   which waits for its turn on the screen, points, drags, uses fingers and takes stills. `shelfedge.py` is an example. `anim.py` takes stills in the
   middle of the animations. For changed animations, `bash slow.sh <project folder>` builds a copy called `slow` whose animations take 6 times
   as long, and `python pickup.py slow dark` takes stills of dragging a control out of the arsenal, letting go and dragging it back.
   Before a release, also run `bash tools27.sh <project folder>`: it builds as if with the tools for macOS 27, which the test Mac doesn't have.
   `bash turn.sh python settest.py <name> dark` checks the tabs of the Settings window and the switches in General.
   `bash turn.sh python triggertest.py <name>` checks choosing the keys to hold, with real key presses (parts: `choose`, `control`, `function`). Nothing can press fn there, so that part only checks that arrows and F keys don't count as fn.
   `bash turn.sh python rectest.py <name> dark` checks Record Performance: the button, the red dot on the icon, the Finder, and whether what is in the file can be true. It keeps the file as `p/rec-<name>.md`. Parts: `desktop`, `window`, `limit`.
   For Queue, `python nowsmd.py python queuetest.py <name>` checks it with `vmtest/fakespotify.py` in place of Spotify, which the test Mac doesn't have. `queuetest.py <name> <file>` uses a queue from a file. `queuestay.py <name>` checks that it stays open when a finger comes down on another control. `bash turn.sh python covertest.py <name>` checks covers, with real ones from the internet, and a false Spotify.
   For Switch Apps, `switchtest.py`, `switchedge.py` and `switchspace.py` check with real apps what ends up in front. `python nowsmd.py python switchtouch.py <name>` checks that the row is there as soon as a finger touches. `switchfull.py` checks that the row is there over apps in full screen. `switchglass.py <name> dark` takes stills of the popup while the finger moves. `bash snapslow.sh <project folder>`, then `python snapslow.py snapslow dark`, takes them with the popup 8 times slower.
   `python nowsmd.py python windowtest.py <name>` checks the windows in Switch Apps with real windows (parts: `windows`, `more`, `off`, `short`). `bash snapslow.sh <project folder> <name>`, then
   `python nowsmd.py python windowglass.py <name> dark slow`, takes stills of how they open and how the glass flies up. `stickyglass.py` does the same with closer steps of how the glass sticks and flows. The copy has to be allowed under Accessibility and Screen Recording on the test Mac, once for each
   name (`win` is). `bash turn.sh python windowspaces.py win` checks windows in other spaces (parts: `minimized`, `spread`), and `dockwindow.py win` that nothing switches before the key is let go. `winrig.py` starts it so that macOS sees it as an app of its own. An app started through ssh counts as ssh.
   `bash turn.sh python permtest.py <name> offer` checks the panel for their permissions (parts, under a minute each: `offer`, `menu`, `settings`, `restart`, `full` for an app in full screen). It pretends what macOS allows:
   `defaults write local.magicpad.<name> pretend "accessibility screenRecording:restart"`, or `none`, only in dev builds. In `settings`, the buttons and System Settings are real. That resets the permissions of the copy, so don't use `win`. `bash turn.sh python badgetest.py <name>` checks the badge in the same way.
   While the key is held, what a control opened stays there. So in a script, let go of the key between two things that have nothing to do with each other.
   `python nowsmd.py python staytest.py <name>` checks that itself (parts: `levels`, `apps`).
   `switchperf.py build <project folder> <name>`, then `switchperf.py run <name> <other name>`, measures how long it takes, also compared with an older copy.
   After changes to what MagicPad starts, opens or allows, run the attacks: in the folder with the source on the test Mac, `bash release/attacks/attacks.sh build/MagicPad.app` (about 15 seconds, without the screen).
4. **Test updating**, if that changed: `python relprep.py <project folder>`, then `python reltest.py film` (about 30 and 90 seconds). It updates from good downloads and from ones
   that are damaged, signed by someone else, too old or crash, and from 0.8.0 and 0.11.0, by clicking. All of that uses local files and a key of its own. `film` also writes `p/rel-update.mp4`.

   For the popup, `python notchshots.py <name> dark notch` takes stills. `bash notchslow.sh <project folder>`, then
   `python notchslow.py dark notch`, shows it 8 times slower: opening, folding up, the next song and closing. The test Mac has no notch. These scripts pretend one
   (`defaults write <app> notch -array <width> <height>`, only in dev builds) and draw it into the pictures. What moves behind it can't be seen on a real one either.

5. **Test the "Updated" notification**, if that changed: `python notif.py allow` and `deny`.
6. **Test closing the update bubble**, if that changed: `python bubble.py message <name>` and `python bubble.py update <name>` (under a minute each).
7. **Test the popup over apps in full screen**, if that changed: `python spaces.py <name> before high window` (about a minute). The parts are listed in the script.

Good to know:

- All sessions share that Mac, its screen and `build/livetest`. `rig.lock` in that folder says that the screen is in use. Never run two
  tests or films at once: both then give wrong results. In another worktree, work with a copy of the scripts, and check that nobody else uses the Mac: a copy has a lock of its own.
  `bash turn.sh python <test>` waits for its turn first and then runs it with `nowsmd.py`, whose 100 seconds otherwise include the waiting.
- The Mac sometimes clicks a window by itself, which ends Practice or brings another app to the front. That is not a bug in MagicPad. Close
  Finder's windows first, or run the test with `python nowsmd.py python <test>`, which pauses WSM's service meanwhile.
- Don't control other apps with `osascript`: it opens a permission question and waits forever. Click through `vnc.py` instead.
- Quitting an app while macOS asks to allow its notifications counts as "no". The bubble then shows the message instead.

## Simulate

`sim` makes videos of the interface without playing it: MagicPad's own views run with a clock that jumps from frame to frame, and
Core Animation draws them into pictures instead of onto a screen, with real Liquid Glass and blur. Use it first for anything about looks and animations.
Nothing appears on the test Mac's screen, so it needs no lock, and sessions can use it at the same time. It works from any worktree and simulates that one.
But together, they may not run more than about four scenes at once: with many more, QEMU needed 8.5 GB, and WSM shut the Mac down.
So with several agents, give them one queue for it, and look at the memory of `qemu-system-x86_64` first. Crashes of a simulation (exit 139) under such a load say nothing.

```sh
cd sim
python sim.py build <name>                              # 5 to 25 seconds
python sim.py run <name> volume apps windows practice controls  # all at once, 1 to 7 seconds each; videos and stills in build/sim
python sim.py sheet ../build/sim/<name>-volume.mp4 3.5 4.2  # every frame between two times in one picture
```

- Use `--fps 30` while trying things out: it saves about a quarter to a third of the time. Use 60, the default, for the final check and for every video the user gets.
  Mistakes are often only one frame long, and 30 leaves out every second one.
- `--slow 8` is slow motion without another build, `--look light`, `--height 480` for a smaller video, `--out <folder>`.
- `touch` rests a finger on Switch Apps, lifts it, and slides from there both ways, with the key let go in between.
- `queue` goes through the queue, plays a song, moves one and throws one away. `queuewindow` adds the control and tries it. `queuestays` puts the next finger down on other controls. `nonotch` shows the popups on a screen that has no notch.
  `notch 190 32` in a script gives the screen a notch.
- `windows` goes down to the windows of an app in Switch Apps and up again. The shape there is best checked with `--slow 4` and `sheet`.
- `preview` goes through the large windows in the middle of the screen: step by step, very fast there and back, and through the windows of an app.
- `permissions` goes from the first use of Switch Apps through the panel for its permissions to the windows. `override` is the same since macOS 27.3. In other scenes, everything is allowed. `badge` shows the badge in the Controls window and the drop with its text that is pulled out of it.
- `settings` goes through the tabs of the Settings window, and what the demos in General play with each switch off and on.
- `idlegeneral` leaves General alone, where only the demos move. With `--times --fps 120`, as on the user's Mac, it has to draw about every second frame (`drawn`) and not nearly all.
- `choosekeys` clicks keys on the keyboard in Controls to turn them on and off, also the last one, which stays on, and slides with the new one.
- `recording` records the performance in General. The numbers in the graph are made up there.
- `keys` holds the left Option key, then the right one, then goes from one to the other, on the keyboard in Controls and during a slide.
- `rest` shows the popup when a finger only touches a slider, and taps on it.
- `close` shows how the popup closes after a slide, a quick tap and a quick swipe.
- `skip` shows how the arrows sprint when songs are skipped, at the end 4 times slower. `sim/scenes/skips.swift` has the same close up, also with a long name (`long`), without a notch (`plain`) and
  without a song (`unknown`), and with a second swipe while the arrows run (`hasty`, `early`).
- `stay` shows what stays when the finger lifts, on a screen with a notch: sliding on, swipes, Switch Apps, and letting go of the key.
- A scene is a text file in `sim/scenes` with steps like `open`, `move tile:brightness .4`, `press`, `touch .2 .9` and `slide .7 .9 .8`. `python sim.py help` lists them.
  To show a single view, or a design that isn't in the app yet, write a scene in Swift, like `sim/scenes/example.swift`.
- `sim/scenes/popups.swift` shows the popup with and without a notch: `python sim.py build popups scenes/popups.swift`, then
  `python sim.py run popups notch plain late lateplain`. In the last two, the cover arrives after the song. The songs are in `sim/fake/NowPlaying.swift`.
- `python sim.py` explains the rest, and what it can't show: shadows of windows, the update bubble, and whether a real Mac is fast enough.
- What talks to the Mac, like the volume or the trackpad, is replaced by the files in `sim/fake`. If such a file changes in the app, change its fake one in the
  same commit, or `sim.py build` fails.
- `sim/kit` is the simulation itself: `clock.c` the time, `FakeWindows.swift` windows, the pointer and keys, `Recorder.swift` drawing and the video, `Script.swift` the steps.
- `sim/check.py` uses the same simulation without drawing it. `sim/kit/Driver.swift` takes its steps, and `Unpainted.swift` keeps SwiftUI from painting what nobody looks at.

## Film

| Command | Films |
|---|---|
| `python film.py glass dark "Big Sur.madesktop"` | The window, Practice and a slide (about 20 seconds) |
| `python filmcontrols.py <name> dark` (or `light`) | From the menu: adding controls, making one tall, dragging one off, Practice with a slide, a press and a swipe, and a press on the desktop (about a minute). It leaves Night Shift off. |
| `python filmturn.py <name> dark` (or `light`) | The switch for the direction: turning a slider, the songs and a tall control, Practice, and a slide up on the desktop (about 40 seconds). `turntest.py <name>` tests it. |
| `bash turn.sh python filmset.py <name> dark` (or `light`) | The Settings window: from the menu to General, both switches with their demos, and on the desktop how the popup closes after a slide, a tap and a swipe (about 50 seconds) |
| `bash turn.sh python filmtrigger.py <name> dark` (or `light`) | Choosing the keys to hold: from the menu to the keyboard, and on the desktop a slide with one that is on and one that is off (about 35 seconds) |
| `bash turn.sh python filmrec.py <name> dark` (or `light`) | Record Performance: from the menu to General, recording, slides and Switch Apps on the desktop, stopping with the icon in the menu bar, and the file in the Finder (about 40 seconds) |
| `python nowsmd.py python filmswitch.py <name> dark` (or `light`) | Switch Apps: adding it, and on the desktop going through all apps, back and forth between two, and to the left (about 40 seconds) |
| `python nowsmd.py python filmcompare.py take <name> dark`, for two copies, then `python filmcompare.py join <name> <title> <name> <title> dark` | The popup of Switch Apps in two versions next to each other, with the same finger (about 20 seconds). It says how long the recorder stalled. |
| `python nowsmd.py python filmwindows.py win dark` (or `light`) | The windows in Switch Apps: through the apps, down to the windows of one, across, up again and on to another app, with a pretended notch (about 25 seconds). `-zoom.mp4` shows the popup enlarged. |
| `bash turn.sh python filmperm.py <name> dark` (or `light`) | The panel for the permissions of these windows, from the first use of Switch Apps, with the real System Settings (about 35 seconds). That the switches there get turned on is pretended. |
| `bash turn.sh python filmbadge.py <name> dark` (or `light`) | The badge on Switch Apps: dragging the control on, the bubble, Allow, and how the badge changes (about 30 seconds) |
| `python filmplay.py dark` (or `light`) | Tapping to pause and play, and a slide right after (about 20 seconds). `-zoom.mp4` also shows the popup enlarged, `-sheet.png` its steps. |
| `bash notchslow.sh <project folder> 5 notchfilm`, then `python filmnotch.py dark notch` | The popup: volume, pause, play, songs (about 90 seconds). It films a copy that is 5 times slower and plays that 5 times faster, because the recorder gets too few pictures. |
| `python filmspaces.py <name> dark` (or `light`) | The popup on the desktop and in two apps that were in full screen before MagicPad started (about 25 seconds) |
| `python bubble.py film <name>` | Every way to close the update bubble, and hiding the progress (about 45 seconds). Writes `p/bubble.mp4`. |

- `film.py`, `filmplay.py` and `perf.sh` use the copy in `~/t/live`, which `./pushbuild.sh` builds.
- **Record films at 480p.** `vnc.py` does that by itself. Stills and screenshots stay in full quality. To enlarge a part, cut it out of the full picture
  (`record` has `zoom` for that), not out of the small film.
- Films and stills land in `build/livetest/p`. Copy the good ones to `build/proof/<feature>`.
- For something new, write a script like `reltest.py`: `vnc.py` has `record`, `stop`, `glide`, `click`, `key` and `still`.
  The pointer isn't part of the picture, so draw it in as those scripts do.
- The recorder gets about 12 pictures a second. Don't judge smoothness by a film: measure it with `mkperf.sh` and `perf.sh`,
  and dragging in the window with `dragperf.sh <project folder>`.
- Show the film in the reply, with its full path, so that it can be played there.

## Release

The app offers an update when the newest GitHub release has a higher version than its own, downloads its `MagicPad.zip` and installs it if hash and signature are right.
Always release with the script. A release made by hand has no signed app, and nobody could update to it.

1. Raise `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`. Test, commit, and get it into master on GitHub.
2. Write what is new for users into a file, and run `python release/release.py publish X.Y.Z <file>` (about a minute). It builds the commit for both kinds of Mac on the test Mac, signs it, checks
   it, and publishes it with a card that has the SHA-256 of the download, the fingerprint of the certificate and the commit. Then it downloads it again and compares.
   Before that, it runs all attacks in `release/attacks` on the finished app, and stops if one works. A window on the PC asks the user for the password of the key.
   `python release/release.py try X.Y.Z` does the same with the files as they are, without publishing.
3. Check that updating to it works: `bash updcheck.sh X.Y.Z` updates an older copy from GitHub on the test Mac without clicks or a film. One line about it in the reply is enough,
   together with the SHA-256.

If the key is gone, use `python release/release.py restore <backup>`. Never make a new one: installed copies would refuse every update, and the user would have to install MagicPad again and
allow everything once more. The app is built with the tools of the test Mac (macOS 26), and its part for Apple silicon can't run there.
