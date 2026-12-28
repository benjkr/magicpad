import SwiftUI

/// The faded keyboard above the trackpad in the window, in its real size next to it. It shows where the trackpad is, and
/// which keys to hold, one or the other: all others are blank.
struct KeyboardBackdrop: View {
    @ObservedObject var model: TrackpadModel

    /// What it may cover, in the window: the column of the trackpad, below the tabs.
    static let frame = CGRect(x: 0, y: 44, width: 608, height: 182)
    /// On a MacBook, the trackpad is as wide as this many keys.
    private static let keysPerPad: CGFloat = 6.84
    /// How far the lowest row is from the trackpad.
    private static let gap: CGFloat = 13

    var body: some View {
        let layout = SceneLayout(model: model)
        let unit = layout.smallPad.width / Self.keysPerPad
        let size = CGSize(width: Keys.columns * unit, height: Keys.rows * unit)
        let bottom = layout.smallPadCenter.y - layout.smallPad.height / 2 - Self.gap - Self.frame.minY
        ZStack {
            ZStack {
                // Shines through between the keys.
                KeyLight(unit: unit, key: Keys.leftOption, isHeld: model.isLeftKeyHeld)
                KeyLight(unit: unit, key: Keys.rightOption, isHeld: model.isRightKeyHeld)
                BlankKeys(unit: unit)
            }
            .mask(alignment: .bottom) {
                // Fades with the distance from the trackpad.
                RadialGradient(
                    stops: [
                        .init(color: .white.opacity(0.85), location: 0), .init(color: .white.opacity(0.7), location: 0.45),
                        .init(color: .white.opacity(0.2), location: 0.8), .init(color: .clear, location: 1),
                    ],
                    center: .bottom, startRadius: 0, endRadius: unit * 5.4)
                    .frame(height: unit * 6)
                    .scaleEffect(x: 1, y: 0.52, anchor: .bottom)
                    // The light goes on a little below the keys.
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.white.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                            .mask(LinearGradient(colors: [.clear, .white, .white, .clear], startPoint: .leading, endPoint: .trailing))
                            .frame(height: Self.gap - 2).offset(y: Self.gap - 2)
                    }
            }
            OptionKey(unit: unit, isLeft: true, isHeld: model.isLeftKeyHeld)
            OptionKey(unit: unit, isLeft: false, isHeld: model.isRightKeyHeld)
        }
        .frame(width: size.width, height: size.height)
        .position(x: layout.smallPadCenter.x, y: bottom - size.height / 2)
        .frame(width: Self.frame.width, height: Self.frame.height)
        .mask {
            // Stays clear of the tabs,
            LinearGradient(
                stops: [.init(color: .clear, location: 0.03), .init(color: .white, location: 0.35)], startPoint: .top, endPoint: .bottom)
        }
        .mask {
            // and of the arsenal.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0), .init(color: .white, location: 0.035),
                    .init(color: .white, location: 0.965), .init(color: .clear, location: 1),
                ],
                startPoint: .leading, endPoint: .trailing)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The lowest rows of a MacBook's keyboard, counted in keys from the upper left corner. Only the space bar is one key shorter:
/// otherwise the left Option key would lie outside of the window. So both are equally far from the middle.
private enum Keys {
    static let columns: CGFloat = 14.5
    static let rows: CGFloat = 3
    static let leftOption = CGRect(x: 3, y: 2, width: 1, height: 1)
    static let rightOption = CGRect(x: 10.5, y: 2, width: 1, height: 1)

    static let blank: [CGRect] = {
        let widths: [[CGFloat]] = [
            [1.75] + Array(repeating: 1, count: 11) + [1.75],
            [2.25] + Array(repeating: 1, count: 10) + [2.25],
            [1, 1, 1, 1, 1.25, 4, 1.25],
        ]
        var keys = [CGRect(x: 11.5, y: 2.5, width: 1, height: 0.5), CGRect(x: 12.5, y: 2, width: 1, height: 0.5),
                    CGRect(x: 12.5, y: 2.5, width: 1, height: 0.5), CGRect(x: 13.5, y: 2.5, width: 1, height: 0.5)]
        for (row, widths) in widths.enumerated() {
            var x: CGFloat = 0
            for width in widths {
                let key = CGRect(x: x, y: CGFloat(row), width: width, height: 1)
                if key != leftOption { keys.append(key) }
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

/// The light under the keys. It runs from an Option key through the whole keyboard when that goes down, and calms down
/// while it is held. The user chose it soft, white and without any light at rest.
private struct KeyLight: View {
    let unit: CGFloat
    let key: CGRect
    @ObservedObject var isHeld: Live<Bool>
    /// White, as on a MacBook.
    static let color = Color(white: 0.96)

    var body: some View {
        let key = Keys.frame(key, unit: unit), isOn = isHeld.value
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

/// An Option key: only these two say what they are. It goes down while it is held, and light comes out around it.
private struct OptionKey: View {
    let unit: CGFloat
    let isLeft: Bool
    @ObservedObject var isHeld: Live<Bool>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark, isOn = isHeld.value
        let cap = Cap(isDark: isDark)
        let frame = Keys.frame(isLeft ? Keys.leftOption : Keys.rightOption, unit: unit)
        let shape = RoundedRectangle(cornerRadius: Keys.radius(unit), style: .continuous)
        let press = Animation.easeOut(duration: isOn ? 0.06 : 0.16)
        ZStack {
            // The light that comes out right at the edge.
            ZStack {
                shape.stroke(KeyLight.color.opacity(0.27), lineWidth: unit * 0.18).blur(radius: unit * 0.13)
                shape.stroke(.white.opacity(0.38), lineWidth: unit * 0.04).blur(radius: unit * 0.025)
            }
            .modifier(Fire(share: isOn ? 1 : 0, isOn: isOn, rest: 0.8))
            .animation(isOn ? .linear(duration: 0.5) : .easeOut(duration: 0.28), value: isOn)
            shape.fill(cap.side).offset(y: unit * Cap.height)
                .opacity(isOn ? 0 : 1)
                .animation(press, value: isOn)
            ZStack {
                shape.fill(LinearGradient(colors: cap.body, startPoint: .top, endPoint: .bottom))
                // A little lighter than the others, which are faded.
                shape.fill(.white.opacity(isDark ? 0.05 : 0))
                shape.strokeBorder(LinearGradient(colors: cap.edge, startPoint: .top, endPoint: .bottom), lineWidth: 1)
                legend(isDark ? .white.opacity(0.8) : .black.opacity(0.8))
                legend(isDark ? .white : .black)
                    .shadow(color: KeyLight.color.opacity(isDark ? 0.9 : 0), radius: unit * 0.07)
                    .opacity(isOn ? 1 : 0)
            }
            .scaleEffect(isOn ? 0.965 : 1)
            .offset(y: isOn ? unit * Cap.height * 0.8 : 0)
            .animation(press, value: isOn)
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
    }

    /// As on a MacBook, the symbol is on the side of the space bar.
    private func legend(_ ink: Color) -> some View {
        VStack(spacing: 0) {
            Image(systemName: "option").font(.system(size: unit * 0.2, weight: .medium))
                .frame(maxWidth: .infinity, alignment: isLeft ? .trailing : .leading)
            Spacer(minLength: 0)
            Text("option").font(.system(size: unit * 0.165, weight: .medium)).fixedSize()
        }
        .foregroundStyle(ink)
        .padding(.horizontal, unit * 0.13)
        .padding(.top, unit * 0.14)
        .padding(.bottom, unit * 0.09)
    }
}
