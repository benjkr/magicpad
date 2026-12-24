import Foundation

/// How far the build of an update is, going by what the build script has printed so far.
/// The build has few steps and the long ones say nothing until they are done, so between two steps
/// this moves ever more slowly towards the next one, without reaching it.
public struct BuildProgress: Sendable {
    /// What is printed when a step is done, and how much of the work is done then.
    private static let steps: [(text: String, share: Double)] = [
        ("Compiling MagicPadCore ", 0.3), ("Compiling MagicPad ", 0.9), ("Built ", 1),
    ]

    public private(set) var fraction = 0.0
    public var isBuilt: Bool { done == Self.steps.count }

    private var done = 0
    private var stepStart: Double
    /// About how many seconds a step takes, which depends on the Mac.
    private var pace = 10.0

    public init(time: Double) { stepStart = time }

    public mutating func update(log: String, time: Double) {
        let reached = (Self.steps.lastIndex { log.contains($0.text) } ?? -1) + 1
        if reached > done {
            if done == 0 { pace = max(2, time - stepStart) }
            done = reached
            stepStart = time
        }
        let share = done == 0 ? 0 : Self.steps[done - 1].share
        let next = isBuilt ? 1 : Self.steps[done].share
        let estimate = share + (next - share) * (1 - exp(-(time - stepStart) / pace))
        fraction = max(fraction, estimate)
    }
}
