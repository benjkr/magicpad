import AppKit

/// The menu bar icon: a trackpad with a finger swiping up and to the right, like the app icon.
enum MenuBarIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()
            let trackpad = NSBezierPath(
                roundedRect: NSRect(x: 0.75, y: 2.75, width: 16.5, height: 12.5), xRadius: 3, yRadius: 3)
            trackpad.lineWidth = 1.5
            trackpad.stroke()

            let trail = NSBezierPath()
            trail.move(to: NSPoint(x: 4.1, y: 12.1))
            trail.curve(
                to: NSPoint(x: 8.6, y: 7.7),
                controlPoint1: NSPoint(x: 5.03, y: 9.7), controlPoint2: NSPoint(x: 6.53, y: 8.23))
            trail.lineWidth = 1.5
            trail.lineCapStyle = .round
            trail.stroke()

            NSBezierPath(ovalIn: NSRect(x: 10.1, y: 4.9, width: 4.6, height: 4.6)).fill()
            return true
        }
        // macOS colors it to suit the menu bar, light or dark.
        image.isTemplate = true
        image.accessibilityDescription = "MagicPad"
        return image
    }
}
