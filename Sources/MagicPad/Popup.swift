import AppKit

/// A window with the popup. It lies over everything and lets clicks through.
@MainActor
final class Popup {
    /// Room around it for its shadow.
    private static let margin: CGFloat = 28

    private let design: PopupDesign
    let notch: CGSize
    private let panel: NSPanel
    private let view: PopupView
    private let liquid: Liquid?
    /// How long it takes to disappear.
    var fadeTime: Double { design == .corner ? 0.4 : 0.5 }

    init(_ design: PopupDesign, notch: CGSize) {
        self.design = design
        self.notch = notch
        let size: CGSize, anchor: CGPoint
        if design == .corner {
            size = CGSize(width: 318 + 2 * Self.margin, height: PopupLayout.pillHeight + 2 * Self.margin)
            anchor = CGPoint(x: size.width - Self.margin, y: Self.margin)
        } else {
            size = CGSize(width: notch.width + 460, height: notch.height + 150)
            anchor = CGPoint(x: size.width / 2, y: 0)
        }
        liquid = design == .corner ? Liquid() : nil
        view = PopupView(design, notch: notch, size: size, anchor: anchor, liquid: liquid)
        let content = NSView(frame: CGRect(origin: .zero, size: size))
        if let liquid {
            content.addSubview(liquid.model.makeView(size: size, anchor: anchor))
        }
        content.addSubview(view)
        panel = GlassPanel(
            contentRect: content.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.contentView = content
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
        if design == .corner {
            let visible = screen.visibleFrame, overhang = Self.margin - 12
            panel.setFrameOrigin(NSPoint(
                x: visible.maxX - panel.frame.width + overhang, y: visible.maxY - panel.frame.height + overhang))
        } else {
            let middle = screen.notch?.midX ?? screen.frame.midX
            panel.setFrameOrigin(NSPoint(
                x: (middle - panel.frame.width / 2).rounded(), y: screen.frame.maxY - panel.frame.height))
        }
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
        liquid?.stop()
        panel.orderOut(nil)
    }
}
