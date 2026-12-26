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
        /// The queue that the finger goes through, when it comes down or a moment later.
        case opened(SongList)
        case went(ListPlace)
        /// The finger lifted and did this to that queue, which stays open.
        case did(ListAction)
        /// The queue closed, and this is what happened to it with that. Nil if nothing.
        case finished(ListAction?)
        /// The finger lifted, but the control stays open. See `ControlBoard`.
        case lifted(wasTap: Bool)
        /// The control closed.
        case ended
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

    /// How long the trackpad can go without reports before the finger counts as lifted.
    static let quietLimit = 0.5
    /// How often to look at the key while a control is open without a finger. The trackpad reports nothing then.
    static let keyInterval = 1.0 / 60
    /// How long a control can stay open without a finger, in case macOS never says that the key was let go.
    private static let openLimit = 60.0

    private let debug: Bool

    /// Guards everything about the slide.
    private let lock = NSLock()
    private var board = ControlBoard()
    private var activeDevice: UInt?
    /// What the finger changes, or nil if there is nothing to change.
    private var levelControl: LevelControl?
    /// What the finger goes through, or nil if it isn't for choosing.
    private var choices: AppSwitcher?
    /// The same for the queue. The songs are nil also while they aren't known.
    private var isQueue = false
    private var songs: SongList?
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

    /// Whether the latest finger is beside the control that it goes on with, so that a click isn't a press.
    var isOutside: Bool { lock.withLock { board.isOutside } }

    /// Whether a finger is using a control, or one is still open.
    var isActive: Bool { lock.withLock { board.kind != nil } }

    /// What a click has done stays there until the key is let go, like after a tap.
    func keepOpen() { lock.withLock { board.keepOpen() } }

    private func handle(device: UInt, touches: [Touch]) {
        let held = RightOption.isHeld
        if debug { print("right option: \(held)  touches: \(touches)") }

        lock.lock()
        defer { lock.unlock() }
        if let activeDevice, activeDevice != device { return }
        lastTime = ProcessInfo.processInfo.systemUptime
        update(device: device, touches: touches, held: held)
    }

    /// Only call this with the lock.
    private func update(device: UInt, touches: [Touch], held: Bool) {
        let open = board.kind
        let event = board.update(touches: touches, triggerHeld: held, time: ProcessInfo.processInfo.systemUptime) { kind in
            if let open, open != kind { end() }
            // Before asking for the level, which takes a moment, so that the pointer stops at once.
            send { $0.events.append(.began(kind)) }
            if open != kind {
                choices = ControlActions.choices(of: kind)
                choices?.begin { [weak self] _ in self?.listed() }
                isQueue = kind.gesture == .list
                songs = nil
                if isQueue { SongQueue.shared.begin() }
            }
            levelControl = ControlActions.level(of: kind)
            guard let control = levelControl else { return 0 }
            let level = control.begin()
            if level == nil { levelControl = nil }
            send { $0.events.append(.found(kind, level)) }
            return level ?? 0
        } count: {
            isQueue ? countSongs() : choices?.count ?? 0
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
                #if DEV_BUILD
                // Only there: any program could start MagicPad with --debug and read along.
                if debug { print("window: \(choice.index) \(window.title)") }
                #else
                _ = window
                #endif
            case .finished(let action):
                if debug { print("queue: \(action)") }
                if let songs {
                    SongQueue.shared.perform(action, on: songs)
                    self.songs = songs.after(action)
                }
                guard board.kind != nil else {
                    end(action)
                    break
                }
                settle()
                send { $0.events += [.did(action), .lifted(wasTap: false)] }
            case .lifted(let wasTap):
                settle()
                send { $0.events.append(.lifted(wasTap: wasTap)) }
            case .ended:
                end()
            }
        }
        reportReach()
        if let place = board.listPlace, songs != nil {
            send {
                if case .went = $0.events.last { $0.events.removeLast() }
                $0.events.append(.went(place))
            }
        }
        if let kind = board.kind, board.isMoving, !saidMissing, isMissing(kind) {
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

    /// Whether there is nothing that this control could change or go through.
    private func isMissing(_ kind: ControlKind) -> Bool {
        switch kind.gesture {
        case .slide: return levelControl == nil
        case .choose: return choices == nil || choices?.count == 1 && choices?.windows(at: 0) == nil
        case .list: return songs == nil && !SongQueue.shared.isAsking
        default: return false
        }
    }

    /// How many songs there are, or 0 if nothing comes next. This is only asked until a finger moves. From then on, it stays the same list.
    private func countSongs() -> Int {
        let new = SongQueue.shared.list.flatMap { $0.songs.count > 1 ? $0 : nil }
        if let new, new != songs { send { $0.events.append(.opened(new)) } }
        songs = new
        return new?.songs.count ?? 0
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

    /// Closes the control, for example because the trackpad restarts.
    func cancel() { lock.withLock { giveUp() } }

    private func giveUp() {
        if board.cancel() != nil { end() }
    }

    /// Notices what the trackpad doesn't report: that the key was let go while no finger was there, and that the trackpad went quiet or
    /// disconnected. Returns how long to wait before checking again, or nil if everything is closed.
    func check() -> Double? {
        lock.withLock {
            guard board.kind != nil else { return nil }
            let quiet = ProcessInfo.processInfo.systemUptime - lastTime, held = RightOption.isHeld
            if board.touchID != nil {
                if quiet < Self.quietLimit { return Self.quietLimit - quiet }
                update(device: activeDevice ?? 0, touches: [], held: held)
            } else if !held {
                update(device: 0, touches: [], held: false)
            } else if quiet > Self.openLimit {
                giveUp()
            }
            return board.kind == nil ? nil : Self.keyInterval
        }
    }

    /// The finger lifted, and any trackpad can have the next one.
    private func settle() {
        activeDevice = nil
        if let level, level != lastSetLevel { levelControl?.set(level) }
        level = nil
    }

    private func end(_ action: ListAction? = nil) {
        settle()
        levelControl = nil
        choices?.end()
        choices = nil
        let hadSongs = songs != nil
        songs = nil
        send {
            if hadSongs { $0.events.append(.finished(action)) }
            $0.events.append(.ended)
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
