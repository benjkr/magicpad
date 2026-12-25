import Foundation
import MagicPadCore

/// How warm Night Shift makes the colors. 0 is off.
final class NightShift: LevelControl, @unchecked Sendable {
    private static let type = CoreBrightness.type("CBBlueLightClient")
    /// Made when it is first needed, because that takes a moment.
    private lazy var client = Self.type.map { unsafeBitCast($0.init(), to: BlueLightClient.self) }
    private var isOn = false
    /// How warm it was before the slide, also when it was off.
    private var warmth: Float?

    init() { super.init(name: "nightShift") }

    /// Nil when this Mac doesn't have Night Shift.
    override func read() -> Double? {
        warmth = nil
        var strength: Float = 0
        guard let on = checkIsOn(), client?.getStrength?(&strength) == true else { return nil }
        isOn = on
        warmth = strength
        return on ? min(max(Double(strength), 0), 1) : 0
    }

    override func write(_ level: Double) {
        guard let warmth else { return }
        if level > 0 {
            // First the warmth, so that it doesn't turn on with the old one.
            _ = client?.setStrength?(Float(level), commit: true)
            if !isOn { isOn = client?.setEnabled?(true) == true }
        } else if isOn {
            isOn = client?.setEnabled?(false) != true
            // Otherwise it would be hardly warm at all when it is turned on again.
            _ = client?.setStrength?(warmth, commit: true)
        }
    }

    func toggle(_ completion: @escaping @MainActor (Readout?) -> Void) {
        perform { [self] in
            var readout = ControlKind.nightShift.missing
            if let wasOn = checkIsOn(), client?.setEnabled?(!wasOn) == true {
                readout = wasOn
                    ? Readout(symbol: "sunset", text: "Night Shift Off")
                    : Readout(symbol: "sunset.fill", text: "Night Shift On")
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(readout) } }
        }
    }

    /// Nil when this Mac doesn't have Night Shift.
    private func checkIsOn() -> Bool? {
        // This one belongs to the class instead of an object of it, which makes no difference for the call.
        guard let type = Self.type,
              unsafeBitCast(type as AnyObject, to: BlueLightClient.self).supportsBlueLightReduction?() == true
        else { return nil }
        // It fills in 40 bytes, and the second one says whether Night Shift is on right now. The rest is room
        // for what a newer macOS may add.
        var status = [UInt8](repeating: 0, count: 512)
        guard client?.getBlueLightStatus?(&status) == true else { return nil }
        return status[1] != 0
    }
}

/// What is used of the private class `CBBlueLightClient`. Everything is optional, so that calling something
/// that another version of macOS doesn't have does nothing.
@objc private protocol BlueLightClient {
    @objc optional func supportsBlueLightReduction() -> Bool
    @objc optional func getBlueLightStatus(_ status: UnsafeMutableRawPointer) -> Bool
    @objc optional func getStrength(_ strength: UnsafeMutablePointer<Float>) -> Bool
    @objc(setStrength:commit:) optional func setStrength(_ strength: Float, commit: Bool) -> Bool
    @objc optional func setEnabled(_ enabled: Bool) -> Bool
}
