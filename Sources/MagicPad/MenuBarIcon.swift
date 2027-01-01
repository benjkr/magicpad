import AppKit

/// The menu bar icon: a trackpad with a finger swiping up and to the right, like the app icon.
enum MenuBarIcon {
    private static let size = NSSize(width: 18, height: 18)
    private static let finger = NSRect(x: 10.1, y: 4.9, width: 4.6, height: 4.6)

    /// While MagicPad records, `RecordingDot` takes the place of the finger.
    static func make(isRecording: Bool = false) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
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

            if !isRecording { NSBezierPath(ovalIn: finger).fill() }
            return true
        }
        // macOS colors it to suit the menu bar, light or dark.
        image.isTemplate = true
        image.accessibilityDescription = isRecording ? "MagicPad, recording performance. Click to stop." : "MagicPad"
        return image
    }

    /// The finger on the icon, larger and red. It is a view of its own, because macOS takes the colors out of the icon.
    final class RecordingDot: NSView {
        init(on button: NSView) {
            super.init(frame: button.bounds)
            autoresizingMask = [.width, .height]
        }

        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: NSRect) {
            // The icon is in the middle of the button, and counted from its top.
            let middle = NSPoint(x: bounds.midX - size.width / 2 + finger.midX, y: bounds.midY + size.height / 2 - finger.midY)
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: NSRect(x: middle.x, y: middle.y, width: 0, height: 0).insetBy(dx: -3.5, dy: -3.5)).fill()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
