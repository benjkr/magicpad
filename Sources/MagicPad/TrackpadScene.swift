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

    var body: some View {
        let layout = SceneLayout(model: model)
        let size = SceneLayout.windowSize
        ZStack(alignment: .topLeading) {
            WindowGlass()
            ZStack {
                TrackpadPicture(model: model, size: layout.smallPad, scale: 1)
                Handles(model: model, size: layout.smallPad)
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
        add(At(model) { ($0.bigPadCenter, TrackpadPicture(model: model, size: $0.bigPad, scale: $0.scale)) }) { pad(1, 1) }
        add(At(model) { ($0.inWindow(y: Size.smallPadY), Handles(model: model, size: $0.smallPad)) }, fade: .quick) {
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
    @ObservedObject var model: TrackpadModel

    var body: some View {
        HStack(spacing: 10) {
            Button("Practice") { model.onPractice?() }
                .glassButton(isProminent: true)
                .disabled(!model.hasTrackpad)
            if model.area != .standard {
                Button("Reset Area") { model.area = .standard }
                    .glassButton()
            }
        }
        .fixedSize()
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
    @ObservedObject var model: TrackpadModel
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
            .overlay(volumeArea.clipShape(shape))
            .frame(width: size.width, height: size.height)
    }

    private var volumeArea: some View {
        let area = model.area.rect(in: size)
        return ZStack(alignment: .leading) {
            Rectangle().fill(Color.accentColor.opacity(0.28))
            LevelFill(level: model.level, width: area.width)
            HStack {
                Image(systemName: "speaker.fill")
                Spacer()
                Image(systemName: "speaker.wave.3.fill")
            }
            .font(.system(size: 15 * scale))
            // Clear glass can have anything behind it.
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 2)
            .padding(.horizontal, 20 * scale)
        }
        .frame(width: area.width, height: area.height)
        .overlay(Rectangle().strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1))
        .offset(x: area.minX)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

/// How much of the volume area is filled during a slide.
private struct LevelFill: View {
    @ObservedObject var level: Live<Double?>
    let width: CGFloat

    var body: some View {
        if let level = level.value {
            Rectangle()
                .fill(LinearGradient(
                    colors: [Color.accentColor.opacity(0.65), Color.accentColor],
                    startPoint: .leading, endPoint: .trailing))
                .frame(width: width * level)
        }
    }
}

/// The edges of the volume area, to drag them.
private struct Handles: View {
    @ObservedObject var model: TrackpadModel
    let size: CGSize

    private static let space = "trackpad"

    var body: some View {
        let area = model.area.rect(in: size)
        ZStack(alignment: .topLeading) {
            handle(.left, at: CGPoint(x: area.minX, y: area.midY))
            handle(.right, at: CGPoint(x: area.maxX, y: area.midY))
            handle(.bottom, at: CGPoint(x: area.midX, y: area.maxY))
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: Self.space)
    }

    private func handle(_ edge: VolumeArea.Edge, at point: CGPoint) -> some View {
        let isBottom = edge == .bottom
        return Capsule()
            .fill(Color.accentColor)
            .frame(width: isBottom ? 44 : 10, height: isBottom ? 10 : 30)
            .overlay(GlassRim(shape: Capsule()))
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            // Larger than it looks, so it is easy to grab.
            .frame(width: isBottom ? 80 : 24, height: isBottom ? 24 : 44)
            .contentShape(Rectangle())
            .onHover { isInside in
                let resize: NSCursor = isBottom ? .resizeUpDown : .resizeLeftRight
                (isInside ? resize : NSCursor.arrow).set()
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { drag in
                        let position = isBottom
                            ? 1 - drag.location.y / size.height : drag.location.x / size.width
                        model.area.move(edge, to: Double(position))
                    }
            )
            .position(point)
    }
}

private extension VolumeArea {
    /// The area in a picture of the trackpad, where y runs down from the top.
    func rect(in size: CGSize) -> CGRect {
        CGRect(
            x: size.width * left, y: 0,
            width: size.width * (right - left), height: size.height * (1 - bottom))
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
        let isInside = isSliding || model.area.contains(touch)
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
