import AppKit
import SwiftUI

/// The small glass popup in the top-right corner of the screen. macOS only shows its own for
/// the volume keys.
@MainActor
final class Overlay: NSObject {
    enum Content {
        case volume(Double)
        case noVolumeControl
        case playPause
    }

    private let panel: NSPanel
    private let model = OverlayModel()

    override init() {
        let content = NSHostingView(rootView: OverlayView(model: model))
        panel = GlassPanel(
            contentRect: NSRect(origin: .zero, size: content.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.contentView = content
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    func show(_ content: Content) {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        model.content = content
        if !panel.isVisible {
            moveToCorner()
            panel.orderFrontRegardless()
        }
        if !model.isShown { model.isShown = true }
    }

    /// Lingers for a moment and fades out, like the Mac's own.
    func hide() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        perform(#selector(fadeOut), with: nil, afterDelay: 0.7)
    }

    @objc private func fadeOut() {
        model.isShown = false
        perform(#selector(close), with: nil, afterDelay: 0.4)
    }

    @objc private func close() {
        panel.orderOut(nil)
    }

    private func moveToCorner() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        else { return }
        let visible = screen.visibleFrame
        let overhang = OverlayView.margin - 12
        panel.setFrameOrigin(NSPoint(
            x: visible.maxX - panel.frame.width + overhang,
            y: visible.maxY - panel.frame.height + overhang))
    }
}

@MainActor
private final class OverlayModel: ObservableObject {
    @Published var content = Overlay.Content.volume(0)
    @Published var isShown = false
}

private struct OverlayView: View {
    /// Room around the glass for its shadow.
    static let margin: CGFloat = 28
    private static let barWidth: CGFloat = 208

    @ObservedObject var model: OverlayModel

    var body: some View {
        content
            .frame(height: 48)
            .panelGlass(in: Capsule())
            .overlay(GlassRim(shape: Capsule()))
            .opacity(model.isShown ? 1 : 0)
            .scaleEffect(model.isShown ? 1 : 0.94, anchor: .topTrailing)
            .animation(.easeOut(duration: 0.25), value: model.isShown)
            // A fixed size, so the panel never has to resize.
            .frame(width: 280, height: 48, alignment: .trailing)
            .padding(Self.margin)
    }

    @ViewBuilder
    private var content: some View {
        switch model.content {
        case .volume(let level):
            HStack(spacing: 12) {
                Image(
                    systemName: level == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
                    variableValue: level)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 26)
                VolumeBar(level: level)
                    .frame(width: Self.barWidth, height: 6)
            }
            .frame(width: 280)
        case .noVolumeControl:
            Label("No Volume Control", systemImage: "speaker.slash.fill")
                .padding(.horizontal, 20)
        case .playPause:
            Image(systemName: "playpause.fill")
                .font(.system(size: 18, weight: .medium))
                .frame(width: 76)
        }
    }
}

private struct VolumeBar: View {
    let level: Double
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Glass washes out `Color.primary` in shapes, which makes the level hard to see.
        let color = colorScheme == .dark ? Color.white : Color.black
        GeometryReader { bar in
            Capsule().fill(color.opacity(0.2))
            Capsule().fill(color.opacity(0.95)).frame(width: bar.size.width * level)
        }
    }
}
