import CoreGraphics

/// The keys that turn the trackpad into controls while one of them is held. Reading their state takes no permission and
/// almost no time.
enum OptionKeys {
    /// A key, and the bit that marks it in the modifier flags, where the usual one for Option doesn't say which it is.
    private static let left: (key: CGKeyCode, flag: UInt64) = (58, 0x20), right: (key: CGKeyCode, flag: UInt64) = (61, 0x40)

    static var isLeftHeld: Bool { isHeld(left) }
    static var isRightHeld: Bool { isHeld(right) }
    static var isHeld: Bool { isRightHeld || isLeftHeld }

    private static func isHeld(_ option: (key: CGKeyCode, flag: UInt64)) -> Bool {
        CGEventSource.keyState(.combinedSessionState, key: option.key)
            || CGEventSource.flagsState(.combinedSessionState).rawValue & option.flag != 0
    }
}
