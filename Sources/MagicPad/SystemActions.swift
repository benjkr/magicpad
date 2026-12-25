import AppKit
import IOKit.pwr_mgt

/// What the buttons do.
///
/// Apple has no public way for some of this that works without a permission. Those functions come from
/// private frameworks, and a button does nothing when its function is missing.
@MainActor
enum SystemActions {
    typealias Completion = @MainActor (Readout?) -> Void

    /// Most of these wait for another program, so none of them run on the main thread.
    nonisolated private static let queue = DispatchQueue(label: "MagicPad.actions", qos: .userInteractive)

    // MARK: Dark Mode

    private typealias GetTheme = @convention(c) () -> Bool
    private typealias SetTheme = @convention(c) (Int32) -> Void
    nonisolated private static let skyLight = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    nonisolated private static let isDark: GetTheme? = function("SLSGetAppearanceThemeLegacy", in: skyLight)
    nonisolated private static let setDark: SetTheme? = function("SLSSetAppearanceThemeLegacy", in: skyLight)

    /// If the appearance is set to Auto, it stays that way: this lasts until the next sunrise or sunset,
    /// like the button in Control Center.
    static func toggleDarkMode(_ completion: @escaping Completion) {
        run(completion) {
            guard let isDark, let setDark else { return nil }
            let willBeDark = !isDark()
            setDark(willBeDark ? 1 : 0)
            return willBeDark
                ? Readout(symbol: "moon.fill", text: "Dark Mode")
                : Readout(symbol: "sun.max.fill", text: "Light Mode")
        }
    }

    // MARK: Staying on

    static func toggleKeepAwake(_ completion: @escaping Completion) {
        run(completion) {
            if let held = KeepAwake.assertion {
                IOPMAssertionRelease(held)
                KeepAwake.assertion = nil
                return Readout(symbol: "cup.and.saucer", text: "Keep Awake Off")
            }
            var new = IOPMAssertionID(0)
            guard IOPMAssertionCreateWithName(
                kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "MagicPad keeps the Mac awake" as CFString, &new) == kIOReturnSuccess else { return nil }
            KeepAwake.assertion = new
            return Readout(symbol: "cup.and.saucer.fill", text: "Keep Awake On")
        }
    }

    // MARK: Locking and turning off

    private typealias LockScreen = @convention(c) () -> Int32
    nonisolated private static let lock: LockScreen? = function(
        "SACLockScreenImmediate", in: "/System/Library/PrivateFrameworks/login.framework/login")

    static func lockScreen(_ completion: @escaping Completion) {
        run(completion) {
            _ = lock?()
            return nil
        }
    }

    /// How long nothing may be touched before the display turns off, and when it does so anyway.
    private static let quiet = 0.4, patience = 5.0

    /// Anything the user does turns the display on again, also lifting the finger or letting go of
    /// Option. So this waits until that has happened.
    static func turnDisplayOff(_ completion: @escaping Completion) {
        completion(nil)
        turnDisplayOff(before: ProcessInfo.processInfo.systemUptime + patience)
    }

    private static func turnDisplayOff(before end: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
        let isHolding = NSEvent.pressedMouseButtons != 0
            || !NSEvent.modifierFlags.intersection([.option, .command, .control, .shift]).isEmpty
        guard now >= end || (!isHolding && idle >= quiet) else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                MainActor.assumeIsolated { turnDisplayOff(before: end) }
            }
            return
        }
        queue.async {
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            tool.arguments = ["displaysleepnow"]
            tool.standardOutput = FileHandle.nullDevice
            try? tool.run()
        }
    }

    // MARK: Windows

    private typealias TellDock = @convention(c) (CFString, Int32) -> Int32
    nonisolated private static let tellDock: TellDock? = function(
        "CoreDockSendNotification", in: "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")

    static func showMissionControl(_ completion: @escaping Completion) {
        run(completion) {
            tellDockOrOpen("com.apple.expose.awake", arguments: [])
            return nil
        }
    }

    static func showDesktop(_ completion: @escaping Completion) {
        run(completion) {
            tellDockOrOpen("com.apple.showdesktop.awake", arguments: ["1"])
            return nil
        }
    }

    /// The Dock shows both, and goes back when it is told again. Without a way to tell it, Apple's
    /// Mission Control app does, which shows the desktop when it gets a 1.
    nonisolated private static func tellDockOrOpen(_ message: String, arguments: [String]) {
        if let tellDock, tellDock(message as CFString, 0) == 0 { return }
        open("/System/Applications/Mission Control.app", arguments: arguments)
    }

    /// Screenshot itself takes the picture, so MagicPad doesn't need to be allowed to see the screen.
    static func openScreenshotTools(_ completion: @escaping Completion) {
        run(completion) {
            open("/System/Applications/Utilities/Screenshot.app")
            return nil
        }
    }

    // MARK: Helpers

    /// Does something on the queue and calls back on the main thread.
    private static func run(_ completion: @escaping Completion, _ work: @escaping @Sendable () -> Readout?) {
        queue.async {
            let readout = work()
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(readout) } }
        }
    }

    nonisolated private static func open(_ path: String, arguments: [String] = []) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration)
    }

    nonisolated private static func function<Function>(_ name: String, in library: String) -> Function? {
        guard let library = dlopen(library, RTLD_NOW), let address = dlsym(library, name) else { return nil }
        return unsafeBitCast(address, to: Function.self)
    }
}

private enum KeepAwake {
    /// What keeps the display on, only used on the queue. macOS lets go of it when MagicPad quits.
    static var assertion: IOPMAssertionID?
}
