import Foundation

/// A level that a slide changes, like the volume or the brightness.
///
/// Changing one can take milliseconds, about as long as the time between two reports from the trackpad.
/// So changes are made in the background, and a new one replaces one that is still waiting: the level
/// can never lag behind by more than one change.
///
/// Subclasses say how to read and write it. Both only run on the queue of this level.
class LevelControl: @unchecked Sendable {
    private let queue: DispatchQueue
    private let lock = NSLock()
    /// The level that is waiting to be set.
    private var wanted: Double?

    init(name: String) { queue = DispatchQueue(label: "MagicPad.\(name)", qos: .userInteractive) }

    /// Called when a slide begins. The current level from 0 to 1, or nil when this Mac doesn't have it or
    /// doesn't allow changing it. The trackpad waits for this, so it may only take a few milliseconds.
    func read() -> Double? { nil }

    func write(_ level: Double) {}

    /// Call this when a slide begins.
    final func begin() -> Double? {
        // This also waits for the last change of the previous slide.
        queue.sync { read() }
    }

    /// Returns immediately.
    final func set(_ level: Double) {
        let isFirst = lock.withLock {
            defer { wanted = level }
            return wanted == nil
        }
        guard isFirst else { return }
        queue.async { [self] in
            let next = lock.withLock {
                defer { wanted = nil }
                return wanted
            }
            if let next { write(next) }
        }
    }

    /// For anything else that has to do with this level, like muting. Returns immediately.
    final func perform(_ work: @escaping () -> Void) { queue.async(execute: work) }
}
