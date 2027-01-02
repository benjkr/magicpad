import AppKit
import MagicPadCore

/// Records what MagicPad takes while the user works with it, as a file for a coding agent.
///
/// It reads the counters once a second, and whenever something else of MagicPad is on the screen. That can only change when the main
/// thread has done something, so it looks right after that and never has to wake the Mac for it. While it is off, it does nothing.
@MainActor
final class PerformanceRecorder {
    static let shared = PerformanceRecorder()

    enum State: Equatable {
        case idle
        case recording
        /// Writes the file.
        case finishing
        /// `isShown` is false if the user hasn't stopped it, so nobody expects the Finder to come up.
        case done(isShown: Bool)
        case failed
    }

    let state = Live(State.idle)
    /// Whole seconds since the start.
    let seconds = Live(0)
    /// How busy the graphics processor was with MagicPad and WindowServer, each second from 0 to 1.
    let loads = Live<[Double]>([])
    /// What MagicPad shows just now, or nil if nothing.
    var scene: (() -> String?)?
    /// Called when the state changed.
    var onChange: ((State) -> Void)?
    /// Called before the Finder comes to the front.
    var onShowFile: (() -> Void)?
    /// What the user has set, for the file.
    var settings: (() -> [(name: String, value: String)])?

    private(set) var isMeasuring = false
    private var file: URL?
    /// Not in Downloads or on the desktop, for which macOS would ask the user.
    nonisolated private static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MagicPad", isDirectory: true)

    /// Nobody needs more, and someone may forget that it is on.
    private static let longest: Int = {
        #if DEV_BUILD
        // Tests can't wait that long.
        if case let limit = UserDefaults.standard.integer(forKey: "recordingLimit"), limit > 0 { return limit }
        #endif
        return 300
    }()
    private static let sampleInterval = 20
    /// How many seconds the graph shows.
    static let shownLoads = 48

    private let queue = DispatchQueue(label: "performance recorder", qos: .utility)
    private var meter: ResourceMeter?
    private var observers: [CFRunLoopObserver] = []
    private var timer: Timer?
    private var sampler: Sampler?
    private var began = 0.0
    /// When the main thread started what it is doing.
    private var awake: Double?
    /// How long it had worked until then, and what it did for the scene that begins now, in seconds of the processor.
    private var workedBefore = 0.0, opening = 0.0
    private var current = ""
    private var steps: [PerformanceReport.Step] = []
    /// What the main thread knows about the current step.
    private var use = ResourceUse()
    private var movers: [String: [String: PerformanceReport.Mover]] = [:]
    private var layers: [String: [String]] = [:]
    private var looks: [String: Int] = [:]
    private var startFacts: [(name: String, value: String)] = []

    // MARK: Recording

    func start() {
        guard state.value != .recording, state.value != .finishing else { return }
        (file, steps, movers, layers, looks, use, opening) = (nil, [], [:], [:], [:], ResourceUse(), 0)
        seconds.set(0)
        loads.set([])
        startFacts = Self.condition("at the start")
        began = CACurrentMediaTime()
        isMeasuring = true
        let meter = ResourceMeter(mainThread: mach_thread_self())
        self.meter = meter
        // Everything counts from here.
        queue.async { _ = meter.read() }
        sampler = Sampler(interval: Self.sampleInterval, limit: Self.longest + 10)
        current = scene?() ?? PerformanceReport.nothing
        lookSoon()
        watchMainThread()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        change(to: .recording)
    }

    /// Ends the recording, and shows the file in the Finder as soon as it is ready.
    func stop() { stop(shows: true) }

    private func stop(shows: Bool) {
        guard state.value == .recording, let meter else { return }
        next(current)
        isMeasuring = false
        timer?.invalidate()
        timer = nil
        observers.forEach { CFRunLoopRemoveObserver(CFRunLoopGetMain(), $0, .commonModes) }
        observers = []
        self.meter = nil
        change(to: .finishing)
        let sampler = sampler, system = Self.screens + startFacts + Self.condition("at the end"), app = Self.versions + (settings?() ?? [])
        self.sampler = nil
        queue.async {
            let sample = sampler?.finish(), loads = meter.deviceLoads
            DispatchQueue.main.async { MainActor.assumeIsolated { self.write(system: system, app: app, sample: sample, loads: loads, shows: shows) } }
        }
    }

    private func write(system: [(name: String, value: String)], app: [(name: String, value: String)], sample: String?, loads: [Int], shows: Bool) {
        let load = loads.isEmpty ? "" : "\(loads.reduce(0, +) / loads.count)% on average, \(loads.max() ?? 0)% at most"
        var report = PerformanceReport(
            date: Date(), system: [], app: app, steps: steps, layers: layers, movers: movers, sample: sample, sampleInterval: Self.sampleInterval, home: NSHomeDirectory())
        Task {
            report.system = await SystemInfo.collect().filter { $0.name != "MagicPad is in" } + system + [("Graphics processor, by its own account", load)]
            file = await Task.detached { [report] in Self.save(report) }.value
            guard file != nil else { return change(to: .failed) }
            if shows { showFile() }
            change(to: .done(isShown: shows))
        }
    }

    nonisolated private static func save(_ report: PerformanceReport) -> URL? {
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd-HH.mm.ss"
        let file = folder.appendingPathComponent("MagicPad-perf-\(time.string(from: report.date)).md")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(report.text.utf8).write(to: file, options: .atomic)
            return file
        } catch { return nil }
    }

    /// Selected in the Finder, so that Copy is all that is left to do.
    func showFile() {
        guard let file else { return }
        onShowFile?()
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    private func change(to new: State) {
        state.set(new)
        onChange?(new)
    }

    // MARK: Measuring

    private func tick() {
        seconds.set(Int((CACurrentMediaTime() - began).rounded()))
        if seconds.value >= Self.longest { return stop(shows: false) }
        // Also if nothing has changed, for the graph and the list of what happened when.
        let old = current
        next(scene?() ?? PerformanceReport.nothing)
        if current != old { lookSoon() }
    }

    /// Ends the current step, and starts one with this scene. `turn` is how long the main thread has worked to open it.
    private func next(_ scene: String, after turn: Double = 0) {
        guard let meter else { return }
        let old = current, known = use, moved = opening - turn
        current = scene
        use = ResourceUse()
        opening = turn
        queue.async {
            var new = meter.read()
            new.mainThread = max(0, new.mainThread + moved)
            // The time is from the counters, which are read a moment later.
            new.frames = known.frames
            new.late = known.late
            new.slowTurns = known.slowTurns
            new.verySlowTurns = known.verySlowTurns
            new.longestTurn = known.longestTurn
            DispatchQueue.main.async { MainActor.assumeIsolated { self.add(new, old) } }
        }
    }

    private func add(_ use: ResourceUse, _ scene: String) {
        let start = (steps.last.map { $0.start + $0.use.length }) ?? 0
        steps.append(.init(start: start, scene: scene, use: use))
        if let load = use.gpuShare, use.length > 0.5 { loads.set((loads.value + [load]).suffix(Self.shownLoads)) }
    }

    /// Call this when a view has calculated where everything is for the next picture.
    func moved(_ view: NSView, for time: Double, isLate: Bool) {
        use.frames += 1
        if isLate { use.late += 1 }
        movers[current, default: [:]][String(describing: type(of: view)), default: .init()].add(time)
    }

    /// Notices how long the main thread is busy, and when something else is on the screen.
    private func watchMainThread() {
        // Before and after everything else, also what Core Animation does at the end.
        for (activity, order) in [(CFRunLoopActivity.afterWaiting, CFIndex.min), (.beforeWaiting, CFIndex.max)] {
            let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activity.rawValue, true, order) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    if activity == .afterWaiting { self?.mainThreadWakes() } else { self?.mainThreadRests() }
                }
            }
            guard let observer else { continue }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            observers.append(observer)
        }
    }

    private static var worked: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    private func mainThreadWakes() {
        awake = CACurrentMediaTime()
        workedBefore = Self.worked
    }

    private func mainThreadRests() {
        defer { awake = nil }
        // Too short for something to come up or go away, and this happens hundreds of times a second.
        guard let awake, case let time = CACurrentMediaTime() - awake, time > 0.00005 else { return }
        let scene = scene?() ?? PerformanceReport.nothing, isOther = scene != current, isOpening = PerformanceReport.belongsToNew(scene, after: current)
        if isOpening { next(scene, after: Self.worked - workedBefore) }
        if time > 0.008 { use.slowTurns += 1 }
        if time > 0.033 { use.verySlowTurns += 1 }
        use.longestTurn = max(use.longestTurn, time)
        guard isOther else { return }
        if !isOpening { next(scene) }
        lookSoon()
    }

    /// Looks at the layers once the new scene has opened, and again when it comes back, because it can be different then.
    private func lookSoon() {
        let scene = current
        guard looks[scene, default: 0] < 3 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isMeasuring, self.current == scene else { return }
                self.looks[scene, default: 0] += 1
                let lines = LayerCensus.lines()
                if lines.count > self.layers[scene]?.count ?? 0 { self.layers[scene] = lines }
                // That wasn't MagicPad's own work.
                self.awake = nil
            }
        }
    }

    // MARK: The Mac

    private static var versions: [(name: String, value: String)] {
        [
            ("Version", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""),
            ("Running for", "\(Int(-(NSRunningApplication.current.launchDate ?? Date()).timeIntervalSinceNow / 60)) minutes"),
        ]
    }

    private static var screens: [(name: String, value: String)] {
        NSScreen.screens.enumerated().map { index, screen in
            let size = screen.frame.size
            return (
                "Screen \(index + 1)",
                "\(Int(size.width))×\(Int(size.height)) points at \(Int(screen.backingScaleFactor))x, \(screen.maximumFramesPerSecond) Hz"
                    + (screen.safeAreaInsets.top > 0 ? ", with a notch" : ""))
        }
    }

    private static func condition(_ when: String) -> [(name: String, value: String)] {
        let system = ProcessInfo.processInfo, look = NSWorkspace.shared, memory = ResourceMeter.memory
        let heat = [ProcessInfo.ThermalState.nominal: "normal", .fair: "warm", .serious: "hot", .critical: "too hot"][system.thermalState] ?? "unknown"
        let extras = [
            (system.isLowPowerModeEnabled, "Low Power Mode"), (look.accessibilityDisplayShouldReduceTransparency, "Reduce Transparency"),
            (look.accessibilityDisplayShouldReduceMotion, "Reduce Motion"),
        ].filter(\.0).map(\.1)
        return [(
            "State \(when)",
            (["temperature \(heat)", "MagicPad uses \(memory.now >> 20) MB of memory (\(memory.most >> 20) MB at most)"] + extras).joined(separator: ", "))]
    }
}

/// Apple's `sample`, which looks at which functions MagicPad is in. It gets through the hardened runtime, which keeps other programs out.
private final class Sampler: @unchecked Sendable {
    private let program: Program
    private let file: URL

    init?(interval: Int, limit: Int) {
        let files = FileManager.default, folder = files.temporaryDirectory, name = "MagicPad-sample-"
        // Left over if MagicPad quit during a recording: `sample` still writes down what it has then.
        for old in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix(name) {
            try? files.removeItem(at: old)
        }
        file = folder.appendingPathComponent(name + UUID().uuidString + ".txt")
        guard let program = try? Program("/usr/bin/sample", ["\(getpid())", "\(limit)", "\(interval)", "-file", file.path]) else { return nil }
        self.program = program
    }

    /// What it found. Takes a moment, because it only looks up the names of the functions now.
    func finish() -> String? {
        defer { try? FileManager.default.removeItem(at: file) }
        program.finish()
        let stop = DispatchWorkItem { [program] in program.stop() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: stop)
        program.wait()
        stop.cancel()
        return try? String(contentsOf: file, encoding: .utf8)
    }
}
