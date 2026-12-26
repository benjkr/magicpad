/// A window or a screen, in points from the bottom left.
public struct Box: Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    public func overlaps(_ other: Box) -> Bool {
        x < other.x + other.width && other.x < x + width && y < other.y + other.height && other.y < y + height
    }

    public func contains(_ other: Box) -> Bool {
        x <= other.x && other.x + other.width <= x + width && y <= other.y && other.y + other.height <= y + height
    }

    /// Where it goes so that it doesn't cover a window: next to it if there is room, on the side where it moves less.
    /// Stays where it is if it doesn't cover it.
    public func moved(beside window: Box, on screen: Box, gap: Double = 16) -> Box {
        guard overlaps(window) else { return self }
        var new = self
        let sides = [window.x + window.width + gap, window.x - gap - width]
            .filter { $0 >= screen.x && $0 + width <= screen.x + screen.width }
        if let side = sides.min(by: { abs($0 - x) < abs($1 - x) }) {
            new.x = side
            return new
        }
        // No room at the sides. System Settings has its switches at the right, so this covers the left.
        new.x = screen.x + gap
        new.y = max(window.y - gap - height, screen.y + gap)
        return new
    }
}
