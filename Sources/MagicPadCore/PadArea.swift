/// A rectangle on the trackpad where fingers do something, like the volume area. It can be anywhere.
/// Values run 0...1 from the bottom-left corner, like `Touch`.
public struct PadArea: Equatable, Sendable {
    public struct Edges: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let left = Edges(rawValue: 1)
        public static let right = Edges(rawValue: 2)
        public static let bottom = Edges(rawValue: 4)
        public static let top = Edges(rawValue: 8)
        public static let all: Edges = [.left, .right, .bottom, .top]
    }

    /// Where the volume area is until the user moves it: along the top edge.
    public static let standardVolume = PadArea(left: 0, right: 1, bottom: 0.80, top: 1)
    static let minWidth = 0.3
    static let minHeight = 0.08

    public private(set) var left: Double
    public private(set) var right: Double
    public private(set) var bottom: Double
    public private(set) var top: Double

    public init(left: Double, right: Double, bottom: Double, top: Double) {
        self.left = left
        self.right = right
        self.bottom = bottom
        self.top = top
    }

    /// The area after dragging some of its edges, as far as they can go without leaving the trackpad
    /// or making it too small. Dragging all of them moves the area and keeps its size.
    public func dragged(_ edges: Edges, x: Double, y: Double) -> PadArea {
        var area = self
        if edges == .all {
            (area.left, area.right) = Self.shift(left, right, by: x)
            (area.bottom, area.top) = Self.shift(bottom, top, by: y)
            return area
        }
        if edges.contains(.left) { area.left = min(max(left + x, 0), right - Self.minWidth) }
        if edges.contains(.right) { area.right = max(min(right + x, 1), left + Self.minWidth) }
        if edges.contains(.bottom) { area.bottom = min(max(bottom + y, 0), top - Self.minHeight) }
        if edges.contains(.top) { area.top = max(min(top + y, 1), bottom + Self.minHeight) }
        return area
    }

    /// Ends at exactly 0 or 1, because an area at the edge also gets the fingers beyond it.
    private static func shift(_ low: Double, _ high: Double, by distance: Double) -> (Double, Double) {
        if low + distance <= 0 { return (0, high - low) }
        if high + distance >= 1 { return (1 - (high - low), 1) }
        return (low + distance, high + distance)
    }

    public func contains(_ touch: Touch) -> Bool {
        touch.x >= left && touch.x <= right && touch.y >= bottom && (touch.y <= top || top == 1)
    }

    // MARK: Saving

    public var saved: [Double] { [left, right, bottom, top] }

    /// Up to version 0.2.7 the area always reached the top edge, so only three values were saved.
    public init?(saved: [Double]) {
        guard saved.count == 3 || saved.count == 4 else { return nil }
        self.init(left: saved[0], right: saved[1], bottom: saved[2], top: saved.count == 4 ? saved[3] : 1)
    }
}
