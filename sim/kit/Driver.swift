import AppKit
import MagicPadCore

/// Lets checks/app.py use the whole app from outside, one line at a time. The time stands still while it waits for the next line, so nothing
/// depends on how fast the Mac is at the moment.
@MainActor
final class Driver {
    private let sim: Sim
    private let delegate = AppDelegate()
    private var waitsUntil = 0.0
    private typealias Place = (time: Double, id: Int32, point: CGPoint?)
    private var fingers: [Place] = [], waiting: [[Place]] = [], began = 0.0, hadFingers = false

    /// The first line has what would be saved on a Mac.
    init(_ sim: Sim) {
        self.sim = sim
        let first = readLine().flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]
        guard let first else { fatalError("no settings") }
        // What macOS allows. Everything without this.
        if let allowed = first["allowed"] as? [String] {
            Permission.states = [:]
            allowed.compactMap(Permission.init).forEach { Permission.states[$0] = .allowed }
        }
        Saved.install(first.filter { $0.key != "allowed" })
        Unpainted.install()
        sim.pointer = CGPoint(x: 1700, y: 1000)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        sim.eachFrame { [self] in step($0) }
        sim.nextStep = { [self] in nextStep() }
    }

    private func step(_ time: Double) {
        while time >= waitsUntil - 1e-6 {
            guard let line = readLine() else {
                fputs(sim.report + "\n", stderr)
                exit(0)
            }
            let words = line.split(separator: " ").map(String.init)
            perform(words[0], Array(words.dropFirst()))
        }
        touch(time)
    }

    private func perform(_ step: String, _ words: [String]) {
        let numbers = words.compactMap(Double.init)
        switch step {
        case "sleep": waitsUntil += numbers[0]
        case "pointer":
            let place = CGPoint(x: numbers[0], y: numbers[1]), isDown = numbers[2] > 0
            if PointerLock.shared?.isFrozen != true { sim.pointer = place }
            if isDown != sim.isButtonDown { isDown ? sim.press() : sim.release() }
        case "key":
            guard let key = TriggerKey(rawValue: words[0]) else { fatalError("no such key: \(words[0])") }
            if words[1] == "down" { Fake.heldKeys.insert(key) } else { Fake.heldKeys.remove(key) }
        case "esc": sim.key(53, "\u{1b}")
        case "fingers":
            waiting.append(words.joined(separator: " ").split(separator: ",").map {
                let part = $0.split(separator: " ")
                return (Double(part[0])!, Int32(part[1])!, part[2] == "up" ? nil : CGPoint(x: Double(part[2])!, y: Double(part[3])!))
            })
        case "level": Fake.levels[words[0]] = numbers[0]
        case "look": sim.setLook(isDark: words[0] == "dark")
        case "otherapp": FakeWindows.resign()
        case "state":
            // All at once, because each question takes a moment.
            answer([
                "volume": Fake.levels["volume"]!, "pointer": [sim.pointer.x, sim.pointer.y], "isHidden": FakeWindows.isPointerHidden,
                "music": Fake.music, "saved": Saved.all, "scene": PerformanceRecorder.shared.scene?() ?? "", "said": appLog,
            ])
            appLog = []
        case "picture":
            // At the end of this frame, with everything that has happened until now.
            sim.photograph(CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])) { pixels in
                pixels.withUnsafeBytes { _ = fwrite($0.baseAddress, 1, $0.count, stdout) }
            }
            waitsUntil = max(waitsUntil, sim.time + 1e-3)
        default: fatalError("unknown step: \(step)")
        }
    }

    private func answer(_ value: Any) {
        Swift.print(String(decoding: try! JSONSerialization.data(withJSONObject: value, options: .sortedKeys), as: UTF8.self))
    }

    /// Between two places, a finger moves smoothly. The same as the trackpad that the live tests use.
    /// Goes straight to where something happens. In between, only often enough for animations to go on and for fingers to move.
    private func nextStep() -> Double {
        var step = waitsUntil - sim.time
        if fingers.isEmpty && waiting.isEmpty { return min(max(step, 0.001), Self.calm) }
        if let next = fingers.map({ $0.time + began - sim.time }).filter({ $0 > 1e-6 }).min() { step = min(step, next) }
        return min(max(step, 0.001), Self.busy)
    }
    /// With longer steps than `calm`, the springs in `RowMotion` would be slower than the clock.
    private static let calm = 0.05, busy = 1.0 / 30

    private func touch(_ time: Double) {
        if fingers.isEmpty {
            guard !waiting.isEmpty else { return }
            fingers = waiting.removeFirst()
            began = time
        }
        let now = time - began
        let touches: [Touch] = Set(fingers.map(\.id)).sorted().compactMap { id in
            let own = fingers.filter { $0.id == id }
            guard let before = own.last(where: { $0.time <= now }), var place = before.point else { return nil }
            if let after = own.first(where: { $0.time > now }), let next = after.point {
                let share = (now - before.time) / (after.time - before.time)
                place = CGPoint(x: place.x + (next.x - place.x) * share, y: place.y + (next.y - place.y) * share)
            }
            return Touch(id: id, x: place.x, y: place.y)
        }
        if !touches.isEmpty || hadFingers { Trackpads.onFrame?(1, touches) }
        hadFingers = !touches.isEmpty
        if now > fingers.map(\.time).max() ?? 0 { fingers = [] }
    }
}

/// The settings, only in memory: nothing is left for the next check, and several can run at once.
enum Saved {
    private(set) static var all: [String: Any] = [:]

    static func install(_ first: [String: Any]) {
        all = first
        // Simulations used to leave something there, and all of them have the same name.
        UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
        update()
        func replace(_ name: String, _ block: Any) {
            guard let method = class_getInstanceMethod(UserDefaults.self, NSSelectorFromString(name)) else { fatalError("no \(name)") }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        replace("setObject:forKey:", { _, value, key in all[key] = value; update() } as @convention(block) (UserDefaults, Any?, String) -> Void)
        replace("setBool:forKey:", { _, value, key in all[key] = value; update() } as @convention(block) (UserDefaults, Bool, String) -> Void)
        replace("removeObjectForKey:", { _, key in all[key] = nil; update() } as @convention(block) (UserDefaults, String) -> Void)
    }
    private static func update() { UserDefaults.standard.setVolatileDomain(all, forName: UserDefaults.argumentDomain) }
}
