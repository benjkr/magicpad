import AppKit
import MagicPadCore

/// Uses the whole app like a person would. A script has one step on each line, and they happen one after another.
/// `sim.py help` lists them.
@MainActor
final class Script {
    private let sim: Sim
    private let delegate = AppDelegate()
    private var lines: [[String]]
    /// What the pointer or the finger does until the next step begins.
    private var motion: (from: CGPoint, to: CGPoint, start: Double, end: Double, move: (CGPoint) -> Void)?
    private var waitsUntil = 0.0
    private var finger: CGPoint?
    private var hadFinger = false
    private var picture: PadPicture?

    /// Settings have to come first.
    init(_ text: String, _ sim: Sim) {
        self.sim = sim
        lines = text.split(whereSeparator: \.isNewline).map { line in
            line.prefix { $0 != "#" }.split(separator: " ").map(String.init)
        }.filter { !$0.isEmpty }
        var controls = Control.save(Control.standard), notch: [Double]?, keys = TriggerKey.save(TriggerKey.standard), isDecided = true
        while let line = lines.first {
            let numbers = line.dropFirst().compactMap(Double.init)
            switch line[0] {
            case "look": sim.setLook(isDark: line[1] == "dark")
            case "region": sim.region = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
            case "retina": sim.scale = 2
            case "level": Fake.levels[line[1]] = Double(line[2])
            case "paused": Fake.isPlaying = false
            case "nospotify": SongQueue.shared.list = nil
            case "apps": AppSwitcher.names = line.dropFirst().map { $0.replacingOccurrences(of: "_", with: " ") }
            case "control":
                if controls == Control.save(Control.standard) { controls = [:] }
                controls[line[1]] = numbers
            case "empty": controls = ["none": []]
            case "undecided":
                isDecided = false
                Permission.states = [:]
            case "override": Permission.needsOverride = true
            case "keys": keys = Array(line.dropFirst())
            case "notch":
                notch = numbers
                sim.drawNotch(CGSize(width: numbers[0], height: numbers[1]))
            default:
                // Not saved, so that simulations at the same time don't get in each other's way.
                var settings: [String: Any] = ["controls": controls, "jumpsToFinger": false, "triggerKeys": keys]
                if let notch { settings["notch"] = notch }
                if isDecided { settings.merge(["showsWindows": true, "sawWindowsPanel": true]) { $1 } }
                Saved.install(settings)
                delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
                sim.eachFrame { [self] in step($0) }
                return
            }
            lines.removeFirst()
        }
    }

    private func step(_ time: Double) {
        while true {
            if let motion {
                let share = motion.end > motion.start ? min(1, (time - motion.start) / (motion.end - motion.start)) : 1
                let eased = share * share * (3 - 2 * share)
                motion.move(CGPoint(
                    x: motion.from.x + (motion.to.x - motion.from.x) * eased, y: motion.from.y + (motion.to.y - motion.from.y) * eased))
                if share < 1 { break }
                self.motion = nil
            }
            guard time >= waitsUntil - 1e-6 else { break }
            guard !lines.isEmpty else {
                sim.finish()
                break
            }
            perform(lines.removeFirst(), time)
        }
        // Like a trackpad, which reports for as long as a finger is on it.
        if finger != nil || hadFinger { Trackpads.onFrame?(1, finger.map { [Touch(id: 1, x: $0.x, y: $0.y)] } ?? []) }
        hadFinger = finger != nil
        picture?.show(finger: finger, held: Fake.heldKeys)
    }

    private func perform(_ line: [String], _ time: Double) {
        let numbers = line.dropFirst().compactMap(Double.init)
        switch line[0] {
        case "wait": waitsUntil = time + numbers[0]
        case "open": delegate.perform(NSSelectorFromString("showSettings"))
        case "option":
            hold(line.last == "left" ? .leftOption : .rightOption, line[1] == "down")
        case "key":
            guard let key = TriggerKey(rawValue: line[2]) else { fatalError("no such key: \(line[2])") }
            hold(key, line[1] == "down")
        case "touch": finger = CGPoint(x: numbers[0], y: numbers[1])
        case "slide":
            motion = (finger!, CGPoint(x: numbers[0], y: numbers[1]), time, time + (numbers.count > 2 ? numbers[2] : 0.4), { [self] in finger = $0 })
        case "lift": finger = nil
        case "pointer": sim.showsPointer = line[1] == "on"
        case "move":
            motion = (sim.pointer, place(line[1]), time, time + (Double(line.last!) ?? 0.4), { [sim] in sim.pointer = $0 })
        case "press": sim.press()
        case "release": sim.release()
        case "click":
            sim.press()
            sim.after(0.06) { [sim] in sim.release() }
            waitsUntil = time + 0.1
        case "esc": sim.key(53, "\u{1b}")
        case "slow": sim.slow = numbers[0]
        case "still": sim.still(line[1])
        case "allow": Permission(rawValue: line[1]).map { Permission.states[$0] = line.count < 3 ? .allowed : line[2] == "some" ? .someApps : .afterRestart }
        case "trackpad": picture = line[1] == "on" ? PadPicture(sim, areas: UserDefaults.standard.dictionary(forKey: "controls") ?? [:], scale: numbers.first ?? 1) : nil
        case "look": sim.setLook(isDark: line[1] == "dark")
        default: fatalError("unknown step: \(line.joined(separator: " "))")
        }
    }

    private func hold(_ key: TriggerKey, _ isDown: Bool) {
        if isDown { Fake.heldKeys.insert(key) } else { Fake.heldKeys.remove(key) }
    }

    /// 100,200 on the screen, pad:0.5,0.9 on the picture of the trackpad, tile:darkMode in the arsenal, guide:340,130 on the panel for permissions, bubble:250,110 on the one next to the badge, or the buttons try and reset.
    private func place(_ text: String) -> CGPoint {
        let parts = text.split(separator: ":").map(String.init)
        let numbers = parts.last!.split(separator: ",").compactMap { Double($0) }
        func said(_ words: String) -> [Double] {
            guard let line = saidByApp.last(where: { $0.hasPrefix(words + " ") }) else { fatalError("the app never said where \(words) is") }
            return line.dropFirst(words.count).split(separator: " ").compactMap { Double($0) }
        }
        switch parts[0] {
        case "tile": let tile = said("tile \(parts[1])"); return CGPoint(x: tile[0], y: tile[1])
        case "pad": let pad = said("pad"); return CGPoint(x: pad[0] + numbers[0] * pad[2], y: pad[1] + (1 - numbers[1]) * pad[3])
        case "guide", "bubble": let guide = said(parts[0]); return CGPoint(x: guide[0] + numbers[0], y: guide[1] + numbers[1])
        case "window": let window = said("window"); return CGPoint(x: window[0] + numbers[0], y: window[1] + numbers[1])
        case "try", "reset": let middle = said("buttons"); return CGPoint(x: middle[0] + (parts.count > 1 ? numbers.first ?? 0 : 0), y: middle[1])
        default: return CGPoint(x: numbers[0], y: numbers[1])
        }
    }
}

/// The app tells tests where things are by printing it.
private var saidByApp: [String] = []
/// For `Driver`, everything.
var appLog: [String] = []
func print(_ items: Any...) {
    let line = items.map { "\($0)" }.joined(separator: " ")
    if Recorder.isOff { return appLog.append(line) }
    if ["tile ", "pad ", "window ", "buttons ", "size ", "guide ", "bubble "].contains(where: line.hasPrefix) { saidByApp.append(line) } else { Swift.print(line) }
}

/// A small trackpad in the corner that shows what the finger does.
@MainActor
private final class PadPicture {
    private let dot = CALayer(), ring = CALayer(), key = CATextLayer(), pad = CALayer()
    private let size: CGSize

    init(_ sim: Sim, areas: [String: Any], scale: Double) {
        size = CGSize(width: 330 * scale, height: 206 * scale)
        simAtOnce {
            pad.frame = CGRect(x: sim.region.maxX - size.width - 24, y: Sim.screen.height - sim.region.maxY + 24, width: size.width, height: size.height)
            pad.backgroundColor = NSColor(white: 0.1, alpha: 0.92).cgColor
            pad.cornerRadius = 20
            pad.borderWidth = 1.5
            pad.borderColor = NSColor(white: 1, alpha: 0.5).cgColor
            pad.zPosition = 9_000
            for case let area as [Double] in areas.values where area.count >= 4 {
                let box = CALayer()
                box.frame = CGRect(x: area[0] * size.width, y: area[2] * size.height, width: (area[1] - area[0]) * size.width, height: (area[3] - area[2]) * size.height).insetBy(dx: 4, dy: 4)
                box.backgroundColor = NSColor(white: 1, alpha: 0.13).cgColor
                box.borderColor = NSColor(white: 1, alpha: 0.4).cgColor
                box.borderWidth = 1
                box.cornerRadius = 12
                pad.addSublayer(box)
            }
            // Where the finger lifted.
            ring.bounds.size = CGSize(width: 34, height: 34)
            ring.cornerRadius = 17
            ring.borderColor = NSColor(white: 1, alpha: 0.35).cgColor
            ring.borderWidth = 1.5
            pad.addSublayer(ring)
            dot.bounds.size = CGSize(width: 34, height: 34)
            dot.cornerRadius = 17
            dot.backgroundColor = NSColor(red: 0.3, green: 0.6, blue: 1, alpha: 0.75).cgColor
            dot.borderColor = .white
            dot.borderWidth = 1.5
            pad.addSublayer(dot)
            key.fontSize = 13 * scale
            key.font = NSFont.systemFont(ofSize: 13 * scale, weight: .medium)
            key.contentsScale = 2
            key.frame = CGRect(x: 14, y: 8, width: 300 * scale, height: 18 * scale)
            pad.addSublayer(key)
            sim.stage.addSublayer(pad)
        }
    }

    func show(finger: CGPoint?, held: Set<TriggerKey>) {
        let isHeld = !held.isEmpty
        simAtOnce {
            dot.isHidden = finger == nil
            if let finger { dot.position = CGPoint(x: finger.x * size.width, y: finger.y * size.height) }
            ring.position = dot.position
            ring.isHidden = finger != nil || !isHeld || dot.position == .zero
            key.string = !isHeld ? "no key" : TriggerKey.allCases.filter(held.contains).map { $0.title.lowercased() }.joined(separator: ", ") + " held"
            key.opacity = isHeld ? 1 : 0.4
        }
    }

    deinit { pad.removeFromSuperlayer() }
}
