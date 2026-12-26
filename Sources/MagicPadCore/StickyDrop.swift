/// What is left of a jump, on its way to 0 like something on a spring.
public struct Spring: Equatable, Sendable {
    public private(set) var distance = 0.0, speed = 0.0
    private var stiffness = 700.0, damping = 34.0

    public init() {}

    public var isAtRest: Bool { isAtRest(within: 0.1) }
    public func isAtRest(within distance: Double) -> Bool { abs(self.distance) < distance && abs(speed) < distance * 20 }

    public mutating func jump(by distance: Double, stiffness: Double, damping: Double) {
        set(distance: self.distance + distance, stiffness: stiffness, damping: damping)
    }

    /// Keeps its speed.
    public mutating func set(distance: Double, stiffness: Double, damping: Double) {
        self.distance = distance
        self.stiffness = stiffness
        self.damping = damping
    }

    @discardableResult
    public mutating func step(by time: Double) -> Double {
        var left = time
        while left > 0.000001 {
            let step = min(left, 1.0 / 240)
            speed += (-stiffness * distance - damping * speed) * step
            distance += speed * step
            left -= step
        }
        return distance
    }
}

/// A drop that sticks a little to the thing it is on.
///
/// It has a body, which leans toward the finger and goes to the next thing right away, and a tail, which comes just behind it.
/// So it gets longer on its way, but stays one drop.
public struct StickyDrop: Equatable, Sendable {
    public typealias Point = LiquidOutline.Point

    /// What the drop holds on to, and where the finger pulls it.
    public struct Hold: Equatable, Sendable {
        /// Another number is another thing.
        public var thing: Int
        /// Its middle. It can move, and the drop comes along.
        public var place: Point
        public var pull: Point
        /// Without a finger, the drop goes back.
        public var isPulled: Bool

        public init(thing: Int, place: Point, pull: Point, isPulled: Bool) {
            self.thing = thing
            self.place = place
            self.pull = pull
            self.isPulled = isPulled
        }
    }

    /// About as big as the things in a row are.
    public var size: Double
    private var hold: Hold?
    /// What each part still has to catch up with.
    private var bodyX = Spring(), bodyY = Spring(), tailX = Spring(), tailY = Spring()
    /// On the way to another row, how far it had to go up or down and to the side. Nil within a row.
    private var climb: Point?
    private var isRising = false
    /// How far the tail can be behind the body, in sizes.
    private static let longest = 0.45

    public init(size: Double) { self.size = size }

    public var isMoving: Bool { [bodyX, bodyY, tailX, tailY].contains { !$0.isAtRest } }

    /// The middle of each part.
    public var body: Point {
        guard let hold else { return Point(x: 0, y: 0) }
        return Point(x: hold.place.x + hold.pull.x * 0.35 + bodyX.distance, y: hold.place.y + hold.pull.y * 0.35 + bodyY.distance)
    }
    public var tail: Point {
        guard let hold else { return Point(x: 0, y: 0) }
        return Point(x: hold.place.x + tailX.distance, y: hold.place.y + tailY.distance)
    }

    /// The same thing can be somewhere else now. Another one makes the drop go there. `isLevel` is false on the way to another row.
    public mutating func step(by time: Double, _ new: Hold, isLevel: Bool = true) {
        if let hold, hold.thing != new.thing || hold.isPulled != new.isPulled {
            let old = (body: body, tail: tail)
            self.hold = new
            if hold.thing != new.thing {
                climb = isLevel ? nil : Point(x: abs(old.body.x - body.x), y: abs(old.body.y - body.y))
                isRising = new.place.y > hold.place.y
            }
            Self.go(&bodyX, by: old.body.x - body.x, isLevel ? (1000, 54) : (800, 50))
            Self.go(&bodyY, by: old.body.y - body.y, isLevel ? (1000, 54) : (680, 44))
            Self.go(&tailX, by: old.tail.x - tail.x, isLevel ? (640, 46) : (760, 50))
            Self.go(&tailY, by: old.tail.y - tail.y, isLevel ? (640, 46) : (560, 42))
        }
        hold = new
        move(&bodyX, &bodyY, by: time)
        move(&tailX, &tailY, by: time)
        let far = Self.length(tail.x - body.x, tail.y - body.y), most = Self.longest * size
        if far > most {
            tailX.shift(by: (body.x - tail.x) * (1 - most / far))
            tailY.shift(by: (body.y - tail.y) * (1 - most / far))
        }
    }

    /// To another row, it rises first and then goes to the side, and the other way round on its way back. So it stays in the
    /// glass that joins the two.
    private func move(_ x: inout Spring, _ y: inout Spring, by time: Double) {
        guard let climb else {
            x.step(by: time)
            y.step(by: time)
            return
        }
        /// How soon the second one starts: when the first one has less than this share of its way left.
        func share(_ spring: Spring, of way: Double) -> Double {
            way < 1 ? 1 : 1 - Self.ease((abs(spring.distance) / way - 0.12) / 0.5)
        }
        if isRising {
            y.step(by: time)
            x.step(by: time * share(y, of: climb.y))
        } else {
            x.step(by: time)
            y.step(by: time * share(x, of: climb.x))
        }
    }

    /// `box` says how big the drop is around a point. It is exactly that box once it rests. On its way it is one long box around
    /// both ends, because the edge of two that flow together has steps.
    public func shape(_ box: (Point) -> LiquidBox) -> LiquidBox {
        let body = body, tail = tail, there = box(Point(x: (body.x + tail.x) / 2, y: (body.y + tail.y) / 2))
        // What moves fast gets longer and thinner.
        let speed = (abs(bodyX.speed) - abs(bodyY.speed)) / size * 0.011, stretch = min(max(speed, -0.08), 0.08)
        return LiquidBox(
            x: there.x, y: there.y, width: there.halfWidth * 2 * (1 + stretch) + abs(body.x - tail.x),
            height: there.halfHeight * 2 * (1 - stretch) + abs(body.y - tail.y), radius: there.radius)
    }

    private static func go(_ spring: inout Spring, by distance: Double, _ kind: (Double, Double)) {
        spring.jump(by: distance, stiffness: kind.0, damping: kind.1)
    }
    private static func length(_ x: Double, _ y: Double) -> Double { (x * x + y * y).squareRoot() }
    private static func ease(_ share: Double) -> Double {
        let share = min(max(share, 0), 1)
        return share * share * (3 - 2 * share)
    }
}

extension Spring {
    /// Without a change of its speed.
    fileprivate mutating func shift(by distance: Double) { set(distance: self.distance + distance, stiffness: stiffness, damping: damping) }
}
