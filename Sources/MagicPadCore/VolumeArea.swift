/// The part of the trackpad that acts as the volume slider. It always reaches the top edge.
/// Values run 0...1 from the bottom-left corner, like `Touch`.
public struct VolumeArea: Equatable, Sendable {
    public enum Edge: Sendable { case left, right, bottom }

    public static let standard = VolumeArea(left: 0, right: 1, bottom: 0.80)
    static let minWidth = 0.3
    static let minHeight = 0.08

    public private(set) var left: Double
    public private(set) var right: Double
    public private(set) var bottom: Double

    public init(left: Double, right: Double, bottom: Double) {
        self.left = left
        self.right = right
        self.bottom = bottom
    }

    /// Moves one edge as far as it can go without leaving the trackpad or making the area too small.
    public mutating func move(_ edge: Edge, to position: Double) {
        switch edge {
        case .left: left = min(max(position, 0), right - Self.minWidth)
        case .right: right = max(min(position, 1), left + Self.minWidth)
        case .bottom: bottom = min(max(position, 0), 1 - Self.minHeight)
        }
    }

    public func contains(_ touch: Touch) -> Bool {
        touch.y >= bottom && touch.x >= left && touch.x <= right
    }

    /// Where the full volume range fits. A finger's center cannot reach the trackpad's physical
    /// edges, so the range stops a little short of them.
    var usableX: ClosedRange<Double> { max(left, 0.05)...min(right, 0.95) }
}
