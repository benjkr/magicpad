import AppKit
import MagicPadCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let jumpKey = "jumpsToFinger"
    private static let areaKey = "volumeArea"

    private let debug = CommandLine.arguments.contains("--debug")
    private let overlay = Overlay()
    private var areaWindow: TrackpadAreaWindow?
    private lazy var tracker = SlideTracker(debug: debug)
    private let pointer = PointerLock()
    /// Keeps macOS from slowing MagicPad down while none of its windows are visible, which is nearly
    /// always. The Mac can still go to sleep.
    private let staysResponsive = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Reacting to the trackpad")
    /// One touch plays or pauses at most once, even if it is seen both as a tap and as a click.
    private var hasPressed = false
    /// The volume as of the latest slide, or nil when the output has no volume control.
    private var volume: Double?

    private var statusItem: NSStatusItem?
    private var updater: Updater?
    private let trackpadItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let jumpItem = NSMenuItem(
        title: "Jump to Finger Position", action: #selector(AppDelegate.toggleJump), keyEquivalent: "")
    private let updateItem = NSMenuItem(
        title: "", action: #selector(AppDelegate.checkForUpdates), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        tracker.jumpsToFinger = UserDefaults.standard.bool(forKey: Self.jumpKey)
        if let saved = UserDefaults.standard.array(forKey: Self.areaKey) as? [Double],
            let area = PadArea(saved: saved) {
            tracker.area = area
        }
        buildMenu()
        pointer.onPress = { [weak self] in self?.press() }

        tracker.onReport = { [weak self] report in
            MainActor.assumeIsolated { self?.show(report) }
        }
        tracker.start()
        if debug { print("MagicPad: \(Trackpads.count) trackpad(s) found") }

        #if DEV_BUILD
        // Lets tests open the window without going through the menu bar.
        if CommandLine.arguments.contains("--window") { showArea() }
        if CommandLine.arguments.contains("--update") { updater?.check() }
        #endif

        Trackpads.watchForNewTrackpads { [weak self] in self?.restartSoon() }
        MediaControl.prepare()
        overlay.warmUp()
        // Touch reports stop after sleep until the trackpad is started again.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(restartSoon), name: NSWorkspace.didWakeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        pointer.release()
    }

    // MARK: Sliding

    /// Shows what the fingers did. The volume itself is already on its way by now.
    private func show(_ report: SlideTracker.Report) {
        for event in report.events {
            switch event {
            case .began:
                hasPressed = false
                pointer.engage()
                overlay.prepare()
                checkSlide(after: SlideTracker.quietLimit)
            case .found(let level):
                volume = level
            case .changed(let level):
                volume = level
                overlay.show(.volume(level))
            case .noVolumeControl:
                overlay.show(.noVolumeControl)
            case .ended(let wasTap):
                NSObject.cancelPreviousPerformRequests(
                    withTarget: self, selector: #selector(checkSlide as () -> Void), object: nil)
                pointer.release()
                overlay.hide()
                if wasTap { press() }
            }
        }
        pointer.hold()

        guard tracker.reportsTouches, let areaWindow else { return }
        guard areaWindow.isVisible else {
            tracker.reportsTouches = false
            return
        }
        for (device, touches) in report.touches {
            areaWindow.update(device: device, touches: touches, slide: report.slide)
        }
    }

    /// Plays or pauses, for a tap or a click in the volume area.
    private func press() {
        guard !hasPressed, !tracker.isMoving else { return }
        hasPressed = true
        if debug { print("play/pause") }
        MediaControl.togglePlayPause { [weak self] isPlaying in
            guard let self else { return }
            if debug { print("now playing: \(isPlaying.map(String.init) ?? "unknown")") }
            // A slide may have started in the meantime.
            guard !tracker.isMoving else { return }
            overlay.show(.playback(isPlaying: isPlaying, volume: volume))
            overlay.hide()
        }
    }

    /// Never leaves the pointer locked if the trackpad goes quiet or disconnects.
    @objc private func checkSlide() {
        if let time = tracker.cancelIfQuiet() { checkSlide(after: time) }
    }

    private func checkSlide(after delay: Double) {
        perform(#selector(checkSlide as () -> Void), with: nil, afterDelay: delay)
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
        areaWindow?.clear()
    }

    // MARK: Menu

    private func buildMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarIcon.make()

        let menu = NSMenu()
        menu.delegate = self
        jumpItem.target = self
        updateItem.target = self
        let areaItem = NSMenuItem(
            title: "Trackpad Area…", action: #selector(showArea), keyEquivalent: "")
        areaItem.target = self
        menu.addItem(trackpadItem)
        menu.addItem(.separator())
        menu.addItem(areaItem)
        menu.addItem(jumpItem)
        menu.addItem(.separator())
        menu.addItem(updateItem)
        let quitItem = NSMenuItem(
            title: "Quit MagicPad", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
        // macOS 26 gives Quit an icon by itself, and items without one would not line up with it.
        for (item, symbol) in [
            (areaItem, "rectangle.topthird.inset.filled"), (jumpItem, "hand.point.up.left"),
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
        updater = item.button.map(Updater.init)
    }

    func menuWillOpen(_ menu: NSMenu) {
        trackpadItem.title = Trackpads.count == 0
            ? "No trackpad found" : "Hold right ⌥, then slide for volume or press to play or pause"
        jumpItem.state = tracker.jumpsToFinger ? .on : .off
        updateItem.title = updater?.menuTitle ?? ""
    }

    @objc private func showArea() {
        let window = areaWindow ?? TrackpadAreaWindow(area: tracker.area) { [weak self] area in
            self?.tracker.area = area
            UserDefaults.standard.set(area.saved, forKey: Self.areaKey)
        }
        window.onPractice = { [weak self] in self?.pointer.staysFrozen = $0 }
        areaWindow = window
        window.show()
        tracker.reportsTouches = true
    }

    @objc private func checkForUpdates() { updater?.check() }

    @objc private func toggleJump() {
        tracker.jumpsToFinger.toggle()
        UserDefaults.standard.set(tracker.jumpsToFinger, forKey: Self.jumpKey)
    }
}
