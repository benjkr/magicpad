import Foundation
import MagicPadCore

/// Turns the fingers on the trackpad into volume and skipped songs.
///
/// This happens on the trackpad's own thread, so the volume follows the finger whatever the main
/// thread is doing. The main thread only gets reports of what to show, and if it falls behind,
/// it gets the latest state instead of a queue of old ones.
final class SlideTracker: @unchecked Sendable {
    /// What the finger on an area is doing.
    struct Slide: Equatable {
        enum Action: Equatable {
            /// The level is nil when the output has no volume control.
            case volume(Double?)
            /// Nil until it has gone far enough to skip a song.
            case song(Skip?)
        }

        var touchID: Int32
        var action: Action
    }

    enum Event {
        /// A press only does something in the volume area.
        case began(canPress: Bool)
        /// The volume when the slide began, or nil when the output has no volume control.
        case found(Double?)
        case changed(Double)
        case noVolumeControl
        case skipped(Skip)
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
    private let volume = SystemVolume()

    /// Guards everything about the slide.
    private let lock = NSLock()
    private var strip = VolumeStrip()
    /// Only one of the two strips has a finger at a time.
    private var songs = SongStrip()
    private var activeDevice: UInt?
    /// Whether the current output accepted a volume when the slide began.
    private var hasVolume = false
    private var saidNoVolume = false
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

    var area: PadArea {
        get { lock.withLock { strip.area } }
        set { lock.withLock { strip.area = newValue } }
    }

    var songArea: PadArea {
        get { lock.withLock { songs.area } }
        set { lock.withLock { songs.area = newValue } }
    }

    var jumpsToFinger: Bool {
        get { lock.withLock { strip.jumpsToFinger } }
        set { lock.withLock { strip.jumpsToFinger = newValue } }
    }

    /// Whether reports include every movement, also without a slide. Otherwise the main thread is
    /// left alone during normal use of the trackpad.
    var reportsTouches: Bool {
        get { lock.withLock { sendsTouches } }
        set { lock.withLock { sendsTouches = newValue } }
    }

    // MARK: Sliding

    /// Whether the finger has started to slide, rather than just touching.
    var isMoving: Bool { lock.withLock { strip.isMoving } }

    private func handle(device: UInt, touches: [Touch]) {
        let held = RightOption.isHeld
        if debug { print("right option: \(held)  touches: \(touches)") }

        lock.lock()
        defer { lock.unlock() }
        if let activeDevice, activeDevice != device { return }
        lastTime = ProcessInfo.processInfo.systemUptime
        // The volume goes first, so something that rests on the song area never blocks it. But a finger
        // that swipes from there into the volume area doesn't change the volume.
        let free = songs.isActive ? touches.filter { $0.id != songs.touchID } : touches
        let event = strip.update(touches: free, triggerHeld: held, time: lastTime) {
            // Before asking for the volume, which takes a moment, so that the pointer stops at once.
            send { $0.events.append(.began(canPress: true)) }
            let level = volume.begin()
            hasVolume = level != nil
            send { $0.events.append(.found(level)) }
            return level ?? 0
        }

        switch event {
        case .began:
            _ = songs.cancel()
            activeDevice = device
            level = nil
            lastSetLevel = nil
            saidNoVolume = false
        case .changed(let level) where hasVolume:
            self.level = level
            // Half-percent steps, plus the exact ends, are finer than anyone can hear.
            if lastSetLevel.map({ abs(level - $0) >= 0.005 }) ?? true || level == 0 || level == 1 {
                volume.set(level)
                lastSetLevel = level
            }
            send {
                if case .changed = $0.events.last { $0.events.removeLast() }
                $0.events.append(.changed(level))
            }
        case .ended(let wasTap):
            end(wasTap: wasTap)
        case nil where !strip.isActive:
            updateSongs(device: device, touches: touches, held: held)
        default:
            break
        }
        if strip.isMoving, !hasVolume, !saidNoVolume {
            saidNoVolume = true
            send { $0.events.append(.noVolumeControl) }
        }

        // The pointer has to be held still with every movement of a slide.
        guard isActive || sendsTouches else { return }
        let slide = strip.touchID.map { Slide(touchID: $0, action: .volume(hasVolume ? strip.level : nil)) }
            ?? songs.touchID.map { Slide(touchID: $0, action: .song(songs.skip)) }
        send {
            if sendsTouches { $0.touches[device] = touches }
            $0.slide = slide
        }
    }

    private func updateSongs(device: UInt, touches: [Touch], held: Bool) {
        switch songs.update(touches: touches, triggerHeld: held) {
        case .began:
            activeDevice = device
            send { $0.events.append(.began(canPress: false)) }
        case .skipped(let skip):
            MediaControl.skip(skip)
            if debug { print("skip: \(skip)") }
            send { $0.events.append(.skipped(skip)) }
        case .ended:
            end(wasTap: false)
        case nil:
            break
        }
    }

    private var isActive: Bool { strip.isActive || songs.isActive }

    /// Gives up the slide, for example because the trackpad restarts.
    func cancel() { lock.withLock { giveUp() } }

    private func giveUp() {
        let hadVolume = strip.cancel() != nil
        let hadSong = songs.cancel() != nil
        if hadVolume || hadSong { end(wasTap: false) }
    }

    /// Gives up the slide if the trackpad went quiet or disconnected. Returns how long to wait before
    /// checking again, or nil if there is no slide any more.
    func cancelIfQuiet() -> Double? {
        lock.withLock {
            guard isActive else { return nil }
            let left = lastTime + Self.quietLimit - ProcessInfo.processInfo.systemUptime
            if left > 0 { return left }
            giveUp()
            return nil
        }
    }

    private func end(wasTap: Bool) {
        activeDevice = nil
        if let level, level != lastSetLevel { volume.set(level) }
        level = nil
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
