import CoreGraphics

/// The key that turns the top of the trackpad into a volume slider. Reading its state takes no
/// permission and almost no time.
enum RightOption {
    private static let key: CGKeyCode = 61
    /// Bit that marks the right Option key, as opposed to the left one, in the modifier flags.
    private static let flag: UInt64 = 0x40

    static var isHeld: Bool {
        CGEventSource.keyState(.combinedSessionState, key: key)
            || CGEventSource.flagsState(.combinedSessionState).rawValue & flag != 0
    }
}
