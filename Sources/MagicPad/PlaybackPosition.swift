import Dispatch

/// How far the song or video that is playing has come.
final class PlaybackPosition: LevelControl, @unchecked Sendable {
    /// Going somewhere else takes many apps longer than a new volume does, so this doesn't happen more often.
    private static let interval = 0.15
    /// How long an app gets to report that it has gone somewhere else. Many only do so about once a second.
    private static let settling = 2.0
    /// The very end would go to the next song before the finger could turn back.
    private static let end = 1.0

    // All only used on the queue of this level, times are in seconds.
    private var duration = 0.0
    /// Where the latest slide went, and when.
    private var latest: (place: Double, duration: Double, time: Double)?
    private var lastSeek = 0.0
    /// Where to go once that is allowed again.
    private var next: Double?

    init() { super.init(name: "position") }

    /// Nil when nothing plays, or something without an end.
    override func read() -> Double? {
        guard let position = MediaControl.position() else { return nil }
        duration = position.duration
        var elapsed = position.elapsed
        if let latest, latest.duration == duration, Self.now < latest.time + Self.settling {
            elapsed = latest.place + (Self.now - latest.time) * position.rate
        }
        return min(max(elapsed / duration, 0), 1)
    }

    override func write(_ level: Double) {
        let place = min(level * duration, max(duration - Self.end, 0))
        latest = (place, duration, Self.now)
        let isWaiting = next != nil
        next = place
        guard !isWaiting else { return }
        let delay = lastSeek + Self.interval - Self.now
        guard delay > 0 else { return seek() }
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay) { [self] in
            perform { self.seek() }
        }
    }

    private func seek() {
        guard let next else { return }
        self.next = nil
        lastSeek = Self.now
        MediaControl.seek(to: next)
    }

    private static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
}
