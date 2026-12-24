import AppKit
import MagicPadCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let jumpKey = "jumpsToFinger"
    private static let areaKey = "volumeArea"
    /// Virtual key code of the right Option key.
    private static let rightOptionKey: CGKeyCode = 61
    /// Bit that marks the right Option key, as opposed to the left one, in the modifier flags.
    private static let rightOptionFlag: UInt64 = 0x40

    private let debug = CommandLine.arguments.contains("--debug")
    private let overlay = Overlay()
    private var areaWindow: TrackpadAreaWindow?
    private var strip = VolumeStrip()
    private let pointer = PointerLock()
    private var activeDevice: UInt?
    /// Whether the current output accepted a volume when the slide began.
    private var hasVolume = false
    private var lastSetLevel = -1.0
    /// One touch plays or pauses at most once, even if it is seen both as a tap and as a click.
    private var hasPressed = false

    private var statusItem: NSStatusItem?
    private var updater: Updater?
    private let trackpadItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let jumpItem = NSMenuItem(
        title: "Jump to Finger Position", action: #selector(AppDelegate.toggleJump), keyEquivalent: "")
    private let updateItem = NSMenuItem(
        title: "", action: #selector(AppDelegate.checkForUpdates), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        strip.jumpsToFinger = UserDefaults.standard.bool(forKey: Self.jumpKey)
        if let saved = UserDefaults.standard.array(forKey: Self.areaKey) as? [Double], saved.count == 3 {
            strip.area = VolumeArea(left: saved[0], right: saved[1], bottom: saved[2])
        }
        buildMenu()
        pointer.onPress = { [weak self] in self?.press() }

        Trackpads.onFrame = { [weak self] device, touches in
            self?.handle(device: device, touches: touches)
            self?.pointer.hold()
            self?.updateAreaWindow(device: device, touches: touches)
        }
        Trackpads.restart()
        if debug { print("MagicPad: \(Trackpads.count) trackpad(s) found") }

        #if DEV_BUILD
        // Lets tests open the window without going through the menu bar.
        if CommandLine.arguments.contains("--window") { showArea() }
        if CommandLine.arguments.contains("--update") { updater?.check() }
        #endif

        Trackpads.watchForNewTrackpads { [weak self] in self?.restartSoon() }
        // Touch reports stop after sleep until the trackpad is started again.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(restartSoon), name: NSWorkspace.didWakeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        pointer.release()
    }

    // MARK: Sliding

    private var isTriggerHeld: Bool {
        CGEventSource.keyState(.combinedSessionState, key: Self.rightOptionKey)
            || CGEventSource.flagsState(.combinedSessionState).rawValue & Self.rightOptionFlag != 0
    }

    private func handle(device: UInt, touches: [Touch]) {
        if let activeDevice, activeDevice != device { return }
        let held = isTriggerHeld
        if debug { print("right option: \(held)  touches: \(touches)") }

        let time = ProcessInfo.processInfo.systemUptime
        let event = strip.update(touches: touches, triggerHeld: held, time: time) {
            let level = SystemVolume.level
            hasVolume = level != nil
            return level ?? 0
        }
        switch event {
        case .began:
            activeDevice = device
            lastSetLevel = -1
            hasPressed = false
            pointer.engage()
        case .changed(let level) where hasVolume:
            // Half-percent steps, plus the exact ends, are finer than anyone can hear.
            if abs(level - lastSetLevel) >= 0.005 || level == 0 || level == 1 {
                SystemVolume.set(level)
                lastSetLevel = level
                overlay.show(.volume(level))
            }
        case .ended(let wasTap):
            finish()
            if wasTap { press() }
            return
        default:
            break
        }

        if strip.isActive {
            if strip.isMoving && !hasVolume { overlay.show(.noVolumeControl) }
            // Never leave the pointer locked if the trackpad goes quiet or disconnects.
            NSObject.cancelPreviousPerformRequests(
                withTarget: self, selector: #selector(cancelSlide), object: nil)
            perform(#selector(cancelSlide), with: nil, afterDelay: 0.5)
        }
    }

    /// Plays or pauses, for a tap or a click in the volume area.
    private func press() {
        guard !hasPressed, !strip.isMoving else { return }
        hasPressed = true
        if debug { print("play/pause") }
        MediaControl.togglePlayPause()
        overlay.show(.playPause)
        overlay.hide()
    }

    private func updateAreaWindow(device: UInt, touches: [Touch]) {
        guard let areaWindow else { return }
        // While one trackpad is sliding, the other one is ignored here too.
        if let activeDevice, activeDevice != device { return }
        let slide = strip.touchID.map {
            TrackpadAreaWindow.Slide(touchID: $0, level: hasVolume ? strip.level : nil)
        }
        areaWindow.update(device: device, touches: touches, slide: slide)
    }

    @objc private func cancelSlide() {
        if strip.cancel() != nil { finish() }
    }

    private func finish() {
        NSObject.cancelPreviousPerformRequests(
            withTarget: self, selector: #selector(cancelSlide), object: nil)
        activeDevice = nil
        pointer.release()
        overlay.hide()
    }

    // MARK: Trackpad changes

    /// Waits a moment, because a trackpad is not ready the instant it connects or wakes.
    @objc private func restartSoon() {
        NSObject.cancelPreviousPerformRequests(
            withTarget: self, selector: #selector(restartNow), object: nil)
        perform(#selector(restartNow), with: nil, afterDelay: 2)
    }

    @objc private func restartNow() {
        cancelSlide()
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
        }
        item.menu = menu
        statusItem = item
        updater = item.button.map(Updater.init)
    }

    func menuWillOpen(_ menu: NSMenu) {
        trackpadItem.title = Trackpads.count == 0
            ? "No trackpad found" : "Hold right ⌥, then slide for volume or press to play or pause"
        jumpItem.state = strip.jumpsToFinger ? .on : .off
        updateItem.title = updater?.menuTitle ?? ""
    }

    @objc private func showArea() {
        let window = areaWindow ?? TrackpadAreaWindow(area: strip.area) { [weak self] area in
            self?.strip.area = area
            UserDefaults.standard.set([area.left, area.right, area.bottom], forKey: Self.areaKey)
        }
        window.onPractice = { [weak self] in self?.pointer.staysFrozen = $0 }
        areaWindow = window
        window.show()
    }

    @objc private func checkForUpdates() { updater?.check() }

    @objc private func toggleJump() {
        strip.jumpsToFinger.toggle()
        UserDefaults.standard.set(strip.jumpsToFinger, forKey: Self.jumpKey)
    }
}
