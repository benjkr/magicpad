import Foundation

/// The light under the keys.
///
/// This does the same as the slider in Control Center. If the Mac adjusts the light to the room by itself, it
/// goes on doing that, starting from the new level.
final class KeyboardLight: LevelControl, @unchecked Sendable {
    /// Made when it is first needed, because that takes a moment.
    private lazy var client = CoreBrightness.type("KeyboardBrightnessClient").map {
        unsafeBitCast($0.init(), to: KeyboardClient.self)
    }
    private var keyboard: UInt64?

    init() { super.init(name: "keyboardLight") }

    /// Nil without a keyboard that has a light.
    override func read() -> Double? {
        keyboard = nil
        guard let list = client?.copyKeyboardBacklightIDs?()?.takeRetainedValue() as? [NSNumber],
              let id = list.first?.uint64Value,
              // It is negative when the Mac doesn't know.
              let level = client?.brightness?(forKeyboard: id), level >= 0
        else { return nil }
        keyboard = id
        return min(Double(level), 1)
    }

    override func write(_ level: Double) {
        if let keyboard { _ = client?.setBrightness?(Float(level), forKeyboard: keyboard) }
    }
}

/// What is used of the private class `KeyboardBrightnessClient`. Everything is optional, so that calling
/// something that another version of macOS doesn't have does nothing.
@objc private protocol KeyboardClient {
    @objc optional func copyKeyboardBacklightIDs() -> Unmanaged<AnyObject>?
    @objc(brightnessForKeyboard:) optional func brightness(forKeyboard id: UInt64) -> Float
    @objc(setBrightness:forKeyboard:) optional func setBrightness(_ level: Float, forKeyboard id: UInt64) -> Bool
}

/// The private framework behind the keyboard light and Night Shift.
enum CoreBrightness {
    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)

    /// One of its classes, or nil if this version of macOS doesn't have it.
    static func type(_ name: String) -> NSObject.Type? {
        library == nil ? nil : NSClassFromString(name) as? NSObject.Type
    }
}
