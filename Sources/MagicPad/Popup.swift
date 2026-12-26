import AppKit

/// A window with the popup. It lies over everything and lets clicks through.
@MainActor
final class Popup {
    let notch: Notch
    private let panel: NSPanel
    private let view: PopupView
    /// How long it takes to disappear.
    static let fadeTime = 0.5

    init(notch: Notch) {
        self.notch = notch
        let size = CGSize(width: notch.size.width + 460, height: notch.size.height + 150)
        view = PopupView(notch: notch, size: size)
        panel = GlassPanel(
            contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.liesOverEverything()
    }

    var isVisible: Bool { panel.isVisible }
    var isOpen: Bool { view.isOpen }

    /// Gets ready, still invisible, so that it can appear at once.
    func prepare(on screen: NSScreen) {
        let middle = screen.popupNotch.middle
        panel.setFrameOrigin(NSPoint(
            x: (middle - panel.frame.width / 2).rounded(), y: screen.frame.maxY - panel.frame.height))
        panel.showInEverySpace()
    }

    func show(_ state: PopupState, isSkip: Bool = false) {
        panel.alphaValue = 1
        view.show(state, isSkip: isSkip)
    }

    /// Moves once as if it was used, but too faint to see. The first time, macOS takes much longer to draw glass.
    func rehearse(on screen: NSScreen) {
        prepare(on: screen)
        panel.alphaValue = 0.01
        view.show(PopupState())
    }

    func hide() { view.hide() }

    func close() {
        panel.orderOut(nil)
    }
}
