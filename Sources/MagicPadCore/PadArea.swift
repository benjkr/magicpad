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
    /// Where the song area is until the user moves it: right under the volume area, where the same finger
    /// reaches it, and away from a palm or thumb that rests on the lower half.
    public static let standardSongs = PadArea(left: 0, right: 1, bottom: 0.50, top: 0.75)
    static let minWidth = 0.2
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
    /// Edges also stop at the other areas. Moving can go over them, see `clear(of:)`.
    public func dragged(_ edges: Edges, x: Double, y: Double, around others: [PadArea] = []) -> PadArea {
        var area = self
        if edges == .all {
            (area.left, area.right) = Self.shift(left, right, by: x)
            (area.bottom, area.top) = Self.shift(bottom, top, by: y)
            return area
        }
        // An area it already overlaps doesn't hold it back.
        let others = others.filter { !$0.overlaps(self) }
        if edges.contains(.left) || edges.contains(.right) {
            let beside = others.filter { $0.bottom < top - Self.tolerance && $0.top > bottom + Self.tolerance }
            let low = beside.map(\.right).filter { $0 <= left + Self.tolerance }.max() ?? 0
            let high = beside.map(\.left).filter { $0 >= right - Self.tolerance }.min() ?? 1
            if edges.contains(.left) { area.left = min(max(left + x, low), right - Self.minWidth) }
            if edges.contains(.right) { area.right = max(min(right + x, high), left + Self.minWidth) }
        }
        if edges.contains(.bottom) || edges.contains(.top) {
            // For a corner, this has to go by where its sides are now.
            let inLine = others.filter { $0.left < area.right - Self.tolerance && $0.right > area.left + Self.tolerance }
            let low = inLine.map(\.top).filter { $0 <= bottom + Self.tolerance }.max() ?? 0
            let high = inLine.map(\.bottom).filter { $0 >= top - Self.tolerance }.min() ?? 1
            if edges.contains(.bottom) { area.bottom = min(max(bottom + y, low), top - Self.minHeight) }
            if edges.contains(.top) { area.top = max(min(top + y, high), bottom + Self.minHeight) }
        }
        return area
    }

    /// Ends at exactly 0 or 1, because an area at the edge also gets the fingers beyond it.
    private static func shift(_ low: Double, _ high: Double, by distance: Double) -> (Double, Double) {
        if low + distance <= 0 { return (0, high - low) }
        if high + distance >= 1 { return (1 - (high - low), 1) }
        return (low + distance, high + distance)
    }

    // MARK: Other areas

    /// Areas that only touch don't overlap, also when a calculation is off by a hair.
    private static let tolerance = 1e-9

    public func overlaps(_ other: PadArea) -> Bool {
        left < other.right - Self.tolerance && right > other.left + Self.tolerance
            && bottom < other.top - Self.tolerance && top > other.bottom + Self.tolerance
    }

    private var isOnTrackpad: Bool { left >= 0 && right <= 1 && bottom >= 0 && top <= 1 }

    /// The nearest place where an area of this size overlaps none of the others, or nil if there is none.
    public func clear(of others: [PadArea]) -> PadArea? {
        let width = right - left, height = top - bottom
        var across: [(low: Double, high: Double)] = [(left, right), (0, width), (1 - width, 1)]
        var up: [(low: Double, high: Double)] = [(bottom, top), (0, height), (1 - height, 1)]
        for other in others {
            across += [(other.right, other.right + width), (other.left - width, other.left)]
            up += [(other.top, other.top + height), (other.bottom - height, other.bottom)]
        }
        let places = across.flatMap { x in
            up.map { y in PadArea(left: x.low, right: x.high, bottom: y.low, top: y.high) }
        }
        let distance = { (place: PadArea) -> Double in
            // Trackpads are about 1.6 times as wide as they are high.
            let x = (place.left - left) * 1.6
            let y = place.bottom - bottom
            return x * x + y * y
        }
        return places
            .filter { $0.isOnTrackpad && !others.contains(where: $0.overlaps) }
            .min { distance($0) < distance($1) }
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
