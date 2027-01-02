import AppKit
import MagicPadCore

// What MagicPad finds in a simulation instead of a Mac: everything answers at once, and nothing on the real Mac changes.
// These have the same names as the real ones, whose files are left out.

enum Fake {
    static var levels: [String: Double] = ["volume": 0.5, "brightness": 0.7, "keyboardLight": 0.4, "microphone": 0.6, "nightShift": 0.3]
    static var switches: Set<String> = []
    static var isPlaying = true
    /// What the player was told, in the words of the one in the live tests.
    static var music = ["PLAYING"]
    static var elapsed = 80.0, duration = 240.0
    static var heldKeys: Set<TriggerKey> = []

    static func flip(_ name: String) -> Bool {
        if switches.remove(name) != nil { return false }
        switches.insert(name)
        return true
    }

    /// Always one turn of the main thread later, like the real ones.
    static func answer(_ completion: @escaping @MainActor (Readout?) -> Void, _ readout: Readout?) {
        DispatchQueue.main.async { MainActor.assumeIsolated { completion(readout) } }
    }
}

enum HeldKeys {
    static var chosen = TriggerKey.standard
    static var isHeld: Bool { !chosen.isDisjoint(with: all) }
    static var all: Set<TriggerKey> { Fake.heldKeys }
}

enum Trackpads {
    static var onFrame: ((UInt, [Touch]) -> Void)?
    static let count = 1
    static let sizes: [UInt: CGSize] = [1: CGSize(width: 13000, height: 8100)]
    static func restart() {}
    static func watchForNewTrackpads(_ handler: @escaping () -> Void) {}
}

@MainActor
final class PointerLock: NSObject {
    private(set) static weak var shared: PointerLock?
    var onPress: (() -> Void)?
    var staysFrozen = false
    private var isEngaged = false
    var isFrozen: Bool { isEngaged || staysFrozen }
    /// What catches clicks, from the top left.
    private(set) var shield: CGRect?
    override init() {
        super.init()
        Self.shared = self
    }
    func engage() {
        guard !isEngaged else { return }
        isEngaged = true
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        shield = CGRect(x: Sim.shared.pointer.x - 20, y: Sim.shared.pointer.y - 20, width: 40, height: 40)
    }
    func hold() {}
    func release() {
        guard isEngaged else { return }
        isEngaged = false
        perform(#selector(lower), with: nil, afterDelay: 0.4)
    }
    @objc private func lower() { shield = nil }
}

@MainActor
enum OwnSpace { static func take(_ window: NSWindow) {} }

extension NSPanel {
    func liesOverEverything() { level = .screenSaver }
    func showInEverySpace() { orderFrontRegardless() }
}

class FakeLevel: LevelControl, @unchecked Sendable {
    let key: String
    init(_ key: String) { self.key = key; super.init(name: key) }
    override func read() -> Double? { Fake.levels[key] }
    override func write(_ level: Double) { Fake.levels[key] = level }
}

final class DisplayBrightness: FakeLevel, @unchecked Sendable { init() { super.init("brightness") } }
final class KeyboardLight: FakeLevel, @unchecked Sendable { init() { super.init("keyboardLight") } }
final class SystemVolume: FakeLevel, @unchecked Sendable {
    init() { super.init("volume") }
    func toggleMute(_ completion: @escaping @MainActor (Readout?) -> Void) {
        Fake.answer(completion, Fake.flip("mute")
            ? Readout(symbol: "speaker.slash.fill", text: "Sound Off") : Readout(symbol: "speaker.wave.3.fill", text: "Sound On"))
    }
}
final class Microphone: FakeLevel, @unchecked Sendable {
    init() { super.init("microphone") }
    func toggleMute(_ completion: @escaping @MainActor (Readout?) -> Void) {
        Fake.answer(completion, Fake.flip("microphone")
            ? Readout(symbol: "mic.slash.fill", text: "Microphone Off") : Readout(symbol: "mic.fill", text: "Microphone On"))
    }
}
final class NightShift: FakeLevel, @unchecked Sendable {
    init() { super.init("nightShift") }
    func toggle(_ completion: @escaping @MainActor (Readout?) -> Void) {
        Fake.answer(completion, Fake.flip("nightShift")
            ? Readout(symbol: "sunset.fill", text: "Night Shift On") : Readout(symbol: "sunset", text: "Night Shift Off"))
    }
}

final class PlaybackState { struct Position: Equatable { var elapsed, duration, rate: Double } }

enum MediaControl {
    static func prepare() {}
    static func togglePlayPause(_ completion: @escaping @MainActor (Bool?) -> Void) {
        Fake.isPlaying.toggle()
        let isPlaying = Fake.isPlaying
        Fake.music.append(isPlaying ? "PLAYING" : "PAUSED")
        DispatchQueue.main.async { MainActor.assumeIsolated { completion(isPlaying) } }
    }
    static func skip(_ skip: Skip) {
        Fake.elapsed = 0
        Fake.music.append(skip == .next ? "NEXT" : "PREVIOUS")
        NowPlaying.shared.number.map { NowPlaying.shared.number = max(0, $0 + (skip == .next ? 1 : -1)) }
    }
    static func position() -> PlaybackState.Position? {
        .init(elapsed: Fake.elapsed, duration: Fake.duration, rate: Fake.isPlaying ? 1 : 0)
    }
    static func seek(to seconds: Double) { Fake.elapsed = seconds }
}

enum SoundOutput {
    private static var index = 0
    @MainActor
    static func go(_ skip: Skip, _ completion: @escaping @MainActor (Readout?) -> Void) {
        let outputs = [("laptopcomputer", "MacBook Pro Speakers"), ("airpodspro", "AirPods Pro"), ("display", "Studio Display")]
        index = (index + (skip == .next ? 1 : outputs.count - 1)) % outputs.count
        Fake.answer(completion, Readout(symbol: outputs[index].0, text: outputs[index].1))
    }
}

@MainActor
enum SystemActions {
    typealias Completion = @MainActor (Readout?) -> Void
    static func toggleDarkMode(_ completion: @escaping Completion) {
        let willBeDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .darkAqua
        Sim.setLook(isDark: willBeDark)
        Fake.answer(completion, willBeDark
            ? Readout(symbol: "moon.fill", text: "Dark Mode") : Readout(symbol: "sun.max.fill", text: "Light Mode"))
    }
    static func toggleKeepAwake(_ completion: @escaping Completion) {
        Fake.answer(completion, Fake.flip("keepAwake")
            ? Readout(symbol: "cup.and.saucer.fill", text: "Keep Awake On") : Readout(symbol: "cup.and.saucer", text: "Keep Awake Off"))
    }
    static func lockScreen(_ completion: @escaping Completion) { Fake.answer(completion, nil) }
    static func turnDisplayOff(_ completion: @escaping Completion) { completion(nil) }
    static func showMissionControl(_ completion: @escaping Completion) { Fake.answer(completion, nil) }
    static func showDesktop(_ completion: @escaping Completion) { Fake.answer(completion, nil) }
    static func openScreenshotTools(_ completion: @escaping Completion) { Fake.answer(completion, nil) }
}

