import AppKit
import Combine
import MagicPadCore
import SwiftUI

// The window and the full screen draw the same scene at two sizes. To grow from one to the other,
// everything is drawn once at its final size and then only moved, scaled and faded. Laying it out
// again for every size in between would take far longer than a frame.

/// Where everything is in the window, counted from its top left corner.
enum WindowLayout {
    static let window = CGSize(width: 952, height: 634)
    /// The middle of the tabs, which are 30 points high.
    static let tabs = CGPoint(x: 476, y: 26)
    /// The trackpad is as large as fits in here, in the middle.
    static let pad = CGRect(x: 76, y: 226, width: 456, height: 285)
    /// The middle of the text, which is up to 480 points wide and 63 high.
    static let label = CGPoint(x: 304, y: 554)
    /// The middle of the Try and Reset buttons, which are 28 points high.
    static let buttons = CGPoint(x: 304, y: 602)
    static let arsenal = CGRect(x: 608, y: 52, width: 328, height: 566)
}

/// Where everything is on the screen.
@MainActor
struct SceneLayout {
    /// How long to wait for the scene to be back at the size of the window.
    static let shrinkTime = 0.5

    let model: TrackpadModel

    /// The window, in the coordinates of the screen.
    var window: CGRect { CGRect(origin: model.windowOrigin, size: WindowLayout.window) }
    var windowCenter: CGPoint { CGPoint(x: window.midX, y: window.midY) }
    var screen: CGRect { CGRect(origin: .zero, size: model.screenSize) }

    var smallPad: CGSize { model.pictureSize(in: WindowLayout.pad.size) }
    var bigPad: CGSize {
        model.pictureSize(in: CGSize(width: screen.width * 0.74, height: screen.height * 0.62))
    }
    /// How much larger than in the window the trackpad is in full screen.
    var scale: CGFloat { bigPad.width / smallPad.width }

    var smallPadCenter: CGPoint { CGPoint(x: WindowLayout.pad.midX, y: WindowLayout.pad.midY) }
    var arsenalCenter: CGPoint { CGPoint(x: WindowLayout.arsenal.midX, y: WindowLayout.arsenal.midY) }

    var keyboardCenter: CGPoint { CGPoint(x: KeyboardBackdrop.frame.midX, y: KeyboardBackdrop.frame.midY) }

    /// How much larger than in the window the text is in full screen.
    static let labelScale: CGFloat = 1.2

    /// The large trackpad with the label and Esc hint under it is centered as a whole.
    private var bigTop: CGFloat { screen.midY - (bigPad.height + 146) / 2 }
    var bigPadCenter: CGPoint { CGPoint(x: screen.midX, y: bigTop + bigPad.height / 2) }
    var bigLabelCenter: CGPoint { CGPoint(x: screen.midX, y: bigTop + bigPad.height + 66) }

    func inWindow(_ point: CGPoint) -> CGPoint { CGPoint(x: window.minX + point.x, y: window.minY + point.y) }
}

struct WindowView: View {
    private let model: TrackpadModel
    @ObservedObject private var tab: Live<SettingsTab>

    init(model: TrackpadModel) {
        self.model = model
        tab = model.tab
    }

    var body: some View {
        let size = WindowLayout.window
        ZStack(alignment: .topLeading) {
            WindowGlass()
            SettingsTabs(model: model)
                .position(WindowLayout.tabs)
            ZStack(alignment: .topLeading) {
                switch tab.value {
                case .controls: ControlsPage(model: model).transition(.opacity)
                case .general: GeneralPage(model: model).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: tab.value)
        }
        .frame(width: size.width, height: size.height)
        .ignoresSafeArea()
    }
}

/// The trackpad with its controls, and the arsenal.
private struct ControlsPage: View {
    @ObservedObject var model: TrackpadModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let layout = SceneLayout(model: model)
        ZStack(alignment: .topLeading) {
            KeyboardBackdrop(model: model, isInWindow: true)
                .position(x: KeyboardBackdrop.frame.midX, y: KeyboardBackdrop.frame.midY)
            Arsenal(model: model)
                .position(layout.arsenalCenter)
            GuidanceText(model: model)
                .position(WindowLayout.label)
            WindowButtons(model: model)
                .position(WindowLayout.buttons)
                .allowsHitTesting(!model.isPracticing)
            // On top, because controls are dragged from it to the arsenal and back.
            ZStack {
                TrackpadPicture(model: model, isInWindow: true, size: layout.smallPad, scale: 1)
                ForEach(model.items) { item in
                    PlateSymbol(
                        item: item, look: item.look, size: layout.smallPad, scale: 1, isWhite: colorScheme == .dark)
                    Grips(look: item.look, pointed: model.pointed, kind: item.kind, size: layout.smallPad)
                }
                // Above all plates, because they reach over the next one.
                ForEach(model.items) { item in
                    if item.kind.canTurn {
                        TurnButton(look: item.look, pointed: model.pointed, phase: model.turnButton, kind: item.kind, size: layout.smallPad)
                    }
                }
                ForEach(model.items) { item in
                    if item.kind == .apps {
                        PermissionBadge(look: item.look, badge: model.badge, phase: model.badgePhase, size: layout.smallPad)
                    }
                }
                PadCanvas(model: model, size: layout.smallPad)
                    .frame(
                        width: layout.smallPad.width + 2 * PadCanvas.margin,
                        height: layout.smallPad.height + 2 * PadCanvas.margin)
            }
            .position(layout.smallPadCenter)
        }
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
                Placement(layout.inWindow(layout.smallPadCenter), scale: 1 / layout.scale, opacity: smallOpacity),
                Placement(layout.bigPadCenter, opacity: bigOpacity))
        }
        let label = { (smallOpacity: Double) -> Placements in
            let layout = layout()
            return (
                layout.bigLabelCenter,
                Placement(layout.inWindow(WindowLayout.label), scale: 1 / Size.labelScale, opacity: smallOpacity),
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
        add(At(model) { ($0.windowCenter, WindowGlass().frame(width: WindowLayout.window.width, height: WindowLayout.window.height)) }) {
            let layout = layout()
            var big = Placement(CGPoint(x: layout.screen.midX, y: layout.screen.midY), opacity: 0)
            big.scaleX = layout.screen.width / layout.window.width
            big.scaleY = layout.screen.height / layout.window.height
            return (layout.windowCenter, Placement(layout.windowCenter), big)
        }
        add(At(model) { ($0.inWindow($0.keyboardCenter), KeyboardBackdrop(model: model, isInWindow: false)) }, fade: .quick) {
            let layout = layout()
            let center = layout.inWindow(layout.keyboardCenter)
            let end = CGPoint(
                x: layout.bigPadCenter.x + (layout.keyboardCenter.x - layout.smallPadCenter.x) * layout.scale,
                y: layout.bigPadCenter.y + (layout.keyboardCenter.y - layout.smallPadCenter.y) * layout.scale)
            return (center, Placement(center), Placement(end, scale: layout.scale, opacity: 0))
        }
        add(At(model) { ($0.inWindow($0.arsenalCenter), Arsenal(model: model)) }, fade: .quick) {
            let layout = layout()
            let center = layout.inWindow(layout.arsenalCenter)
            let end = CGPoint(
                x: layout.bigPadCenter.x + (layout.arsenalCenter.x - layout.smallPadCenter.x) * layout.scale,
                y: layout.bigPadCenter.y + (layout.arsenalCenter.y - layout.smallPadCenter.y) * layout.scale)
            return (center, Placement(center), Placement(end, scale: layout.scale, opacity: 0))
        }
        add(At(model) { ($0.inWindow(WindowLayout.tabs), SettingsTabs(model: model)) }, fade: .quick) {
            let layout = layout()
            let center = layout.inWindow(WindowLayout.tabs)
            let end = CGPoint(
                x: layout.bigPadCenter.x + (WindowLayout.tabs.x - layout.smallPadCenter.x) * layout.scale,
                y: layout.bigPadCenter.y + (WindowLayout.tabs.y - layout.smallPadCenter.y) * layout.scale)
            return (center, Placement(center), Placement(end, scale: layout.scale, opacity: 0))
        }
        // In the window, what is behind the trackpad is blurred already.
        add(At(model) { ($0.bigPadCenter, LiveBlur(radius: 6)
            .clipShape(TrackpadPicture.shape(scale: $0.scale))
            .frame(width: $0.bigPad.width, height: $0.bigPad.height)) }) { pad(0, 1) }
        add(At(model) { ($0.bigPadCenter, TrackpadPicture(
            model: model, isInWindow: false, size: $0.bigPad, scale: $0.scale)) }) { pad(1, 1) }
        for isWhite in [false, true] {
            add(At(model) { layout in (layout.bigPadCenter, ZStack {
                ForEach(model.items) { item in
                    PlateSymbol(
                        item: item, look: item.resting, size: layout.bigPad, scale: layout.scale,
                        isWhite: isWhite)
                }
            }) }) {
                pad(isWhite == PlateSymbol.isWhiteInWindow ? 1 : 0, isWhite ? 1 : 0)
            }
        }
        add(At(model) { layout in (layout.inWindow(layout.smallPadCenter), ZStack {
            ForEach(model.items) { Grips(look: $0.resting, pointed: model.pointed, kind: $0.kind, size: layout.smallPad) }
            ForEach(model.items) { item in
                if item.kind == .apps {
                    PermissionBadge(look: item.resting, badge: model.badge, phase: model.badgePhase, size: layout.smallPad)
                }
            }
        }) }, fade: .quick) {
            let layout = layout()
            let center = layout.inWindow(layout.smallPadCenter)
            return (center, Placement(center), Placement(layout.bigPadCenter, scale: layout.scale, opacity: 0))
        }
        add(At(model) { ($0.bigLabelCenter, GuidanceText(model: model).hidden()
            .background { Color.clear.panelGlass(in: Capsule()).overlay(GlassRim(shape: Capsule())) }
            .scaleEffect(Size.labelScale)) }, fade: .quick) { label(0) }
        add(At(model) { ($0.bigLabelCenter, GuidanceText(model: model).scaleEffect(Size.labelScale)) }) { label(1) }
        add(At(model) { ($0.inWindow(WindowLayout.buttons), WindowButtons(model: model)) }, fade: .quick) {
            let layout = layout()
            let center = layout.inWindow(WindowLayout.buttons)
            let end = CGPoint(
                x: layout.bigLabelCenter.x + WindowLayout.buttons.x - WindowLayout.label.x,
                y: layout.bigLabelCenter.y + WindowLayout.buttons.y - WindowLayout.label.y)
            return (center, Placement(center), Placement(end, opacity: 0))
        }
        add(At(model) { (CGPoint(x: $0.bigLabelCenter.x, y: $0.bigLabelCenter.y + 74), EscHint()) }, fade: .quick) { still(0) }
    }

    func addFingers(_ model: TrackpadModel) {
        add(At(model) { ($0.bigPadCenter, Fingers(model: model, size: $0.bigPad, scale: $0.scale)) }) {
            let layout = SceneLayout(model: model)
            return (
                layout.bigPadCenter, Placement(layout.inWindow(layout.smallPadCenter), scale: 1 / layout.scale),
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
    /// As macOS cuts off the corners of a window with a toolbar.
    private static var radius: CGFloat {
        if #available(macOS 26.0, *) { return 26 }
        return 16
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        LiveBlur(radius: 11)
            .overlay(colorScheme == .dark ? Color.black.opacity(0.36) : Color.white.opacity(0.55))
            .clipShape(shape)
            .overlay(GlassRim(shape: shape))
    }
}

private struct GuidanceText: View {
    @ObservedObject private var model: TrackpadModel
    @ObservedObject private var activity: Live<TrackpadModel.Activity>
    @ObservedObject private var pointed: Live<ControlKind?>
    @ObservedObject private var turnButton: Live<TurnButton.Phase>
    @ObservedObject private var badgePhase: Live<TurnButton.Phase>
    @ObservedObject private var drag: Live<ControlMover.Drag?>
    @ObservedObject private var pointedKey: Live<TriggerKey?>
    @ObservedObject private var triggerKeys: Live<Set<TriggerKey>>

    init(model: TrackpadModel) {
        self.model = model
        activity = model.activity
        pointed = model.pointed
        turnButton = model.turnButton
        badgePhase = model.badgePhase
        drag = model.mover.drag
        pointedKey = model.pointedKey
        triggerKeys = model.triggerKeys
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

private struct WindowButtons: View {
    @ObservedObject private var model: TrackpadModel
    @ObservedObject private var isCustom: Live<Bool>

    init(model: TrackpadModel) {
        self.model = model
        isCustom = model.isCustom
    }

    var body: some View {
        HStack(spacing: 10) {
            Button("Try") { model.onPractice?() }
                .glassButton(isProminent: true)
                .disabled(!model.hasTrackpad)
            if isCustom.value {
                Button("Reset Controls") { model.mover.reset() }
                    .glassButton()
                    // Once Try has made room for it.
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.15)),
                        removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
        }
        .fixedSize()
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: isCustom.value)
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

struct TrackpadPicture: View {
    @ObservedObject var model: TrackpadModel
    /// Otherwise it is in full screen, where controls only move once they are put down.
    let isInWindow: Bool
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
            .overlay {
                ZStack {
                    ForEach(model.items) { item in
                        ControlRegion(
                            model: model, item: item, look: isInWindow ? item.look : item.resting, size: size, scale: scale)
                    }
                }
            }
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
struct Fingers: NSViewRepresentable {
    let model: TrackpadModel
    let size: CGSize
    let scale: CGFloat

    func makeNSView(context: Context) -> FingersView { FingersView(model) }
    func updateNSView(_ view: FingersView, context: Context) { view.set(size, scale) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FingersView, context: Context) -> CGSize? { size }
}

/// Gives each finger a small view of its own, and only moves that. If they were a part of the window's view, SwiftUI would go
/// over all of it for every movement, and Core Animation would draw the whole window again whenever one comes or goes.
final class FingersView: NSView {
    fileprivate struct Look: Equatable {
        var isShown = false, isSliding = false
        /// Whether it is on a control.
        var isInside = false
        /// Where it comes from and goes to, toward the middle of the trackpad. Only kept up to date for that.
        var away = CGSize.zero
    }
    private final class Finger {
        let look: Live<Look>, holder = NSView()
        var away = CGSize.zero
        init(_ look: Live<Look>) { self.look = look }
    }

    private let model: TrackpadModel
    private var fingers: [Int32: Finger] = [:]
    private var size = CGSize.zero, scale: CGFloat = 1
    private var changes: [AnyCancellable] = []
    /// Until one has faded in or out, in seconds.
    private static let fade = 0.6

    init(_ model: TrackpadModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        // Both often change one after the other. Before the next picture, `layout` shows what has come of it.
        changes = [model.touches.objectWillChange, model.slidingFinger.objectWillChange].map { $0.sink { [weak self] in self?.needsLayout = true } }
    }

    required init?(coder: NSCoder) { nil }

    func set(_ size: CGSize, _ scale: CGFloat) {
        guard size != self.size || scale != self.scale else { return }
        fingers.values.forEach { $0.holder.removeFromSuperview() }
        fingers = [:]
        (self.size, self.scale) = (size, scale)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard size != .zero else { return }
        let touches = model.touches.value, sliding = model.slidingFinger.value
        for (id, finger) in fingers where !touches.contains(where: { $0.id == id }) {
            fingers[id] = nil
            finger.holder.clipsToBounds = false
            var look = finger.look.value
            (look.isShown, look.away) = (false, finger.away)
            finger.look.set(look)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.fade) { finger.holder.removeFromSuperview() }
        }
        for touch in touches {
            let isSliding = touch.id == sliding, middle = CGPoint(x: size.width * touch.x, y: size.height * touch.y)
            let away = CGSize(width: (size.width / 2 - middle.x) * 0.6, height: (middle.y - size.height / 2) * 0.6)
            var look = Look(isSliding: isSliding, isInside: isSliding || model.items.contains { $0.isPlaced && $0.area.contains(touch) }, away: away)
            let finger = fingers[touch.id] ?? add(touch.id, look)
            finger.away = away
            (look.isShown, look.away) = (true, finger.look.value.away)
            finger.look.set(look)
            // On whole pixels, like everything that SwiftUI draws.
            let pixels = window?.backingScaleFactor ?? 2, side = finger.holder.frame.width
            finger.holder.setFrameOrigin(CGPoint(
                x: (middle.x * pixels).rounded() / pixels - side / 2, y: (middle.y * pixels).rounded() / pixels - side / 2))
        }
    }

    private func add(_ id: Int32, _ look: Look) -> Finger {
        let finger = Finger(Live(look)), holder = finger.holder
        // With room for its springs.
        let side = 70 * scale
        holder.wantsLayer = true
        holder.frame.size = CGSize(width: side, height: side)
        let host = DemoBeat.View(rootView: FingerDrop(look: finger.look, scale: scale))
        host.beat = model.beat
        host.sizingOptions = []
        host.frame = holder.bounds
        holder.addSubview(host)
        addSubview(holder)
        fingers[id] = finger
        // It has to be there before it fades in.
        holder.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fade) { [weak self] in
            // When glass moves, everything is drawn again up to the next view that cuts it off.
            if self?.fingers[id] === finger { holder.clipsToBounds = true }
        }
        return finger
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One of them, in the middle of its view.
private struct FingerDrop: View {
    @ObservedObject var look: Live<FingersView.Look>
    let scale: CGFloat

    var body: some View {
        let isShown = look.value.isShown
        drop
            .scaleEffect(isShown ? 1 : 0.4)
            .offset(isShown ? .zero : look.value.away)
            .opacity(isShown ? 1 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isShown)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
    }

    private var drop: some View {
        let isSliding = look.value.isSliding, isInside = look.value.isInside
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
                .drawnOnce(edge: 9 * scale)
            GlassRim(shape: Circle(), strength: 1.5)
            // MagicPad goes by the exact center of the finger, so mark it.
            Circle().fill(Color.white).frame(width: 5 * scale, height: 5 * scale)
        }
        .frame(width: diameter, height: diameter)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isSliding)
    }
}
