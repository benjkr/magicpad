import AppKit
import ApplicationServices
import MagicPadCore

/// The single windows of other apps.
///
/// macOS only tells their titles, and only brings one of them to the front, if the user allows MagicPad to use
/// Accessibility. This is the only thing that needs a permission, and it is off until it is turned on in the menu.
/// The app itself has to answer, so never call this on the main thread or on the trackpad's.
enum AppWindows {
    struct Window: Equatable, @unchecked Sendable {
        let id: UInt32
        let title: String
        let size: CGSize
        let isMinimized: Bool
        fileprivate let element: AXUIElement
    }

    /// How long to wait for an app that hangs, in seconds.
    private static let patience: Float = 0.25

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Opens macOS's question, unless it is already allowed.
    static func askForPermission() {
        // The constant for this isn't safe to use from every thread, says the compiler. This is what is in it.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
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
