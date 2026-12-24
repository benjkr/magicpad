import AppKit
import MagicPadCore
import SwiftUI

/// The small glass popup in the top-right corner of the screen. macOS only shows its own for
/// the volume keys.
@MainActor
final class Overlay: NSObject {
    enum Content {
        case volume(Double)
        case noVolumeControl
        case playPause
        case skip(Skip)
    }

    private let panel: NSPanel
    private let model = OverlayModel()
    /// Moved directly, because having SwiftUI go over the whole popup for every movement of the finger
    /// takes much longer.
    private let bar = VolumeBar()

    override init() {
        let content = NSHostingView(rootView: OverlayView(model: model, bar: bar))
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

    /// Draws the popup once without showing it, because the first time takes longest.
    func warmUp() {
        prepare()
        perform(#selector(close), with: nil, afterDelay: 0.5)
    }

    /// Gets the popup ready, still invisible, so that it can appear at once. `hide()` puts it away again.
    func prepare() {
        guard !panel.isVisible else { return }
        moveToCorner()
        panel.orderFrontRegardless()
    }

    func show(_ content: Content) {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        let kind: OverlayModel.Content
        switch content {
        case .volume(let level):
            bar.level = level
            kind = .volume(waves: Int((level * 3).rounded(.up)))
        case .noVolumeControl: kind = .noVolumeControl
        case .playPause: kind = .playPause
        case .skip(let skip):
            kind = .skip(skip)
            model.skips += 1
        }
        if model.content != kind { model.content = kind }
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
    enum Content: Equatable {
        /// How many of the speaker's three waves are lit.
        case volume(waves: Int)
        case noVolumeControl
        case playPause
        case skip(Skip)
    }

    @Published var content = Content.volume(waves: 0)
    /// Counts the skipped songs, so that every one of them shows when the popup is still there.
    @Published var skips = 0
    @Published var isShown = false
}

private struct OverlayView: View {
    /// Room around the glass for its shadow.
    static let margin: CGFloat = 28
    private static let barWidth: CGFloat = 208

    @ObservedObject var model: OverlayModel
    let bar: VolumeBar

    var body: some View {
        content
            .frame(height: 48)
            .panelGlass(in: Capsule())
            .overlay(GlassRim(shape: Capsule()))
            .opacity(model.isShown ? 1 : 0)
            .scaleEffect(model.isShown ? 1 : 0.94, anchor: .topTrailing)
            // Quick to appear, so that it feels connected to the finger.
            .animation(.easeOut(duration: model.isShown ? 0.1 : 0.25), value: model.isShown)
            // A fixed size, so the panel never has to resize.
            .frame(width: 280, height: 48, alignment: .trailing)
            .padding(Self.margin)
    }

    @ViewBuilder
    private var content: some View {
        switch model.content {
        case .volume(let waves):
            HStack(spacing: 12) {
                Image(
                    systemName: waves == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
                    variableValue: Double(waves) / 3)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 26)
                VolumeBarView(bar: bar)
                    .frame(width: Self.barWidth, height: 6)
            }
            .frame(width: 280)
        case .noVolumeControl:
            Label("No Volume Control", systemImage: "speaker.slash.fill")
                .padding(.horizontal, 20)
        case .playPause:
            symbol("playpause.fill")
        case .skip(let skip):
            symbol(skip == .next ? "forward.fill" : "backward.fill")
                .bounce(model.skips)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 76)
    }
}

private extension View {
    @ViewBuilder
    func bounce(_ count: Int) -> some View {
        if #available(macOS 14.0, *) {
            symbolEffect(.bounce, value: count)
        } else {
            self
        }
    }
}

private struct VolumeBarView: NSViewRepresentable {
    let bar: VolumeBar

    func makeNSView(context: Context) -> VolumeBar { bar }
    func updateNSView(_ view: VolumeBar, context: Context) {}
}

/// Shows the level by only changing the width of a layer.
private final class VolumeBar: NSView {
    var level = 0.0 {
        didSet { if level != oldValue { moveFill() } }
    }

    private let track = CALayer()
    private let fill = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for part in [track, fill] {
            part.anchorPoint = .zero
            part.position = .zero
            layer?.addSublayer(part)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        moveFill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateColors()
    }

    private func updateColors() {
        // Glass washes out the standard label color, which makes the level hard to see.
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = isDark ? NSColor.white : .black
        withoutAnimation {
            track.backgroundColor = color.withAlphaComponent(0.2).cgColor
            fill.backgroundColor = color.withAlphaComponent(0.95).cgColor
        }
    }

    private func moveFill() {
        withoutAnimation {
            track.bounds.size = bounds.size
            fill.bounds.size = CGSize(width: bounds.width * level, height: bounds.height)
            for part in [track, fill] {
                part.cornerRadius = min(part.bounds.width, part.bounds.height) / 2
            }
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
