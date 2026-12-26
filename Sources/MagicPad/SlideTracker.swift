import Foundation
import MagicPadCore

/// Turns the fingers on the trackpad into changed levels, like the volume, skipped songs and other apps.
///
/// This happens on the trackpad's own thread, so a level follows the finger whatever the main
/// thread is doing. The main thread only gets reports of what to show, and if it falls behind,
/// it gets the latest state instead of a queue of old ones.
final class SlideTracker: @unchecked Sendable {
    /// What the finger on a control is doing.
    struct Slide: Equatable {
        var kind: ControlKind
        var touchID: Int32
        /// Nil when this Mac can't change the level.
        var progress: GestureProgress?
    }

    enum Event {
        case began(ControlKind)
        /// The level when a finger touched a slider, or nil when this Mac can't change it.
        case found(ControlKind, Double?)
        case changed(ControlKind, Double)
        /// Where the finger is in the row of apps, also while it only rests, the windows of the app there if it has
        /// several, and where the finger is among them if it went up to them.
        case reached([AppSwitcher.Entry], Reach, AppSwitcher.Windows?, Reach?)
        /// A slide that can't change anything.
        case missing(ControlKind)
        case skipped(ControlKind, Skip)
        case ended(wasTap: Bool)
    }

    /// Everything that happened since the previous report.
    struct Report {
        var events: [Event] = []
        /// The latest fingers on each trackpad that moved. Only filled in while `reportsTouches`.
        var touches: [UInt: [Touch]] = [:]
        var slide: Slide?
    }

    /// Called on the main thread.
    var onReport: ((Report) -> Void)?

    /// How long the trackpad can go without reports before a slide is given up.
    static let quietLimit = 0.5

    private let debug: Bool

    /// Guards everything about the slide.
    private let lock = NSLock()
    private var board = ControlBoard()
    private var activeDevice: UInt?
    /// What the finger changes, or nil if there is nothing to change.
    private var levelControl: LevelControl?
    /// What the finger goes through, or nil if it isn't for choosing.
    private var choices: AppSwitcher?
    private var saidMissing = false
    private var level: Double?
    private var lastSetLevel: Double?
    private var lastTime = 0.0
    private var sendsTouches = false

    /// Guards the report that is waiting for the main thread. It is separate, so that the main
    /// thread never has to wait for the audio system.
    private let reportLock = NSLock()
    private var report = Report()
    private var isReportWaiting = false

    init(debug: Bool) { self.debug = debug }

    func start() {
        Trackpads.onFrame = { [weak self] in self?.handle(device: $0, touches: $1) }
        Trackpads.restart()
    }

    // MARK: Settings

    var controls: [Control] {
        get { lock.withLock { board.controls } }
        set { lock.withLock { board.controls = newValue } }
    }

    var jumpsToFinger: Bool {
        get { lock.withLock { board.jumpsToFinger } }
        set { lock.withLock { board.jumpsToFinger = newValue } }
    }

    /// Whether reports include every movement, also without a slide. Otherwise the main thread is
    /// left alone during normal use of the trackpad.
    var reportsTouches: Bool {
        get { lock.withLock { sendsTouches } }
        set { lock.withLock { sendsTouches = newValue } }
    }

    // MARK: Sliding

    /// Whether the finger has started to slide, rather than just touching.
    var isMoving: Bool { lock.withLock { board.isMoving } }

    /// Whether a finger is using a control.
    var isActive: Bool { lock.withLock { board.kind != nil } }

    private func handle(device: UInt, touches: [Touch]) {
        let held = RightOption.isHeld
        if debug { print("right option: \(held)  touches: \(touches)") }

        lock.lock()
        defer { lock.unlock() }
        if let activeDevice, activeDevice != device { return }
        lastTime = ProcessInfo.processInfo.systemUptime
        let event = board.update(touches: touches, triggerHeld: held, time: lastTime) { kind in
            // Before asking for the level, which takes a moment, so that the pointer stops at once.
            send { $0.events.append(.began(kind)) }
            choices = ControlActions.choices(of: kind)
            choices?.begin { [weak self] _ in self?.listed() }
            levelControl = ControlActions.level(of: kind)
            guard let control = levelControl else { return 0 }
            let level = control.begin()
            if level == nil { levelControl = nil }
            send { $0.events.append(.found(kind, level)) }
            return level ?? 0
        } count: {
            choices?.count ?? 0
        } parts: {
            choices?.windows(at: $0).map { Parts(count: $0.all.count, first: $0.chosen) } ?? .none
        }

        if let event {
            let kind = event.kind
            switch event.gesture {
            case .began:
                activeDevice = device
                level = nil
                lastSetLevel = nil
                saidMissing = false
            case .changed(let level):
                if let levelControl { change(kind, to: level, with: levelControl) }
            case .skipped(let skip):
                if kind == .songs { MediaControl.skip(skip) }
                if debug { print("skip: \(kind) \(skip)") }
                send { $0.events.append(.skipped(kind, skip)) }
            case .chose(let choice):
                guard let entry = choices?.go(to: choice.index) else { break }
                if debug { print("choose: \(choice.index) \(entry.app.name)") }
            case .chosePart(let choice):
                guard let window = choices?.go(toWindow: choice.index, at: board.reach?.choice.index ?? 0) else { break }
                if debug { print("window: \(choice.index) \(window.title)") }
            case .ended(let wasTap):
                end(wasTap: wasTap)
            }
        }
        reportReach()
        if let kind = board.kind, [.slide, .choose].contains(kind.gesture), board.isMoving, levelControl == nil,
            choices == nil || choices?.count == 1 && choices?.windows(at: 0) == nil, !saidMissing {
            saidMissing = true
            send { $0.events.append(.missing(kind)) }
        }

        // The pointer has to be held still with every movement of a slide.
        guard board.kind != nil || sendsTouches else { return }
        var slide: Slide?
        if let kind = board.kind, let touchID = board.touchID {
            let isMissing = kind.gesture == .slide && levelControl == nil
            slide = Slide(kind: kind, touchID: touchID, progress: isMissing ? nil : board.progress)
        }
        send {
            if sendsTouches { $0.touches[device] = touches }
            $0.slide = slide
        }
    }

    /// The popup doesn't wait for the finger to move, or for the next report about it.
    private func listed() { lock.withLock { reportReach() } }

    /// Only call this with the lock.
    private func reportReach() {
        guard let entries = choices?.entries, var reach = board.reach ?? board.rest(count: entries.count),
              reach.choice.count == entries.count else { return }
        let windows = choices?.windows(at: reach.choice.index)
        // An app that is alone and has one window leaves nothing to choose.
        guard entries.count > 1 || windows != nil else { return }
        if windows != nil { choices?.takePictures(at: reach.choice.index) }
        var part = board.partReach
        send {
            if case .reached(_, let last, _, let lastPart) = $0.events.last {
                reach.past += last.past
                part?.past += lastPart?.past ?? 0
                $0.events.removeLast()
            }
            $0.events.append(.reached(entries, reach, windows, part))
        }
    }

    private func change(_ kind: ControlKind, to level: Double, with control: LevelControl) {
        self.level = level
        // Half-percent steps, plus the exact ends, are finer than anyone can hear or see.
        if lastSetLevel.map({ abs(level - $0) >= 0.005 }) ?? true || level == 0 || level == 1 {
            control.set(level)
            lastSetLevel = level
        }
        send {
            if case .changed = $0.events.last { $0.events.removeLast() }
            $0.events.append(.changed(kind, level))
        }
    }

    /// Gives up the slide, for example because the trackpad restarts.
    func cancel() { lock.withLock { giveUp() } }

    private func giveUp() {
        if board.cancel() != nil { end(wasTap: false) }
    }

    /// Gives up the slide if the trackpad went quiet or disconnected. Returns how long to wait before
    /// checking again, or nil if there is no slide any more.
    func cancelIfQuiet() -> Double? {
        lock.withLock {
            guard board.kind != nil else { return nil }
            let left = lastTime + Self.quietLimit - ProcessInfo.processInfo.systemUptime
            if left > 0 { return left }
            giveUp()
            return nil
        }
    }

    private func end(wasTap: Bool) {
        activeDevice = nil
        if let level, level != lastSetLevel { levelControl?.set(level) }
        level = nil
        levelControl = nil
        choices?.end()
        choices = nil
        send {
            $0.events.append(.ended(wasTap: wasTap))
            $0.slide = nil
        }
    }

    // MARK: Reports

    private func send(_ change: (inout Report) -> Void) {
        let isFirst = reportLock.withLock {
            change(&report)
            defer { isReportWaiting = true }
            return !isReportWaiting
        }
        if isFirst { DispatchQueue.main.async { self.deliver() } }
    }

    private func deliver() {
        let news = reportLock.withLock {
            defer {
                report.events = []
                report.touches = [:]
                isReportWaiting = false
            }
            return report
        }
        onReport?(news)
    }
}
