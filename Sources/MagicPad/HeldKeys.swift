import CoreGraphics
import Foundation
import MagicPadCore

/// Which of the keys are held that can turn the trackpad into controls. Reading their state takes no permission and almost no time.
enum HeldKeys {
    /// Those that the user chose. Holding one of them is enough.
    static var chosen: Set<TriggerKey> {
        get { lock.withLock { keys } }
        set { lock.withLock { keys = newValue } }
    }
    private static let lock = NSLock()
    private static var keys = TriggerKey.standard

    static var isHeld: Bool { !chosen.isDisjoint(with: all) }

    static var all: Set<TriggerKey> {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        var held = Set(sides.filter { flags.rawValue & $0.value != 0 }.keys)
        // Not every keyboard says which side it is.
        if flags.contains(.maskAlternate), held.isDisjoint(with: [.leftOption, .rightOption]) { held.insert(.leftOption) }
        if flags.contains(.maskCommand), held.isDisjoint(with: [.leftCommand, .rightCommand]) { held.insert(.leftCommand) }
        // Only larger keyboards have a right one, so it doesn't matter which it is.
        if flags.contains(.maskControl) { held.insert(.control) }
        if isFunctionHeld(flags) { held.insert(.function) }
        return held
    }

    /// The bits that say which side a key is on, where the usual ones don't. The numbers of the keys can't be used for that:
    /// macOS also gives the one of the left key for the right one.
    private static let sides: [TriggerKey: UInt64] = [
        .leftOption: 0x20, .rightOption: 0x40, .leftCommand: 0x8, .rightCommand: 0x10,
    ]

    /// The arrows and keys like F5 set the bit of fn too, and it stays there after them. It is only fn if a key like it was the
    /// last one that did something.
    private static func isFunctionHeld(_ flags: CGEventFlags) -> Bool {
        if CGEventSource.keyState(.combinedSessionState, key: 63) { return true }
        guard flags.contains(.maskSecondaryFn) else { return false }
        let time = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
        return time(.flagsChanged) < min(time(.keyDown), time(.keyUp))
    }
}
