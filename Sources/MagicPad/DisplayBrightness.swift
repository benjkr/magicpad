import CoreGraphics
import Darwin

/// The brightness of the display the pointer is on, or of another one if that one can't be changed.
///
/// There is no public API for this. The private DisplayServices framework is also what the brightness keys
/// and System Settings go through, so they always show the same level.
final class DisplayBrightness: LevelControl, @unchecked Sendable {
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let canChange = symbol("DisplayServicesCanChangeBrightness", CanChange.self)
    private static let get = symbol("DisplayServicesGetBrightness", Get.self)
    private static let set = symbol("DisplayServicesSetBrightness", Set.self)

    /// What the slide changes, also when the pointer moves on to another display.
    private var display: CGDirectDisplayID?

    init() { super.init(name: "brightness") }

    /// Nil when no display can be changed, as with most external ones.
    override func read() -> Double? {
        display = nil
        guard let canChange = Self.canChange, let get = Self.get, Self.set != nil else { return nil }
        for candidate in Self.displays where canChange(candidate) {
            var level: Float = 0
            guard get(candidate, &level) == 0 else { continue }
            display = candidate
            return min(max(Double(level), 0), 1)
        }
        return nil
    }

    override func write(_ level: Double) {
        if let display { _ = Self.set?(display, Float(level)) }
    }

    /// All displays, beginning with the one the pointer is on.
    private static var displays: [CGDirectDisplayID] {
        var found = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        var displays: [CGDirectDisplayID] = []
        if let pointer = CGEvent(source: nil)?.location,
           CGGetDisplaysWithPoint(pointer, 16, &found, &count) == .success {
            displays = Array(found.prefix(Int(count)))
        }
        if CGGetOnlineDisplayList(16, &found, &count) == .success {
            displays += found.prefix(Int(count)).filter { !displays.contains($0) }
        }
        return displays
    }

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        guard let library, let address = dlsym(library, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }
}
