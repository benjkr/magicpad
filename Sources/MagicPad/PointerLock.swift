import AppKit

/// Holds the pointer still while a finger is on the volume area, and catches clicks so that
/// pressing the trackpad there doesn't click whatever is under the pointer.
/// None of this needs the Accessibility permission, unlike blocking the events themselves.
@MainActor
final class PointerLock: NSObject {
    /// Called when the trackpad is pressed, or tapped with Tap to Click turned on.
    var onPress: (() -> Void)?

    /// Keeps the pointer still between slides too, while practicing in the area window.
    var staysFrozen = false {
        didSet { updateFreeze() }
    }

    private var isEngaged = false
    /// Where the pointer is being held, or nil while it is free.
    private var anchor: CGPoint?
    private let shield: NSPanel
    private static let shieldSize: CGFloat = 40

    override init() {
        let frame = NSRect(x: 0, y: 0, width: Self.shieldSize, height: Self.shieldSize)
        shield = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        super.init()
        let view = ShieldView(frame: frame)
        view.onPress = { [weak self] in self?.onPress?() }
        shield.contentView = view
        shield.isOpaque = false
        shield.backgroundColor = .clear
        shield.hasShadow = false
        shield.hidesOnDeactivate = false
        // Setting this explicitly makes a see-through window catch clicks.
        shield.ignoresMouseEvents = false
        shield.liesOverEverything()
    }

    func engage() {
        guard !isEngaged else { return }
        isEngaged = true
        updateFreeze()

        NSObject.cancelPreviousPerformRequests(withTarget: self)
        let pointer = NSEvent.mouseLocation
        shield.setFrameOrigin(NSPoint(
            x: pointer.x - Self.shieldSize / 2, y: pointer.y - Self.shieldSize / 2))
        shield.showInEverySpace()
    }

    /// Puts the pointer back if it moved anyway.
    func hold() {
        guard let anchor, let now = CGEvent(source: nil)?.location, now != anchor else { return }
        CGWarpMouseCursorPosition(anchor)
    }

    func release() {
        guard isEngaged else { return }
        isEngaged = false
        updateFreeze()
        // With Tap to Click, the click arrives a moment after the finger has lifted.
        perform(#selector(lowerShield), with: nil, afterDelay: 0.4)
    }

    private func updateFreeze() {
        if isEngaged || staysFrozen {
            guard anchor == nil else { return }
            anchor = CGEvent(source: nil)?.location
            CGAssociateMouseAndMouseCursorPosition(0)
        } else if anchor != nil {
            hold()
            anchor = nil
            // Has to come after the warp, which otherwise freezes the pointer for a moment.
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }

    @objc private func lowerShield() {
        shield.orderOut(nil)
    }
}

private final class ShieldView: NSView {
    var onPress: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPress?() }
    override func rightMouseDown(with event: NSEvent) {
        // While Control is held, macOS makes this out of a normal press.
        if event.modifierFlags.contains(.control) { onPress?() }
    }
}
