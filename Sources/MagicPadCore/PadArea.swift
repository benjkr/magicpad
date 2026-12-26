/// A rectangle on the trackpad where fingers do something, like the volume control. It can be anywhere.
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

    public struct Size: Equatable, Sendable {
        public var width: Double
        public var height: Double

        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }

        /// The smallest that slides and swipes still work on.
        public static let minForSlides = Size(width: 0.2, height: 0.08)
        /// The same for one that was turned upright. Lower than that, a finger has no way to go.
        static let minUpright = Size(width: 0.2, height: 0.16)
    }

    /// Where the volume control is until the user moves it: along the top edge.
    public static let standardVolume = PadArea(left: 0, right: 1, bottom: 0.80, top: 1)
    /// Where the song control is until the user moves it: right under the volume control, where the same finger
    /// reaches it, and away from a palm or thumb that rests on the lower half.
    public static let standardSongs = PadArea(left: 0, right: 1, bottom: 0.50, top: 0.75)

    public private(set) var left: Double
    public private(set) var right: Double
    public private(set) var bottom: Double
    public private(set) var top: Double
    /// The way fingers move on it, if the user turned it. Otherwise that goes by its shape.
    private(set) var turnedTo: PadAxis?

    public init(left: Double, right: Double, bottom: Double, top: Double) {
        self.left = left
        self.right = right
        self.bottom = bottom
        self.top = top
    }

    public init(x: Double, y: Double, size: Size) {
        self.init(
            left: x - size.width / 2, right: x + size.width / 2,
            bottom: y - size.height / 2, top: y + size.height / 2)
    }

    /// The way fingers move on it.
    public var axis: PadAxis { turnedTo ?? shapeAxis }

    private var shapeAxis: PadAxis {
        PadAxis.upright.length(of: self) > PadAxis.across.length(of: self) ? .upright : .across
    }

    /// The same place with fingers moving the other way. Turned back to what fits its shape, it goes by that again.
    var turned: PadArea {
        var area = self
        area.turnedTo = axis.other == shapeAxis ? nil : axis.other
        return area
    }

    /// The same place with fingers moving this way.
    func facing(_ axis: PadAxis) -> PadArea {
        var area = self
        area.turnedTo = axis == shapeAxis ? nil : axis
        return area
    }

    /// With the same center, or as near to it as the trackpad allows.
    func resized(to size: Size) -> PadArea {
        var area = PadArea(x: (left + right) / 2, y: (bottom + top) / 2, size: size)
        area.turnedTo = turnedTo
        return area.onTrackpad
    }

    public var size: Size { Size(width: right - left, height: top - bottom) }

    /// The area after dragging some of its edges, as far as they can go without leaving the trackpad
    /// or making it too small. Dragging all of them moves the area and keeps its size.
    /// Edges also stop at the other areas. Moving can go over them, see `clear(of:)`.
    public func dragged(_ edges: Edges, x: Double, y: Double, around others: [PadArea] = [], atLeast min: Size = .minForSlides) -> PadArea {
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
            if edges.contains(.left) { area.left = Swift.min(max(left + x, low), right - min.width) }
            if edges.contains(.right) { area.right = max(Swift.min(right + x, high), left + min.width) }
        }
        if edges.contains(.bottom) || edges.contains(.top) {
            // For a corner, this has to go by where its sides are now.
            let inLine = others.filter { $0.left < area.right - Self.tolerance && $0.right > area.left + Self.tolerance }
            let low = inLine.map(\.top).filter { $0 <= bottom + Self.tolerance }.max() ?? 0
            let high = inLine.map(\.bottom).filter { $0 >= top - Self.tolerance }.min() ?? 1
            if edges.contains(.bottom) { area.bottom = Swift.min(max(bottom + y, low), top - min.height) }
            if edges.contains(.top) { area.top = max(Swift.min(top + y, high), bottom + min.height) }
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
            up.map { y in
                var place = PadArea(left: x.low, right: x.high, bottom: y.low, top: y.high)
                place.turnedTo = turnedTo
                return place
            }
        }
        let distance = { (place: PadArea) -> Double in
            let x = (place.left - left) * PadAxis.proportion
            let y = place.bottom - bottom
            return x * x + y * y
        }
        return places
            .filter { $0.isOnTrackpad && !others.contains(where: $0.overlaps) }
            .min { distance($0) < distance($1) }
    }

    /// The nearest free place, in a smaller size if it only fits like that. Nil if there is no room at all.
    func fitted(around others: [PadArea], atLeast min: Size) -> PadArea? {
        if let place = clear(of: others) { return place }
        // Along the way it keeps its proportions until one side is as small as it can be.
        for share in stride(from: 0.9, to: -0.05, by: -0.1) {
            let smaller = Size(width: max(size.width * share, min.width), height: max(size.height * share, min.height))
            if let place = resized(to: smaller).clear(of: others) { return place }
        }
        return nil
    }

    /// Moved to the trackpad if it is over its edge.
    private var onTrackpad: PadArea { dragged(.all, x: 0, y: 0) }

    public func contains(_ touch: Touch) -> Bool {
        touch.x >= left && touch.x <= right && touch.y >= bottom && (touch.y <= top || top > 1 - Self.tolerance)
    }

    // MARK: Saving

    /// The fifth value is only there if it was turned: 0 is across and 1 upright.
    public var saved: [Double] {
        [left, right, bottom, top] + (turnedTo.map { [$0 == .upright ? 1 : 0] } ?? [])
    }

    /// Up to version 0.2.7 the area always reached the top edge, so only three values were saved.
    public init?(saved: [Double]) {
        guard (3...5).contains(saved.count) else { return nil }
        self.init(left: saved[0], right: saved[1], bottom: saved[2], top: saved.count > 3 ? saved[3] : 1)
        if saved.count == 5 { turnedTo = saved[4] == 1 ? .upright : .across }
    }
}
