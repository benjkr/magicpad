import AppKit
import MagicPadCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let jumpKey = "jumpsToFinger"
    private static let controlsKey = "controls"
    /// What versions with only a volume area and a song area saved.
    private static let areaKeys = (volume: "volumeArea", songs: "songArea")

    private let debug = CommandLine.arguments.contains("--debug")
    private let overlay = Overlay()
    private let appRow = AppRow()
    private lazy var guide = PermissionGuide()
    private let queueDrawer = QueueDrawer()
    private var controlsWindow: ControlsWindow?
    private lazy var tracker = SlideTracker(debug: debug)
    private let pointer = PointerLock()
    /// Keeps macOS from slowing MagicPad down while none of its windows are visible, which is nearly
    /// always. The Mac can still go to sleep.
    private let staysResponsive = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Reacting to the trackpad")
    /// One touch plays or pauses at most once, even if it is seen both as a tap and as a click.
    private var hasPressed = false
    /// The control that was touched last.
    private var touched = ControlKind.volume
    /// The volume as of the latest slide, or nil when the output has no volume control.
    private var volume: Double?

    private var statusItem: NSStatusItem?
    private var updater: Updater?
    private let trackpadItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let jumpItem = NSMenuItem(
        title: "Jump to Finger Position", action: #selector(AppDelegate.toggleJump), keyEquivalent: "")
    private let windowsItem = NSMenuItem(
        title: "Show Windows in Switch Apps", action: #selector(AppDelegate.toggleWindows), keyEquivalent: "")
    private let updateItem = NSMenuItem(
        title: "", action: #selector(AppDelegate.checkForUpdates), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        tracker.jumpsToFinger = UserDefaults.standard.bool(forKey: Self.jumpKey)
        _ = guide
        tracker.controls = savedControls
        prepareControls()
        buildMenu()
        SongQueue.shared.onFailure = { [weak self] readout in
            self?.queueDrawer.vanish()
            self?.show(readout)
        }
        pointer.onPress = { [weak self] in self?.press() }

        tracker.onReport = { [weak self] report in
            MainActor.assumeIsolated { self?.show(report) }
        }
        tracker.start()
        if debug { print("MagicPad: \(Trackpads.count) trackpad(s) found") }

        #if DEV_BUILD
        // Lets tests open the window without going through the menu bar.
        if CommandLine.arguments.contains("--window") { showControls() }
        if CommandLine.arguments.contains("--update") { updater?.check() }
        #endif

        Trackpads.watchForNewTrackpads { [weak self] in self?.restartSoon() }
        MediaControl.prepare()
        NowPlaying.shared.start()
        overlay.warmUp()
        appRow.warmUp()
        // Touch reports stop after sleep until the trackpad is started again.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(restartSoon), name: NSWorkspace.didWakeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        pointer.release()
        guide.remember()
    }

    // MARK: Sliding

    /// Shows what the fingers did. The volume itself is already on its way by now.
    private func show(_ report: SlideTracker.Report) {
        for event in report.events {
            switch event {
            case .began(let kind):
                touched = kind
                hasPressed = !kind.canPress
                pointer.engage()
                switch kind.gesture {
                case .choose: break
                // Both come out of the notch.
                case .list: overlay.hide(after: 0)
                default:
                    queueDrawer.shut()
                    overlay.prepare()
                }
                checkSlide(after: SlideTracker.quietLimit)
            case .found(let kind, let level):
                if kind == .volume { volume = level }
                // Where it is, before the finger moves. If it lifts without moving, this goes again.
                if let level { overlay.touch(kind, level) }
            case .changed(let kind, let level):
                // A click right after a slide isn't a press.
                hasPressed = true
                if kind == .volume { volume = level }
                overlay.show(.level(kind, level))
            case .missing(let kind):
                let readout = kind == .queue ? SongQueue.shared.missing : kind.missing
                if debug { print("popup: \(readout.text)") }
                overlay.show(.message(readout))
            case .skipped(.songs, let skip):
                overlay.show(.skip(skip))
            case .skipped(let kind, let skip):
                ControlActions.swipe(kind, skip) { [weak self] in self?.show($0) }
            case .reached(let entries, let reach, let windows, let part):
                appRow.show(entries, reach, windows, part)
            case .opened(let songs):
                queueDrawer.open(songs)
            case .went(let place):
                queueDrawer.show(place)
            case .did(let action):
                queueDrawer.did(action)
            case .finished(let action):
                queueDrawer.finish(action)
            case .lifted(let wasTap):
                overlay.untouch()
                checkSlide(after: SlideTracker.keyInterval)
                pointer.release()
                appRow.letGo()
                controlsWindow?.slideEnded()
                if wasTap { press() }
            case .ended:
                cancelCheck()
                pointer.release()
                overlay.hide()
                appRow.hide()
                controlsWindow?.slideEnded()
                if touched == .apps {
                    guide.switchAppsClosed { [weak self] in self.map { $0.tracker.isActive || $0.pointer.staysFrozen } ?? true }
                }
            }
        }
        pointer.hold()

        guard tracker.reportsTouches, let controlsWindow else { return }
        guard controlsWindow.isVisible else {
            tracker.reportsTouches = false
            return
        }
        for (device, touches) in report.touches {
            controlsWindow.update(device: device, touches: touches, slide: report.slide)
        }
    }

    /// Shows what a press or a swipe did.
    private func show(_ readout: Readout?) {
        guard let readout else { return }
        if debug { print("popup: \(readout.text)") }
        // A slide may have started in the meantime.
        guard !tracker.isMoving else { return }
        overlay.show(.message(readout))
        if !tracker.isActive { overlay.hide() }
    }

    /// For a tap or a click on a control.
    private func press() {
        guard !hasPressed, !tracker.isMoving, !tracker.isOutside else { return }
        hasPressed = true
        tracker.keepOpen()
        switch touched {
        case .volume, .position, .playPause: playOrPause()
        default:
            if debug { print("press: \(touched)") }
            ControlActions.press(touched) { [weak self] in self?.show($0) }
        }
    }

    private func playOrPause() {
        if debug { print("play/pause") }
        // The volume folds up into the symbol, but only if this was the volume.
        let volume = touched == .volume ? volume : nil
        MediaControl.togglePlayPause { [weak self] isPlaying in
            guard let self else { return }
            if debug { print("now playing: \(isPlaying.map(String.init) ?? "unknown")") }
            // A slide may have started in the meantime.
            guard !tracker.isMoving else { return }
            overlay.show(.playback(isPlaying: isPlaying, volume: volume))
            if !tracker.isActive { overlay.hide() }
        }
    }

    /// Closes everything when the key is let go without a finger on the trackpad, and never leaves the pointer locked if the
    /// trackpad goes quiet or disconnects.
    @objc private func checkSlide() {
        if let time = tracker.check() { checkSlide(after: time) }
    }

    /// Also while a menu is open.
    private func checkSlide(after delay: Double) {
        cancelCheck()
        perform(#selector(checkSlide as () -> Void), with: nil, afterDelay: delay, inModes: [.common])
    }

    private func cancelCheck() {
        NSObject.cancelPreviousPerformRequests(
            withTarget: self, selector: #selector(checkSlide as () -> Void), object: nil)
    }

    // MARK: Controls

    private var savedControls: [Control] {
        let defaults = UserDefaults.standard
        if let saved = defaults.dictionary(forKey: Self.controlsKey) {
            return Control.load(saved.compactMapValues { $0 as? [Double] })
        }
        return Control.load(
            volumeArea: defaults.array(forKey: Self.areaKeys.volume) as? [Double],
            songArea: defaults.array(forKey: Self.areaKeys.songs) as? [Double])
    }

    /// Gets ready what would make the first use slow.
    private func prepareControls() {
        let kinds = Set(tracker.controls.map(\.kind))
        ControlActions.prepare(kinds)
        if kinds.contains(.queue) { queueDrawer.warmUp() }
    }

    private func makeControlsWindow() -> ControlsWindow {
        let model = TrackpadModel(controls: tracker.controls)
        model.onChange = { [weak self] controls in
            self?.tracker.controls = controls
            UserDefaults.standard.set(Control.save(controls), forKey: Self.controlsKey)
            self?.prepareControls()
        }
        return ControlsWindow(model: model, guide: guide)
    }

    // MARK: Trackpad changes

    /// Waits a moment, because a trackpad is not ready the instant it connects or wakes.
    @objc private func restartSoon() {
        NSObject.cancelPreviousPerformRequests(
            withTarget: self, selector: #selector(restartNow), object: nil)
        perform(#selector(restartNow), with: nil, afterDelay: 2)
    }

    @objc private func restartNow() {
        tracker.cancel()
        Trackpads.restart()
        controlsWindow?.clear()
    }

    // MARK: Menu

    private func buildMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarIcon.make()

        let menu = NSMenu()
        menu.delegate = self
        jumpItem.target = self
        windowsItem.target = self
        updateItem.target = self
        let controlsItem = NSMenuItem(
            title: "Arrange Controls…", action: #selector(showControls), keyEquivalent: "")
        controlsItem.target = self
        menu.addItem(trackpadItem)
        menu.addItem(.separator())
        menu.addItem(controlsItem)
        menu.addItem(jumpItem)
        menu.addItem(windowsItem)
        menu.addItem(.separator())
        menu.addItem(updateItem)
        let quitItem = NSMenuItem(
            title: "Quit MagicPad", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
        // macOS 26 gives Quit an icon by itself, and items without one would not line up with it.
        for (item, symbol) in [
            (controlsItem, "rectangle.topthird.inset.filled"), (jumpItem, "hand.point.up.left"),
            (windowsItem, "macwindow.on.rectangle"),
            (updateItem, "arrow.down.circle"), (quitItem, "xmark.rectangle"),
        ] {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            // macOS 27 hides the icons of menu items unless they ask for .visible, which is 1. Set by
            // name, because the command line tools on that Mac can be older and not know it yet.
            if item.responds(to: NSSelectorFromString("setPreferredImageVisibility:")) {
                item.setValue(1, forKey: "preferredImageVisibility")
            }
        }
        item.menu = menu
        statusItem = item
        updater = Updater(item: item)
    }

    func menuWillOpen(_ menu: NSMenu) {
        trackpadItem.title = Trackpads.count == 0 ? "No trackpad found" : usage
        jumpItem.state = tracker.jumpsToFinger ? .on : .off
        windowsItem.isHidden = !tracker.controls.contains { $0.kind == .apps }
        // A dash while it is turned on, but not allowed in macOS.
        windowsItem.state = !AppSwitcher.shared.showsWindows ? .off : Permission.accessibility.state == .allowed ? .on : .mixed
        updateItem.title = updater?.menuTitle ?? ""
    }

    private var usage: String {
        let kinds = tracker.controls.map(\.kind)
        if kinds.isEmpty { return "No controls on the trackpad" }
        return Set(kinds) == Set(Control.standard.map(\.kind))
            ? "Hold right ⌥, then slide for volume, press to pause or swipe for songs"
            : "Hold right ⌥, then use your \(kinds.count == 1 ? "control" : "\(kinds.count) controls")"
    }

    @objc private func showControls() {
        let window = controlsWindow ?? makeControlsWindow()
        window.onPractice = { [weak self] in self?.pointer.staysFrozen = $0 }
        controlsWindow = window
        window.show()
        tracker.reportsTouches = true
    }

    @objc private func checkForUpdates() { updater?.check() }

    /// If it is on but not allowed, this opens the panel for that again.
    @objc private func toggleWindows() { guide.choose(windowsItem.state != .on) }

    @objc private func toggleJump() {
        tracker.jumpsToFinger.toggle()
        UserDefaults.standard.set(tracker.jumpsToFinger, forKey: Self.jumpKey)
    }
}
