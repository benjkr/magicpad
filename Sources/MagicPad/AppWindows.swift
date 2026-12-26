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
        fileprivate let element: AXUIElement

        /// One that doesn't exist, for `WindowsDemo`.
        static func drawn(_ id: UInt32, _ title: String) -> Self {
            Self(id: id, title: title, size: CGSize(width: 640, height: 420), isMinimized: false, element: AXUIElementCreateSystemWide())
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

    /// Those in the space where the user is and minimized ones, always in the same order: the oldest one first. `front` is
    /// the one that comes to the front with the app. Nil if the app doesn't answer.
    static func windows(of id: pid_t, name: String) -> (all: [Window], front: Int)? {
        let app = AXUIElementCreateApplication(id)
        AXUIElementSetMessagingTimeout(app, patience)
        guard let elements = value(kAXWindowsAttribute, of: app) as? [AXUIElement] else { return nil }
        let windows = elements.compactMap { window($0, of: name) }
        // They come in the order in which they lie on top of each other.
        let main = value(kAXMainWindowAttribute, of: app)
        let front = windows.first { !$0.isMinimized && main != nil && CFEqual($0.element, main) }
            ?? windows.first { !$0.isMinimized } ?? windows.first
        let sorted = windows.enumerated().sorted { ($0.element.id, $0.offset) < ($1.element.id, $1.offset) }.map(\.element)
        return (sorted, sorted.firstIndex { $0 == front } ?? 0)
    }

    /// Its app has to be in front already.
    static func bringToFront(_ window: Window) {
        if window.isMinimized { AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        // So that it is also the one that gets what is typed.
        AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
    }

    private static func window(_ element: AXUIElement, of app: String) -> Window? {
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
            isMinimized: isMinimized, element: element)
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
