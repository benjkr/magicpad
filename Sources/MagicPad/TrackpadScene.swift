import MagicPadCore
import SwiftUI

// The window and the full screen draw the same scene at two sizes. To grow from one to the other,
// everything is drawn once at its final size and then only moved, scaled and faded. Laying it out
// again for every size in between would take far longer than a frame.

/// Where everything is.
@MainActor
struct SceneLayout {
    static let windowSize = CGSize(width: 520, height: 476)
    /// How long to wait for the scene to be back at the size of the window.
    static let shrinkTime = 0.5

    let model: TrackpadModel

    /// The window, in the coordinates of the screen.
    var window: CGRect { CGRect(origin: model.windowOrigin, size: Self.windowSize) }
    var windowCenter: CGPoint { CGPoint(x: window.midX, y: window.midY) }
    var screen: CGRect { CGRect(origin: .zero, size: model.screenSize) }

    var smallPad: CGSize { model.pictureSize(in: CGSize(width: 440, height: 290)) }
    var bigPad: CGSize {
        model.pictureSize(in: CGSize(width: screen.width * 0.74, height: screen.height * 0.62))
    }
    /// How much larger than in the window the trackpad is in full screen.
    var scale: CGFloat { bigPad.width / smallPad.width }

    /// Centers of the parts in the window.
    static let smallPadY: CGFloat = 193
    static let smallLabelY: CGFloat = 385
    static let controlsY: CGFloat = 437

    /// How much larger than in the window the text is in full screen.
    static let labelScale: CGFloat = 1.2

    /// The large trackpad with the label and Esc hint under it is centered as a whole.
    private var bigTop: CGFloat { screen.midY - (bigPad.height + 146) / 2 }
    var bigPadCenter: CGPoint { CGPoint(x: screen.midX, y: bigTop + bigPad.height / 2) }
    var bigLabelCenter: CGPoint { CGPoint(x: screen.midX, y: bigTop + bigPad.height + 66) }

    func inWindow(y: CGFloat) -> CGPoint { CGPoint(x: window.midX, y: window.minY + y) }
}

struct WindowView: View {
    @ObservedObject var model: TrackpadModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let layout = SceneLayout(model: model)
        let size = SceneLayout.windowSize
        ZStack(alignment: .topLeading) {
            WindowGlass()
            ZStack {
                TrackpadPicture(
                    model: model, volume: model.volume.look, songs: model.songs.look, size: layout.smallPad, scale: 1)
                ForEach(model.items) { item in
                    PlateSymbols(
                        item: item, look: item.look, size: layout.smallPad, scale: 1, isWhite: colorScheme == .dark)
                    Grips(look: item.look, size: layout.smallPad)
                }
                PadCanvas(items: model.items, size: layout.smallPad)
                    .frame(
                        width: layout.smallPad.width + 2 * PadCanvas.margin,
                        height: layout.smallPad.height + 2 * PadCanvas.margin)
            }
            .position(x: size.width / 2, y: SceneLayout.smallPadY)
            GuidanceText(model: model)
                .position(x: size.width / 2, y: SceneLayout.smallLabelY)
            Controls(model: model)
                .position(x: size.width / 2, y: SceneLayout.controlsY)
                .allowsHitTesting(!model.isPracticing)
        }
        .frame(width: size.width, height: size.height)
        .ignoresSafeArea()
    }
}

// MARK: Full screen

extension Stage {
    /// The whole scene, except for the fingers.
    func addScene(_ model: TrackpadModel) {
        typealias Size = SceneLayout
        let layout = { SceneLayout(model: model) }
        let pad = { (smallOpacity: Double, bigOpacity: Double) -> Placements in
            let layout = layout()
            return (
                layout.bigPadCenter,
                Placement(layout.inWindow(y: Size.smallPadY), scale: 1 / layout.scale, opacity: smallOpacity),
                Placement(layout.bigPadCenter, opacity: bigOpacity))
        }
        let label = { (smallOpacity: Double) -> Placements in
            let layout = layout()
            return (
                layout.bigLabelCenter,
                Placement(layout.inWindow(y: Size.smallLabelY), scale: 1 / Size.labelScale, opacity: smallOpacity),
                Placement(layout.bigLabelCenter))
        }
        let still = { (smallOpacity: Double) -> Placements in
            let center = layout().bigPadCenter
            return (center, Placement(center, opacity: smallOpacity), Placement(center))
        }

        // Everything else on the screen steps back, but stays visible.
        add(BackgroundBlur(model: model)) { still(1) }
        add(Color.black.opacity(0.35)) { still(0) }
        // The window clears up as it grows.
        add(At(model) { ($0.windowCenter, WindowGlass().frame(width: Size.windowSize.width, height: Size.windowSize.height)) }) {
            let layout = layout()
            var big = Placement(CGPoint(x: layout.screen.midX, y: layout.screen.midY), opacity: 0)
            big.scaleX = layout.screen.width / layout.window.width
            big.scaleY = layout.screen.height / layout.window.height
            return (layout.windowCenter, Placement(layout.windowCenter), big)
        }
        // In the window, what is behind the trackpad is blurred already.
        add(At(model) { ($0.bigPadCenter, LiveBlur(radius: 6)
            .clipShape(TrackpadPicture.shape(scale: $0.scale))
            .frame(width: $0.bigPad.width, height: $0.bigPad.height)) }) { pad(0, 1) }
        add(At(model) { ($0.bigPadCenter, TrackpadPicture(
            model: model, volume: model.volume.resting, songs: model.songs.resting, size: $0.bigPad, scale: $0.scale)) }) { pad(1, 1) }
        for isWhite in [false, true] {
            add(At(model) { layout in (layout.bigPadCenter, ZStack {
                ForEach(model.items) { item in
                    PlateSymbols(item: item, look: item.resting, size: layout.bigPad, scale: layout.scale, isWhite: isWhite)
                }
            }) }) {
                pad(isWhite == PlateSymbols.isWhiteInWindow ? 1 : 0, isWhite ? 1 : 0)
            }
        }
        add(At(model) { layout in (layout.inWindow(y: Size.smallPadY), ZStack {
            ForEach(model.items) { Grips(look: $0.resting, size: layout.smallPad) }
        }) }, fade: .quick) {
            let layout = layout()
            let center = layout.inWindow(y: Size.smallPadY)
            return (center, Placement(center), Placement(layout.bigPadCenter, scale: layout.scale, opacity: 0))
        }
        add(At(model) { ($0.bigLabelCenter, GuidanceText(model: model).hidden()
            .background { Color.clear.panelGlass(in: Capsule()).overlay(GlassRim(shape: Capsule())) }
            .scaleEffect(Size.labelScale)) }, fade: .quick) { label(0) }
        add(At(model) { ($0.bigLabelCenter, GuidanceText(model: model).scaleEffect(Size.labelScale)) }) { label(1) }
        add(At(model) { ($0.inWindow(y: Size.controlsY), Controls(model: model)) }, fade: .quick) {
            let layout = layout()
            let center = layout.inWindow(y: Size.controlsY)
            let end = CGPoint(x: layout.bigLabelCenter.x, y: layout.bigLabelCenter.y + Size.controlsY - Size.smallLabelY)
            return (center, Placement(center), Placement(end, opacity: 0))
        }
        add(At(model) { (CGPoint(x: $0.bigLabelCenter.x, y: $0.bigLabelCenter.y + 74), EscHint()) }, fade: .quick) { still(0) }
    }

    func addFingers(_ model: TrackpadModel) {
        add(At(model) { ($0.bigPadCenter, Fingers(model: model, size: $0.bigPad, scale: $0.scale)) }) {
            let layout = SceneLayout(model: model)
            return (
                layout.bigPadCenter, Placement(layout.inWindow(y: SceneLayout.smallPadY), scale: 1 / layout.scale),
                Placement(layout.bigPadCenter))
        }
    }
}

/// Puts a view somewhere on the screen, depending on the layout.
private struct At<Content: View>: View {
    @ObservedObject private var model: TrackpadModel
    private let content: @MainActor (SceneLayout) -> (CGPoint, Content)

    init(_ model: TrackpadModel, content: @escaping @MainActor (SceneLayout) -> (CGPoint, Content)) {
        self.model = model
        self.content = content
    }

    var body: some View {
        let (center, view) = content(SceneLayout(model: model))
        view.position(center)
    }
}

private struct BackgroundBlur: View {
    @ObservedObject var model: TrackpadModel

    var body: some View { LiveBlur(radius: model.isExpanded ? 5 : 0) }
}

// MARK: Parts

/// The window: a soft, darkened view of what is behind it.
private struct WindowGlass: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        LiveBlur(radius: 11)
            .overlay(colorScheme == .dark ? Color.black.opacity(0.36) : Color.white.opacity(0.55))
            .clipShape(shape)
            .overlay(GlassRim(shape: shape))
    }
}

private struct GuidanceText: View {
    @ObservedObject private var model: TrackpadModel
    @ObservedObject private var activity: Live<TrackpadModel.Activity>

    init(model: TrackpadModel) {
        self.model = model
        activity = model.activity
    }

    var body: some View {
        VStack(spacing: 5) {
            Text(model.guidance.title)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            Text(model.guidance.detail)
                .foregroundStyle(.secondary)
        }
        .fixedSize()
        .padding(.horizontal, 28)
        .padding(.vertical, 13)
    }
}

private struct Controls: View {
    @ObservedObject private var model: TrackpadModel
    @ObservedObject private var volume: Live<PadItem.Look>
    @ObservedObject private var songs: Live<PadItem.Look>

    init(model: TrackpadModel) {
        self.model = model
        volume = model.volume.resting
        songs = model.songs.resting
    }

    var body: some View {
        let isMoved = model.items.contains(where: \.isMoved)
        HStack(spacing: 10) {
            Button("Try") { model.onPractice?() }
                .glassButton(isProminent: true)
                .disabled(!model.hasTrackpad)
            if isMoved {
                Button("Reset Areas") { for item in model.items { item.putDown(at: item.standard) } }
                    .glassButton()
            }
        }
        .fixedSize()
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: isMoved)
        // Both windows are on screen for a moment, and only one of them is the active one.
        .environment(\.controlActiveState, .key)
    }
}

private struct EscHint: View {
    var body: some View {
        HStack(spacing: 7) {
            Text("esc")
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.35)))
            Text("to stop")
        }
        .fixedSize()
        .padding(.leading, 9)
        .padding(.trailing, 14)
        .padding(.vertical, 6)
        .panelGlass(in: Capsule())
        .overlay(GlassRim(shape: Capsule()))
    }
}

private struct TrackpadPicture: View {
    let model: TrackpadModel
    let volume: Live<PadItem.Look>
    let songs: Live<PadItem.Look>
    let size: CGSize
    /// How much larger than in the window everything is.
    let scale: CGFloat

    static func shape(scale: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: 24 * scale, style: .continuous)
    }

    var body: some View {
        let shape = Self.shape(scale: scale)
        Color.clear
            .glass(in: shape)
            .overlay(DotGrid(scale: scale).clipShape(shape))
            .overlay(GlassRim(shape: shape))
            .overlay(SongRegion(model: model, look: songs, size: size, scale: scale))
            .overlay(VolumeRegion(model: model, look: volume, size: size, scale: scale))
            .frame(width: size.width, height: size.height)
    }
}

/// Fine dots on the trackpad, which the fingers bend.
private struct DotGrid: View {
    let scale: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { canvas, size in
            let step = 14 * scale
            let radius = 0.9 * scale
            var dots = Path()
            for x in stride(from: step, to: size.width - step / 2, by: step) {
                for y in stride(from: step, to: size.height - step / 2, by: step) {
                    dots.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                }
            }
            canvas.fill(dots, with: .color(colorScheme == .dark ? .white.opacity(0.35) : .black.opacity(0.3)))
        }
        .allowsHitTesting(false)
    }
}

/// The fingers as drops of glass, which bend the trackpad under them.
private struct Fingers: View {
    @ObservedObject private var model: TrackpadModel
    @ObservedObject private var touches: Live<[Touch]>
    @ObservedObject private var slidingFinger: Live<Int32?>
    private let size: CGSize
    private let scale: CGFloat

    init(model: TrackpadModel, size: CGSize, scale: CGFloat) {
        self.model = model
        touches = model.touches
        slidingFinger = model.slidingFinger
        self.size = size
        self.scale = scale
    }

    var body: some View {
        ZStack {
            ForEach(touches.value, id: \.id) { touch in
                finger(touch)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                    .position(x: size.width * touch.x, y: size.height * (1 - touch.y))
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: touches.value.map(\.id))
    }

    private func finger(_ touch: Touch) -> some View {
        let isSliding = touch.id == slidingFinger.value
        let isInside = isSliding || model.items.contains { $0.area.contains(touch) }
        let diameter = 46 * scale * (isSliding ? 1.18 : 1)
        return ZStack {
            Color.clear.glass(in: Circle(), tint: isInside ? .accentColor.opacity(0.35) : nil)
            // Light gathers along the inside of the edge.
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.75), .white.opacity(0.1), .white.opacity(0.5)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 5 * scale)
                .blur(radius: 3 * scale)
                .clipShape(Circle())
            GlassRim(shape: Circle(), strength: 1.5)
            // MagicPad goes by the exact center of the finger, so mark it.
            Circle().fill(Color.white).frame(width: 5 * scale, height: 5 * scale)
        }
        .frame(width: diameter, height: diameter)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isSliding)
    }
}
