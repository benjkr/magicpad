/// How far a point is from the edge of a part, less than 0 inside, and in which direction the edge looks there.
struct LiquidEdge {
    var distance, right, up: Double

    /// Two parts that are near each other flow together where their edges meet at an angle. Where both look in the same direction,
    /// one lies over the other, and more liquid there would be a hump.
    mutating func flow(into other: LiquidEdge, blend: Double) {
        let turn = min((1 - right * other.right - up * other.up) * 2, 1), blend = blend * turn
        let near = max(blend - abs(distance - other.distance), 0)
        // How much of the edge between them belongs to the one that is farther away.
        let share = blend > 0 ? near / blend / 2 : 0, isOther = other.distance < distance, part = isOther ? 1 - share : share
        distance = min(distance, other.distance) - near * share / 2
        right += (other.right - right) * part
        up += (other.up - up) * part
    }
}

/// A box with round corners that flows together with others like a liquid.
public struct LiquidBox: Equatable, Sendable {
    public var x, y, halfWidth, halfHeight, radius: Double

    /// Around this point.
    public init(x: Double, y: Double, width: Double, height: Double, radius: Double) {
        self.x = x
        self.y = y
        halfWidth = max(width / 2, 0)
        halfHeight = max(height / 2, 0)
        self.radius = max(min(radius, halfWidth, halfHeight), 0)
    }

    func edge(_ x: Double, _ y: Double) -> LiquidEdge {
        let right = abs(x - self.x) - halfWidth + radius, up = abs(y - self.y) - halfHeight + radius
        let sideX = x < self.x ? -1.0 : 1, sideY = y < self.y ? -1.0 : 1
        if right > 0, up > 0 {
            let length = (right * right + up * up).squareRoot()
            return LiquidEdge(distance: length - radius, right: right / length * sideX, up: up / length * sideY)
        }
        return right > up
            ? LiquidEdge(distance: right - radius, right: sideX, up: 0) : LiquidEdge(distance: up - radius, right: 0, up: sideY)
    }
}

extension LiquidBox {
    /// Bigger by this much on every side.
    public func grown(by more: Double) -> LiquidBox {
        LiquidBox(x: x, y: y, width: (halfWidth + more) * 2, height: (halfHeight + more) * 2, radius: radius + more)
    }
}

/// The line around several boxes, as if they were drops: where two are close, they grow together with a soft curve.
public enum LiquidOutline {
    public struct Point: Equatable, Sendable {
        public var x, y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    /// Closed lines, each with the inside on its left. `blend` is how near two have to be to flow together: at a quarter of
    /// that from both, there is already liquid. `step` is about how far the points are apart.
    public static func lines(around boxes: [LiquidBox], blend: Double, step: Double = 3) -> [[Point]] {
        guard let first = boxes.first else { return [] }
        var (left, right) = (first.x, first.x), (bottom, top) = (first.y, first.y)
        for box in boxes {
            left = min(left, box.x - box.halfWidth)
            right = max(right, box.x + box.halfWidth)
            bottom = min(bottom, box.y - box.halfHeight)
            top = max(top, box.y + box.halfHeight)
        }
        // Always on the same grid, so that what stands still doesn't tremble while something else grows.
        let room = blend / 4 + 2 * step
        left = ((left - room) / step).rounded(.down) * step
        bottom = ((bottom - room) / step).rounded(.down) * step
        let columns = Int(((right + room - left) / step).rounded(.up)) + 1
        let rows = Int(((top + room - bottom) / step).rounded(.up)) + 1

        var field = [Double](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            let y = bottom + Double(row) * step
            for column in 0..<columns {
                let x = left + Double(column) * step
                var edge = first.edge(x, y)
                for box in boxes.dropFirst() { edge.flow(into: box.edge(x, y), blend: blend) }
                field[row * columns + column] = edge.distance
            }
        }

        // The line crosses the edges of the grid's cells. Each crossing knows the next one. Even numbers are the edges to the
        // right of a point, and odd ones those above it.
        var next = [Int32](repeating: -1, count: columns * rows * 2)
        for row in 0..<rows - 1 {
            for column in 0..<columns - 1 {
                let here = row * columns + column, above = here + columns
                let corners = (field[here] < 0 ? 1 : 0) | (field[here + 1] < 0 ? 2 : 0)
                    | (field[above + 1] < 0 ? 4 : 0) | (field[above] < 0 ? 8 : 0)
                if corners == 0 || corners == 15 { continue }
                let south = here * 2, north = above * 2, west = here * 2 + 1, east = (here + 1) * 2 + 1
                func go(_ from: Int, _ to: Int) { next[from] = Int32(to) }
                switch corners {
                case 1: go(south, west)
                case 2: go(east, south)
                case 3: go(east, west)
                case 4: go(north, east)
                case 5: go(south, west); go(north, east)
                case 6: go(north, south)
                case 7: go(north, west)
                case 8: go(west, north)
                case 9: go(south, north)
                case 10: go(east, south); go(west, north)
                case 11: go(east, north)
                case 12: go(west, east)
                case 13: go(south, east)
                default: go(west, south)
                }
            }
        }

        func point(_ edge: Int) -> Point {
            let start = edge / 2, isUp = edge % 2 == 1, end = isUp ? start + columns : start + 1
            let share = field[start] / (field[start] - field[end])
            return Point(
                x: left + (Double(start % columns) + (isUp ? 0 : share)) * step,
                y: bottom + (Double(start / columns) + (isUp ? share : 0)) * step)
        }
        var lines: [[Point]] = []
        for start in next.indices where next[start] >= 0 {
            var line: [Point] = [], edge = start
            while next[edge] >= 0 {
                line.append(point(edge))
                let following = Int(next[edge])
                next[edge] = -1
                edge = following
            }
            if line.count > 2 { lines.append(rounded(line)) }
        }
        return lines
    }

    /// Without the small steps where one part only just sticks out from under another. A round corner stays the same to the eye.
    private static func rounded(_ line: [Point]) -> [Point] {
        var line = line
        for _ in 0..<4 {
            var before = line[line.count - 1]
            let first = line[0]
            for index in line.indices {
                let here = line[index], after = index + 1 < line.count ? line[index + 1] : first
                line[index] = Point(x: (before.x + 2 * here.x + after.x) / 4, y: (before.y + 2 * here.y + after.y) / 4)
                before = here
            }
        }
        return line
    }
}
