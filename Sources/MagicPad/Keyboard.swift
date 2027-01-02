import MagicPadCore
import SwiftUI

/// The faded keyboard above the trackpad in the window. It shows where the trackpad is, and which keys to hold: those that
/// are lit. A click turns one on or off. All other keys are blank.
struct KeyboardBackdrop: View {
    @ObservedObject private var model: TrackpadModel
    @ObservedObject private var chosen: Live<Set<TriggerKey>>
    @ObservedObject private var held: Live<Set<TriggerKey>>
    /// Otherwise it is in full screen, where it only fades out.
    private let isInWindow: Bool

    init(model: TrackpadModel, isInWindow: Bool) {
        self.model = model
        self.isInWindow = isInWindow
        chosen = model.triggerKeys
        held = model.heldKeys
    }

    /// What it may cover, in the window: the column of the trackpad, below the tabs.
    static let frame = CGRect(x: 0, y: 44, width: 608, height: 182)
    /// How many keys are as wide as the trackpad. On a MacBook, they are 6.84. This is smaller, so that fn is in the window too.
    private static let keysPerPad: CGFloat = 9.9
    /// How far the lowest row is from the trackpad.
    private static let gap: CGFloat = 13

    var body: some View {
        let layout = SceneLayout(model: model)
        // Not with the height of the trackpad, because all keys have to fit.
        let unit = WindowLayout.pad.width / Self.keysPerPad
        let size = CGSize(width: Keys.columns * unit, height: Keys.rows * unit)
        let bottom = layout.smallPadCenter.y - layout.smallPad.height / 2 - Self.gap - Self.frame.minY
        let place = CGPoint(x: layout.smallPadCenter.x + size.width / 2 - Keys.middle * unit, y: bottom - size.height / 2)
        let isLit = !chosen.value.isDisjoint(with: held.value), goesOut = isLit ? nil : Animation.linear(duration: 0.3)
        ZStack {
            // Without light, they always look the same. Then a picture of them is there instead, because all these masks would be drawn
            // again whenever something moves near them.
            faded(BlankKeys(unit: unit), unit, size, at: place)
                .drawnOnce()
                .modifier(Swap(share: isLit ? 1 : 0, isForLight: false))
                .animation(goesOut, value: isLit)
            faded(ZStack {
                // Shines through between the keys.
                ForEach(TriggerKey.allCases, id: \.self) { key in
                    KeyLight(unit: unit, key: Keys.place(of: key), isOn: chosen.value.contains(key) && held.value.contains(key))
                }
                BlankKeys(unit: unit)
            }, unit, size, at: place)
            .modifier(Swap(share: isLit ? 1 : 0, isForLight: true))
            .animation(goesOut, value: isLit)
            // They are where nothing fades.
            ZStack {
                ForEach(TriggerKey.allCases, id: \.self) { key in
                    let place = Keys.frame(Keys.place(of: key), unit: unit), isOn = chosen.value.contains(key)
                    Button { model.turn(key) } label: {
                        KeyCap(key: key, unit: unit, isOn: isOn, isHeld: isOn && held.value.contains(key), isPointed: model.pointedKey.isOn(key))
                            .frame(width: place.width, height: place.height)
                    }
                    .buttonStyle(KeyPress())
                    .modifier(Refusal(model: model, key: key))
                    .onHover { isOver in
                        if isOver { model.pointedKey.set(key) } else if model.pointedKey.value == key { model.pointedKey.set(nil) }
                    }
                    .accessibilityLabel(key.title)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .position(x: place.midX, y: place.midY)
                }
            }
            .frame(width: size.width, height: size.height)
            .position(place)
        }
        .frame(width: Self.frame.width, height: Self.frame.height)
        .allowsHitTesting(isInWindow && !model.isPracticing)
    }

    /// Fades with the distance from the trackpad, and toward the tabs and the arsenal.
    private func faded(_ keys: some View, _ unit: CGFloat, _ size: CGSize, at place: CGPoint) -> some View {
        keys
            .mask(alignment: .bottom) {
                RadialGradient(
                    stops: [
                        .init(color: .white.opacity(0.85), location: 0), .init(color: .white.opacity(0.7), location: 0.45),
                        .init(color: .white.opacity(0.2), location: 0.8), .init(color: .clear, location: 1),
                    ],
                    center: .bottom, startRadius: 0, endRadius: unit * 7.4)
                    .frame(height: unit * 8)
                    .scaleEffect(x: 1, y: 0.48, anchor: .bottom)
                    // The light goes on a little below the keys.
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.white.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                            .mask(LinearGradient(colors: [.clear, .white, .white, .clear], startPoint: .leading, endPoint: .trailing))
                            .frame(height: Self.gap - 2).offset(y: Self.gap - 2)
                    }
            }
            .accessibilityHidden(true)
            .frame(width: size.width, height: size.height)
            .position(place)
            .frame(width: Self.frame.width, height: Self.frame.height)
            .mask {
                // Stays clear of the tabs,
                LinearGradient(
                    stops: [.init(color: .clear, location: 0.03), .init(color: .white, location: 0.35)], startPoint: .top, endPoint: .bottom)
            }
            .mask {
                // and of the arsenal.
                LinearGradient(
                    stops: [.init(color: .white, location: 0.94), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            }
    }
}

/// Shows either the keys with light or the picture of them, and goes from one to the other from one frame to the next.
private struct Swap: ViewModifier, Animatable {
    /// 0 once all light is gone.
    var share: Double
    let isForLight: Bool

    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    func body(content: Content) -> some View { content.opacity((share > 0.01) == isForLight ? 1 : 0) }
}

/// The lowest rows of a MacBook's keyboard, counted in keys from the upper left corner. Only the space bar is one key shorter,
/// so that the others can be larger.
private enum Keys {
    static let columns: CGFloat = 13.5
    static let rows: CGFloat = 3
    /// Of the space bar, which is above the middle of the trackpad.
    static let middle: CGFloat = 6.25

    static func place(of key: TriggerKey) -> CGRect {
        switch key {
        case .function: return CGRect(x: 0, y: 2, width: 1, height: 1)
        case .control: return CGRect(x: 1, y: 2, width: 1, height: 1)
        case .leftOption: return CGRect(x: 2, y: 2, width: 1, height: 1)
        case .leftCommand: return CGRect(x: 3, y: 2, width: 1.25, height: 1)
        case .rightCommand: return CGRect(x: 8.25, y: 2, width: 1.25, height: 1)
        case .rightOption: return CGRect(x: 9.5, y: 2, width: 1, height: 1)
        }
    }

    static let blank: [CGRect] = {
        let widths: [[CGFloat]] = [
            [1.75] + Array(repeating: 1, count: 10) + [1.75],
            [2.25] + Array(repeating: 1, count: 9) + [2.25],
        ]
        var keys = [CGRect(x: 4.25, y: 2, width: 4, height: 1),
                    CGRect(x: 10.5, y: 2.5, width: 1, height: 0.5), CGRect(x: 11.5, y: 2, width: 1, height: 0.5),
                    CGRect(x: 11.5, y: 2.5, width: 1, height: 0.5), CGRect(x: 12.5, y: 2.5, width: 1, height: 0.5)]
        for (row, widths) in widths.enumerated() {
            var x: CGFloat = 0
            for width in widths {
                keys.append(CGRect(x: x, y: CGFloat(row), width: width, height: 1))
                x += width
            }
        }
        return keys
    }()

    static func frame(_ key: CGRect, unit: CGFloat) -> CGRect {
        CGRect(x: key.minX * unit, y: key.minY * unit, width: key.width * unit, height: key.height * unit)
            .insetBy(dx: unit * 0.06, dy: unit * (key.height < 1 ? 0.03 : 0.06))
    }

    static func radius(_ unit: CGFloat) -> CGFloat { unit * 0.15 }
}

/// What a key is made of: solid, a little rounded toward the light, and standing out of the keyboard.
private struct Cap {
    let isDark: Bool
    /// From top to bottom.
    var body: [Color] { isDark ? [Color(white: 0.15), Color(white: 0.085)] : [Color(white: 1), Color(white: 0.93)] }
    var side: Color { isDark ? Color(white: 0.02) : Color(white: 0.7) }
    var edge: [Color] {
        isDark ? [.white.opacity(0.34), .white.opacity(0.07)] : [.black.opacity(0.12), .black.opacity(0.25)]
    }
    /// How far it stands out, in keys.
    static let height: CGFloat = 0.045
}

private struct BlankKeys: View {
    let unit: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let cap = Cap(isDark: colorScheme == .dark)
        Canvas { canvas, _ in
            for key in Keys.blank {
                let frame = Keys.frame(key, unit: unit)
                let radius = Keys.radius(unit) * (key.height < 1 ? 0.7 : 1)
                let shape = Path(roundedRect: frame, cornerRadius: radius, style: .continuous)
                let top = CGPoint(x: 0, y: frame.minY), bottom = CGPoint(x: 0, y: frame.maxY)
                canvas.fill(shape.offsetBy(dx: 0, dy: unit * Cap.height), with: .color(cap.side))
                canvas.fill(shape, with: .linearGradient(Gradient(colors: cap.body), startPoint: top, endPoint: bottom))
                canvas.stroke(
                    Path(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius - 0.5, style: .continuous),
                    with: .linearGradient(Gradient(colors: cap.edge.map { $0.opacity(0.75) }), startPoint: top, endPoint: bottom), lineWidth: 1)
            }
        }
    }
}

/// The light under the keys. It runs from a key through the whole keyboard when that goes down, and calms down
/// while it is held. The user chose it soft and white.
private struct KeyLight: View {
    let unit: CGFloat
    let key: CGRect
    let isOn: Bool
    /// White, as on a MacBook.
    static let color = Color(white: 0.96)

    var body: some View {
        let key = Keys.frame(key, unit: unit)
        let reach = unit * 11
        RadialGradient(
            stops: [
                .init(color: .white, location: 0), .init(color: Self.color, location: 0.12),
                .init(color: Self.color.opacity(0.75), location: 0.5), .init(color: Self.color.opacity(0), location: 1),
            ],
            center: .center, startRadius: 0, endRadius: reach)
            .frame(width: reach * 2, height: reach * 2)
            .scaleEffect(isOn ? 1 : 0.12)
            .animation(isOn ? .easeOut(duration: 0.5) : .easeIn(duration: 0.3), value: isOn)
            .modifier(Fire(share: isOn ? 1 : 0, isOn: isOn, rest: 0.5))
            .animation(isOn ? .linear(duration: 0.9) : .easeOut(duration: 0.28), value: isOn)
            .opacity(0.45)
            .position(x: key.midX, y: key.midY)
    }
}

/// Bright at once, and then down to `rest`.
private struct Fire: ViewModifier, Animatable {
    var share: Double
    let isOn: Bool
    let rest: Double

    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(!isOn ? share * rest : share < 0.08 ? share / 0.08 : 1 - (1 - rest) * (share - 0.08) / 0.92)
    }
}

/// A key that can be chosen: only these say what they are. Light comes out around it if it is, and it goes down while it is held.
private struct KeyCap: View {
    let key: TriggerKey
    let unit: CGFloat
    /// Whether it is chosen. If not, what is written on it is faint.
    let isOn: Bool
    let isHeld: Bool
    @ObservedObject var isPointed: Live<Bool>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let cap = Cap(isDark: isDark)
        let shape = RoundedRectangle(cornerRadius: Keys.radius(unit), style: .continuous)
        let press = Animation.easeOut(duration: isHeld ? 0.06 : 0.16)
        ZStack {
            // The light that comes out right at the edge.
            light(shape)
                .modifier(Fire(share: isHeld ? 1 : 0, isOn: isHeld, rest: 0.8))
                .animation(isHeld ? .linear(duration: 0.5) : .easeOut(duration: 0.28), value: isHeld)
            light(shape).opacity(isOn ? 0.75 : 0)
                .animation(.easeOut(duration: 0.2), value: isOn)
            shape.fill(cap.side).offset(y: unit * Cap.height)
                .opacity(isHeld ? 0 : 1)
                .animation(press, value: isHeld)
            ZStack {
                shape.fill(LinearGradient(colors: cap.body, startPoint: .top, endPoint: .bottom))
                // A little lighter than the others, which are faded.
                shape.fill(.white.opacity(isDark ? 0.05 : 0))
                shape.fill((isDark ? Color.white : .black).opacity(isPointed.value ? (isDark ? 0.07 : 0.04) : 0))
                    .animation(.easeOut(duration: 0.12), value: isPointed.value)
                shape.strokeBorder(LinearGradient(colors: cap.edge, startPoint: .top, endPoint: .bottom), lineWidth: 1)
                // Light doesn't show on a light keyboard.
                shape.strokeBorder(.black.opacity(isDark || !isOn ? 0 : 0.75), lineWidth: 1.5)
                    .animation(.easeOut(duration: 0.2), value: isOn)
                legend(isDark ? .white : .black)
                    .shadow(color: KeyLight.color.opacity(isDark && isOn ? 0.9 : 0), radius: unit * 0.07)
                    .drawnOnce(edge: unit * 0.25)
                    .opacity(isOn ? 1 : 0.4)
                    .animation(.easeOut(duration: 0.2), value: isOn)
            }
            .scaleEffect(isHeld ? 0.965 : 1)
            .offset(y: isHeld ? unit * Cap.height * 0.8 : 0)
            .animation(press, value: isHeld)
        }
        .contentShape(shape)
    }

    private func light(_ shape: RoundedRectangle) -> some View {
        ZStack {
            shape.stroke(KeyLight.color.opacity(0.27), lineWidth: unit * 0.18).blur(radius: unit * 0.13)
            shape.stroke(.white.opacity(0.38), lineWidth: unit * 0.04).blur(radius: unit * 0.025)
        }
        .drawnOnce(edge: unit * 0.5)
    }

    /// As on a MacBook, the symbol is on the side of the space bar.
    private func legend(_ ink: Color) -> some View {
        VStack(spacing: 0) {
            Image(systemName: key.symbol).font(.system(size: unit * 0.24, weight: .medium))
                .frame(maxWidth: .infinity, alignment: key.isLeft ? .trailing : .leading)
            Spacer(minLength: 0)
            Text(key.word).font(.system(size: unit * 0.2, weight: .medium)).fixedSize()
        }
        .foregroundStyle(ink)
        .padding(.horizontal, unit * 0.12)
        .padding(.top, unit * 0.14)
        .padding(.bottom, unit * 0.09)
    }
}

private struct KeyPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private extension TriggerKey {
    var symbol: String {
        switch self {
        case .function: return "globe"
        case .control: return "control"
        case .leftOption, .rightOption: return "option"
        case .leftCommand, .rightCommand: return "command"
        }
    }
}

/// Shakes the last key that is on when a click tries to turn it off.
private struct Refusal: ViewModifier {
    let key: TriggerKey
    @ObservedObject private var refused: Live<[TriggerKey: Int]>

    init(model: TrackpadModel, key: TriggerKey) {
        self.key = key
        refused = model.refusedKeys
    }

    func body(content: Content) -> some View {
        let times = refused.value[key] ?? 0
        content.modifier(Shake(turns: Double(times))).animation(.linear(duration: 0.36), value: times)
    }

    private struct Shake: GeometryEffect {
        var turns: Double
        var animatableData: Double {
            get { turns }
            set { turns = newValue }
        }

        func effectValue(size: CGSize) -> ProjectionTransform {
            let share = turns - turns.rounded(.down)
            return ProjectionTransform(CGAffineTransform(translationX: sin(share * .pi * 6) * 4 * (1 - share), y: 0))
        }
    }
}
