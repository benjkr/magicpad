import Foundation

/// What was used while the same things of MagicPad were on the screen. Times are in seconds.
public struct ResourceUse: Sendable, Equatable {
    public var length = 0.0
    /// Time of the processor. `others` are MagicPad's other threads, and `helpers` the programs that it has open.
    public var mainThread = 0.0, others = 0.0, helpers = 0.0
    /// Of macOS's WindowServer, which draws the glass and the blur. Nil if macOS doesn't say.
    public var windowServer: Double?
    /// Time of the graphics processor for MagicPad, for WindowServer and for everything else. Nil if macOS doesn't say.
    public var ownGPU: Double?, windowServerGPU: Double?, otherGPU: Double?
    /// In joules, for the whole Mac. Nil if macOS doesn't say.
    public var gpuEnergy: Double?, cpuEnergy: Double?
    /// How often the processor was woken up for MagicPad.
    public var wakeups = 0
    /// Pictures that MagicPad itself has calculated, and how many of them came too late.
    public var frames = 0, late = 0
    /// How often the main thread was busy for more than 8 and more than 33 milliseconds without a pause, and the longest time.
    public var slowTurns = 0, verySlowTurns = 0, longestTurn = 0.0

    public init() {}

    public static func += (sum: inout ResourceUse, new: ResourceUse) {
        func add(_ key: WritableKeyPath<ResourceUse, Double?>) {
            guard let more = new[keyPath: key] else { return }
            sum[keyPath: key] = (sum[keyPath: key] ?? 0) + more
        }
        sum.length += new.length
        sum.mainThread += new.mainThread
        sum.others += new.others
        sum.helpers += new.helpers
        for key in [\ResourceUse.windowServer, \.ownGPU, \.windowServerGPU, \.otherGPU, \.gpuEnergy, \.cpuEnergy] { add(key) }
        sum.wakeups += new.wakeups
        sum.frames += new.frames
        sum.late += new.late
        sum.slowTurns += new.slowTurns
        sum.verySlowTurns += new.verySlowTurns
        sum.longestTurn = max(sum.longestTurn, new.longestTurn)
    }

    /// How much of the time the graphics processor worked for MagicPad and for WindowServer, from 0 to 1.
    public var gpuShare: Double? {
        guard length > 0, ownGPU != nil || windowServerGPU != nil else { return nil }
        return min(((ownGPU ?? 0) + (windowServerGPU ?? 0)) / length, 1)
    }
}

/// What a coding agent needs to find out what takes MagicPad's resources on the user's Mac, as one file. It may be the first thing that the
/// agent hears about MagicPad, in a new thread, so it says everything that can't be found in the repo, and where that is.
public struct PerformanceReport: Sendable {
    /// One piece of the recording, in which the same things were on the screen.
    public struct Step: Sendable {
        /// Seconds since the recording started.
        public var start: Double
        /// What MagicPad showed, or `nothing`.
        public var scene: String
        public var use: ResourceUse

        public init(start: Double, scene: String, use: ResourceUse) {
            self.start = start
            self.scene = scene
            self.use = use
        }
    }

    /// A view that calculates its own pictures.
    public struct Mover: Sendable {
        public var frames = 0
        /// How long the calculation took, in seconds.
        public var total = 0.0, longest = 0.0

        public init() {}

        public mutating func add(_ time: Double) {
            frames += 1
            total += time
            longest = max(longest, time)
        }
    }

    public static let nothing = "Nothing"
    /// More pieces than this are too long to paste. Neighbors are put together then.
    static let longestTimeline = 120

    public var date: Date
    /// Names and values, in the order to show them.
    public var system: [(name: String, value: String)]
    public var app: [(name: String, value: String)]
    public var steps: [Step]
    /// What was on the screen in each scene: windows and what is expensive in them.
    public var layers: [String: [String]]
    /// By the scene and then by the view.
    public var movers: [String: [String: Mover]]
    /// What `sample` printed.
    public var sample: String?
    /// Milliseconds between two looks of `sample`.
    public var sampleInterval: Int
    /// Left out of the text, because it has the user's name in it.
    public var home: String

    public init(
        date: Date, system: [(name: String, value: String)], app: [(name: String, value: String)], steps: [Step], layers: [String: [String]],
        movers: [String: [String: Mover]], sample: String?, sampleInterval: Int, home: String
    ) {
        self.date = date
        self.system = system
        self.app = app
        self.steps = Self.withoutWrongPower(steps)
        self.layers = layers
        self.movers = movers
        self.sample = sample
        self.sampleInterval = sampleInterval
        self.home = home
    }

    /// Since macOS 27, the counter for the energy of the processor stands still for most apps, and can catch up all at once. Then nobody knows.
    private static func withoutWrongPower(_ steps: [Step]) -> [Step] {
        // In watts. No Mac's processor takes that much.
        let most = 400.0
        var steps = steps
        for index in steps.indices where (steps[index].use.cpuEnergy ?? 0) > most * max(steps[index].use.length, 0.1) { steps[index].use.cpuEnergy = nil }
        if !steps.contains(where: { ($0.use.cpuEnergy ?? 0) > 0 }) { for index in steps.indices { steps[index].use.cpuEnergy = nil } }
        return steps
    }

    /// Whether what the main thread did while one scene became the other belongs to the new one. Opening and closing something is its own work, and
    /// not that of the time when nothing was there.
    public static func belongsToNew(_ new: String, after old: String) -> Bool { new != nothing && new != old }

    /// Everything together for each scene, the longest first.
    public var scenes: [(scene: String, times: Int, use: ResourceUse)] {
        var found: [String: (times: Int, use: ResourceUse)] = [:], last: String?
        for step in steps {
            found[step.scene, default: (0, ResourceUse())].use += step.use
            if step.scene != last { found[step.scene]?.times += 1 }
            last = step.scene
        }
        return found.map { ($0.key, $0.value.times, $0.value.use) }.sorted { ($1.use.length, $0.scene) < ($0.use.length, $1.scene) }
    }

    /// The steps in order, with neighbors of the same scene together as far as needed.
    var timeline: [Step] {
        var longest = 1.5
        while true {
            var lines: [Step] = []
            for step in steps {
                if let last = lines.last, last.scene == step.scene, last.use.length + step.use.length <= longest {
                    lines[lines.count - 1].use += step.use
                } else {
                    lines.append(step)
                }
            }
            if lines.count <= Self.longestTimeline { return lines }
            // Many short scenes can't be put together.
            if longest > 1000 { return Array(lines.prefix(Self.longestTimeline)) }
            longest *= 2
        }
    }

    public var text: String {
        let text = """
            # A performance recording of MagicPad

            MagicPad is a Mac menu bar app that puts controls on the trackpad and shows popups of Liquid Glass. Its source is \
            https://github.com/benjkr/magicpad, and this is version \(version). The user recorded this on their own Mac with Record \
            Performance, in the settings under General, while using MagicPad.

            ## Your task

            Find out what takes more than it should on this Mac, and make it faster in the repo.

            1. Read `AGENTS.md` in the repo first, also "Performance recordings" there. It says which file does what, and how to build, test and film.
            2. Start with what stands out below. Then find the cause in the layers, in what MagicPad moved itself, and in the functions.
            3. Everything has to look and move as it does now, unless the user agrees to something else.
            4. Say what you changed, which number it should lower and what you couldn't check. This Mac is not the test Mac, so the user has to \
            record again to confirm it.

            ## What stands out

            \(Self.bullets(findings))

            ## How to read it

            - A scene is what MagicPad had on the screen. In "\(Self.nothing)", that was only its icon in the menu bar. Compare the others with it: other \
            apps need the graphics processor too.
            - WindowServer is macOS's own process. It draws glass, blur and everything that Core Animation moves, so most of what MagicPad's looks \
            cost is there, and not in MagicPad.
            - Percentages are parts of the time: 100% CPU is one core that is always busy. The graphics processor runs slower when it has little \
            to do, so a high percentage can still be little work. Watts show that better, if this Mac tells them. They are for the whole Mac.
            - The time of the graphics processor comes from what macOS says about each process. Should it not fit to what the processor says by its own account (under The \
            Mac), only compare the scenes with each other.
            - Frames are only those that MagicPad calculates itself (`Ticker`), and every view counts its own. Late ones came at least one picture too late. Blocked is \
            how often the main thread was busy for more than 8 and more than 33 ms in one go, and the longest time. Opening and closing something counts for that, and not for "\(Self.nothing)".
            - A dash means that macOS didn't say. Since macOS 27, that is usually so for the power of the processor. Short scenes are less exact.
            - Recording itself takes a little: `sample` stops MagicPad for a moment every \(sampleInterval) ms, and `PerformanceRecorder` \
            looks what is on the screen whenever the main thread has done something. Reading the counters is not counted.

            ## The Mac

            \(Self.list(system))

            ## MagicPad

            \(Self.list(app))

            ## What each scene took

            \(sceneTable)

            ## What was on the screen

            \(layerText)

            ## What MagicPad moved itself

            \(moverText)

            ## In order

            \(timelineTable)

            ## Where MagicPad's own time went

            \(sampleText)

            """
        return home.count > 1 ? text.replacingOccurrences(of: home, with: "~") : text
    }

    private var version: String { app.first { $0.name == "Version" }?.value ?? "unknown" }

    /// What to look at first: what needs the graphics processor, and what should never happen.
    var findings: [String] {
        var found: [String] = []
        let all = scenes, calm = all.first { $0.scene == Self.nothing }?.use, base = calm?.gpuShare
        // By all the work and not by the share, because something short hardly matters.
        let heavy = all.compactMap { scene, _, use -> (scene: String, share: Double, more: Double, length: Double)? in
            guard scene != Self.nothing, let share = use.gpuShare else { return nil }
            return (scene, share, share - (base ?? 0), use.length)
        }.filter { $0.more > 0.02 }.sorted { ($1.more * $1.length, $0.scene) < ($0.more * $0.length, $1.scene) }
        for (scene, share, more, length) in heavy.prefix(5) {
            found.append(
                "\(scene): the graphics processor was busy \(Self.number(share * 100))% of \(Self.number(length)) s"
                    + (base == nil ? "." : ", \(Self.number(more * 100)) points more than with nothing on the screen."))
        }
        if base == nil, all.contains(where: { $0.use.gpuShare != nil }) {
            found.append("There is nothing to compare with: MagicPad always had something on the screen.")
        }
        if let calm, calm.frames > 0 { found.append("MagicPad calculated \(calm.frames) frames while nothing of it was on the screen. It should be none.") }
        if let calm, calm.length > 2, (calm.mainThread + calm.others) / calm.length > 0.01 {
            found.append("With nothing on the screen, MagicPad still took \(Self.share(calm.mainThread + calm.others, of: calm.length)) of a core. Recording is a part of that.")
        }
        for (scene, _, use) in all where use.late > 0 && Double(use.late) / Double(max(use.frames, 1)) > 0.03 {
            found.append("\(scene): \(use.late) of \(use.frames) frames came too late.")
        }
        for (scene, _, use) in all where use.verySlowTurns > 0 {
            found.append("\(scene): the main thread was busy for more than 33 ms in one go, \(use.verySlowTurns) times, \(Self.number(use.longestTurn * 1000)) ms at most.")
        }
        for (scene, _, _) in all where layers[scene]?.contains(where: { $0.contains(Self.endless) }) == true {
            found.append("\(scene): there are animations that never end.")
        }
        return found.isEmpty ? ["Nothing by itself. Go through the tables."] : found
    }

    /// Marks animations that never end in `layers`.
    public static let endless = "without an end"

    // MARK: Parts

    private static func bullets(_ lines: [String]) -> String { lines.map { "- " + $0 }.joined(separator: "\n") }

    private static func list(_ facts: [(name: String, value: String)]) -> String {
        facts.map { "- \($0.name): \($0.value.isEmpty ? "unknown" : $0.value)" }.joined(separator: "\n")
    }

    private static func number(_ value: Double, _ digits: Int = 1) -> String { String(format: "%.\(digits)f", value) }

    private static func share(_ part: Double?, of length: Double) -> String {
        guard let part, length > 0 else { return "–" }
        return number(part / length * 100) + "%"
    }

    private static func rate(_ part: Double?, of length: Double, _ unit: String = "", _ digits: Int = 1) -> String {
        guard let part, length > 0 else { return "–" }
        return number(part / length, digits) + unit
    }

    private static func table(_ head: [String], _ rows: [[String]]) -> String {
        ([head, head.map { _ in "---" }] + rows).map { "| " + $0.joined(separator: " | ") + " |" }.joined(separator: "\n")
    }

    private static func graphics(_ use: ResourceUse) -> [String] {
        [use.windowServerGPU, use.ownGPU, use.otherGPU].map { share($0, of: use.length) } + [rate(use.gpuEnergy, of: use.length, " W", 2)]
    }

    private var sceneTable: String {
        Self.table(
            [
                "Scene", "Time", "Times", "GPU WindowServer", "GPU MagicPad", "GPU other apps", "GPU power", "CPU power", "CPU main thread", "CPU other threads",
                "CPU helpers", "CPU WindowServer", "Wakeups/s", "Frames/s", "Late", "Blocked >8 / >33 ms, longest",
            ],
            scenes.map { scene, times, use in
                [scene, Self.number(use.length) + " s", "\(times)"] + Self.graphics(use) + [Self.rate(use.cpuEnergy, of: use.length, " W", 2)]
                    + [use.mainThread, use.others, use.helpers, use.windowServer].map { Self.share($0, of: use.length) }
                    + [
                        Self.rate(Double(use.wakeups), of: use.length, "", 0), Self.rate(Double(use.frames), of: use.length, "", 0), "\(use.late)",
                        "\(use.slowTurns) / \(use.verySlowTurns), \(Self.number(use.longestTurn * 1000)) ms",
                    ]
            })
    }

    private var timelineTable: String {
        Self.table(
            ["At", "Time", "Scene", "GPU WindowServer", "GPU MagicPad", "GPU other apps", "GPU power", "CPU MagicPad", "Frames", "Late", "Longest turn"],
            timeline.map { step in
                let use = step.use
                return [Self.number(step.start) + " s", Self.number(use.length, 2) + " s", step.scene] + Self.graphics(use)
                    + [Self.share(use.mainThread + use.others, of: use.length), "\(use.frames)", "\(use.late)", Self.number(use.longestTurn * 1000) + " ms"]
            })
    }

    private var layerText: String {
        let known = scenes.compactMap { scene, _, _ in layers[scene].map { "### \(scene)\n\n" + $0.joined(separator: "\n") } }
        return known.isEmpty ? "Nothing stayed long enough to look at it." : known.joined(separator: "\n\n")
    }

    private var moverText: String {
        let rows = scenes.flatMap { scene, _, use in
            (movers[scene] ?? [:]).sorted { ($1.value.total, $0.key) < ($0.value.total, $1.key) }.map { view, mover in
                [
                    scene, view, "\(mover.frames)", Self.share(mover.total, of: use.length),
                    Self.number(mover.total / Double(max(mover.frames, 1)) * 1000, 2) + " ms", Self.number(mover.longest * 1000, 2) + " ms",
                ]
            }
        }
        return rows.isEmpty ? "Nothing." : Self.table(["Scene", "View", "Frames", "Of the time", "Each", "Longest"], rows)
    }

    private var sampleText: String {
        guard let sample else { return "`sample` didn't run on this Mac." }
        let tree = CallTree(sample)
        guard tree.looks > 0, !tree.threads.isEmpty else { return "`sample` found nothing." }
        let hottest = tree.hottest(25).map { "\($0.count) \($0.name) (\($0.module))" }
        return """
            `sample` looked \(tree.looks) times, every \(sampleInterval) ms. The numbers say how often it found MagicPad in a function. Waiting for something to \
            do isn't counted, waiting for an answer is. Functions that only call another one are left out, unless they are MagicPad's.

            The functions that did most themselves:

            ~~~~
            \(hottest.joined(separator: "\n"))
            ~~~~

            All of it:

            ~~~~
            \(tree.lines(200, own: "MagicPad").joined(separator: "\n"))
            ~~~~
            """
    }
}
