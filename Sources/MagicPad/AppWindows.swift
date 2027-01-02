import AppKit
import ApplicationServices
import MagicPadCore

/// The single windows of other apps.
///
/// macOS only tells their titles, and only brings one of them to the front, if the user allows MagicPad to use
/// Accessibility. This is the only thing that needs a permission, and it is off until the user turns it on. `PermissionGuide` asks.
/// Since macOS 27.3, that permission is called System & App Protection Override, and can also be for some apps only.
/// The app itself has to answer, so never call this on the main thread or on the trackpad's.
enum AppWindows {
    struct Window: Equatable, @unchecked Sendable {
        let id: UInt32
        let title: String
        let size: CGSize
        let isMinimized: Bool
        /// Whether it is in a space that wasn't shown when MagicPad looked.
        let isElsewhere: Bool
        /// Nil for one in another space that MagicPad has never seen in a space that was shown.
        fileprivate let element: AXUIElement?

        /// One that doesn't exist, for `WindowsDemo`.
        static func drawn(_ id: UInt32, _ title: String) -> Self {
            Self(id: id, title: title, size: CGSize(width: 640, height: 420), isMinimized: false, isElsewhere: false, element: nil)
        }
    }

    /// How long to wait for an app that hangs, in seconds.
    private static let patience: Float = 0.25

    static var state: PermissionState {
        guard AXIsProcessTrusted() else { return .missing }
        // Since macOS 27.3, that is also true if only a single app may be controlled.
        guard let override else { return .allowed }
        return isAllowed(override.allApps, override) ? .allowed : .someApps
    }

    /// Whether an app can be asked for its windows. False for one that is set to Ask First: macOS would interrupt the user with
    /// a question. This itself never asks the user anything.
    static func isAllowed(in bundle: String?) -> Bool {
        guard let override, state == .someApps else { return state == .allowed }
        return bundle.map { isAllowed($0 as CFString, override) } ?? false
    }

    /// Whether macOS has System & App Protection Override.
    static var needsOverride: Bool { override != nil }

    /// Puts MagicPad at the top of the menu of the + button there. This macOS shows no question for it.
    static func requestOverride() {
        guard let override else { return }
        _ = AXIsProcessTrustedWithOptions(
            [override.target: override.allApps, kAXTrustedCheckOptionPrompt.takeUnretainedValue(): kCFBooleanTrue!] as CFDictionary)
    }

    private typealias Override = (target: CFString, allApps: CFString)
    /// New in macOS 27.3. Looked up by name, because older command line tools don't know these.
    private static let override: Override? = {
        func constant(_ name: String) -> CFString? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)?.assumingMemoryBound(to: CFString.self).pointee
        }
        guard let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let allApps = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return (target, allApps)
    }()

    private static func isAllowed(_ target: CFString, _ override: Override) -> Bool {
        AXIsProcessTrustedWithOptions([override.target: target] as CFDictionary)
    }

    /// Those in all spaces and minimized ones, always in the same order: the oldest one first. `front` is the one that comes to the front with
    /// the app. Nil if the app doesn't answer. The app itself leaves out windows in other spaces, so those come from `hidden`, which are
    /// all of its windows that can't be seen now.
    static func windows(of id: pid_t, name: String, hidden: [ListedWindow]) -> (all: [Window], front: Int)? {
        let app = AXUIElementCreateApplication(id)
        AXUIElementSetMessagingTimeout(app, patience)
        guard let elements = value(kAXWindowsAttribute, of: app) as? [AXUIElement] else { return nil }
        // Also those that don't count as windows here, so that they aren't taken for ones in other spaces.
        let here = Dictionary(elements.map { (number(of: $0), $0) }) { first, _ in first }
        let others = hidden.filter { here[$0.id] == nil }
        let seen = lock.withLock { () -> [UInt32: AXUIElement] in
            let old = (Self.seen[id] ?? [:]).filter { one in others.contains { $0.id == one.key } }
            Self.seen[id] = old.merging(here) { $1 }
            return old
        }
        let windows = elements.compactMap { window($0, of: name) } + elsewhere(others, of: name, seen: seen)
        // They come in the order in which they lie on top of each other.
        let main = mainWindow(of: app)
        let front = windows.first { window in !window.isMinimized && main.map { isSame(window, $0) } ?? false }
            ?? windows.first { !$0.isMinimized } ?? windows.first
        let sorted = windows.enumerated().sorted { ($0.element.id, $0.offset) < ($1.element.id, $1.offset) }.map(\.element)
        return (sorted, sorted.firstIndex { $0 == front } ?? 0)
    }

    private static func elsewhere(_ hidden: [ListedWindow], of app: String, seen: [UInt32: AXUIElement]) -> [Window] {
        guard !hidden.isEmpty, let shown = Spaces.shown else { return [] }
        return hidden.filter { $0.isElsewhere(in: Spaces.of([$0.id]) ?? [], shown: shown) }.compactMap {
            // That one knows its title for sure, and what kind of window it is.
            if let element = seen[$0.id], value(kAXSubroleAttribute, of: element) != nil { return window(element, of: app, isElsewhere: true) }
            return Window(
                id: $0.id, title: WindowTitle.short($0.title, app: app), size: CGSize(width: $0.width, height: $0.height),
                isMinimized: false, isElsewhere: true, element: nil)
        }
    }

    private static let lock = NSLock()
    /// The windows of each app that were in a space that was shown at some point. The app doesn't list them once they are in another one, but
    /// they still answer.
    private static var seen: [pid_t: [UInt32: AXUIElement]] = [:]

    /// Call this when an app has quit.
    static func forget(_ id: pid_t) { lock.withLock { seen[id] = nil } }

    /// The front one of an app whose windows are of no kind that Accessibility knows. Only good for looking at it.
    static func plain(_ window: ListedWindow, of app: String) -> Window {
        Window(
            id: window.id, title: WindowTitle.short(window.title, app: app), size: CGSize(width: window.width, height: window.height),
            isMinimized: false, isElsewhere: false, element: nil)
    }

    private static func isSame(_ window: Window, _ element: AXUIElement) -> Bool {
        window.element.map { CFEqual($0, element) } ?? (window.id == number(of: element))
    }

    private static func mainWindow(of app: AXUIElement) -> AXUIElement? {
        value(kAXMainWindowAttribute, of: app).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }

    /// Call this first for one that is minimized.
    static func restore(_ window: Window) {
        guard window.isMinimized, let element = window.element else { return }
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    /// Its app has to be in front already. If the window is in another space, macOS goes there. False if that didn't work, which is so for
    /// one that MagicPad has never seen.
    @discardableResult
    static func bringToFront(_ window: Window) -> Bool {
        guard let element = window.element, AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success else { return false }
        // So that it is also the one that gets what is typed.
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        return true
    }

    /// The same after `makeMain`, which also works for one that MagicPad has never seen. False if the app didn't do it in time.
    static func bringMainToFront(_ window: Window, of id: pid_t) -> Bool {
        guard let element = found(window, of: id) else { return false }
        lock.withLock { seen[id, default: [:]][window.id] = element }
        return AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success
    }

    /// The app needs a moment until the window is its main one.
    private static func found(_ window: Window, of id: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(id), end = ProcessInfo.processInfo.systemUptime + Double(patience)
        AXUIElementSetMessagingTimeout(app, patience)
        repeat {
            if let main = mainWindow(of: app), number(of: main) == window.id {
                AXUIElementSetMessagingTimeout(main, patience)
                return main
            }
            usleep(5000)
        } while ProcessInfo.processInfo.systemUptime < end
        return nil
    }

    private typealias PostEvent = @convention(c) (UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt8>) -> Int32
    private static let postEvent: PostEvent? = {
        let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
        return dlsym(library, "SLPSPostEventRecordTo").map { unsafeBitCast($0, to: PostEvent.self) }
    }()

    /// Makes a window the main one of its app, whichever space it is in. Apps do that when someone clicks a window, so this tells the app about
    /// a click on it, at a place where there is nothing. It does nothing while the app is in front.
    static func makeMain(_ window: Window, of process: UInt64) {
        guard let postEvent, window.id != 0 else { return }
        var process = process, event = [UInt8](repeating: 0, count: 0xF8)
        event[0x04] = 0xF8
        event[0x3A] = 0x10
        for place in 0x20..<0x30 { event[place] = 0xFF }
        withUnsafeBytes(of: window.id.littleEndian) { for (index, byte) in $0.enumerated() { event[0x3C + index] = byte } }
        // Down and up.
        for kind: UInt8 in [1, 2] {
            event[0x08] = kind
            _ = postEvent(&process, &event)
        }
    }

    private static func window(_ element: AXUIElement, of app: String, isElsewhere: Bool = false) -> Window? {
        AXUIElementSetMessagingTimeout(element, patience)
        // All at once, because each question takes its time.
        let names = [kAXSubroleAttribute, kAXTitleAttribute, kAXSizeAttribute, kAXMinimizedAttribute]
        var found: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &found) == .success,
              let values = found as? [AnyObject], values.count == names.count,
              let kind = values[0] as? String
        else { return nil }
        let isMinimized = values[3] as? Bool ?? false
        // No palettes, sheets and the like. A minimized window says that it is a dialog.
        guard kind == kAXStandardWindowSubrole || isMinimized && kind == kAXDialogSubrole else { return nil }
        var size = CGSize.zero
        if CFGetTypeID(values[2]) == AXValueGetTypeID() { AXValueGetValue(values[2] as! AXValue, .cgSize, &size) }
        return Window(
            id: number(of: element), title: WindowTitle.short(values[1] as? String ?? "", app: app), size: size,
            isMinimized: isMinimized, isElsewhere: isElsewhere, element: element)
    }

    private static func value(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private typealias GetNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> AXError
    /// Private. Without it, they are in the order in which they lie on top of each other.
    private static let getNumber: GetNumber? = {
        let library = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
        return dlsym(library, "_AXUIElementGetWindow").map { unsafeBitCast($0, to: GetNumber.self) }
    }()

    private static func number(of element: AXUIElement) -> UInt32 {
        var number: UInt32 = 0
        _ = getNumber?(element, &number)
        return number
    }
}
