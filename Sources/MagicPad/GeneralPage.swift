import MagicPadCore
import SwiftUI

/// The pages of the window.
enum SettingsTab: CaseIterable {
    case controls, general

    var title: String { self == .controls ? "Controls" : "General" }
    var symbol: String { self == .controls ? "rectangle.topthird.inset.filled" : "gearshape" }
}

/// The switch between the pages, at the top of the window.
struct SettingsTabs: View {
    private let model: TrackpadModel
    @ObservedObject private var tab: Live<SettingsTab>
    @Environment(\.colorScheme) private var colorScheme
    private static let size = CGSize(width: 112, height: 26)

    init(model: TrackpadModel) {
        self.model = model
        tab = model.tab
    }

    var body: some View {
        let isDark = colorScheme == .dark, place = SettingsTab.allCases.firstIndex(of: tab.value) ?? 0
        HStack(spacing: 0) {
            ForEach(SettingsTab.allCases, id: \.self) { page in
                Button { model.onTab?(page) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: page.symbol).font(.system(size: 11, weight: .medium))
                        Text(page.title).font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.primary.opacity(page == tab.value ? 1 : 0.65))
                    .frame(width: Self.size.width, height: Self.size.height)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == tab.value ? .isSelected : [])
            }
        }
        .background(alignment: .leading) {
            Capsule().fill(.white.opacity(isDark ? 0.2 : 0.8))
                .overlay(GlassRim(shape: Capsule(), strength: 0.7))
                .frame(width: Self.size.width)
                .offset(x: Self.size.width * CGFloat(place))
        }
        .padding(2)
        .background {
            Capsule().fill(.white.opacity(isDark ? 0.06 : 0.25)).glass(in: Capsule())
                .overlay(GlassRim(shape: Capsule(), strength: 0.7))
        }
        .fixedSize()
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: tab.value)
    }
}

/// What isn't about a single control. Above every switch, a small demo plays what it does.
struct GeneralPage: View {
    @ObservedObject private var model: TrackpadModel
    @ObservedObject private var jumpsToFinger: Live<Bool>
    @ObservedObject private var showsWindows: Live<Bool>
    @ObservedObject private var badge: Live<WindowsBadge?>

    init(model: TrackpadModel) {
        self.model = model
        jumpsToFinger = model.jumpsToFinger
        showsWindows = model.showsWindows
        badge = model.badge
    }

    var body: some View {
        VStack(spacing: 16) {
            switches
            RecorderCard()
        }
        .background { DemoClock(demos: [model.jumpDemo, model.windowsDemo]) }
        .position(x: WindowLayout.window.width / 2, y: WindowLayout.arsenal.midY)
    }

    private var switches: some View {
        let hasApps = model.has(.apps), missing = hasApps && showsWindows.value ? badge.value : nil
        return HStack(spacing: 16) {
            SettingCard(
                title: "Jump to Finger Position", detail: "A slider goes straight to where you touch it.",
                isOn: Binding(get: { jumpsToFinger.value }, set: {
                    jumpsToFinger.set($0)
                    model.onJumpsToFinger?($0)
                })
            ) { JumpPicture(demo: model.jumpDemo, jumps: jumpsToFinger.value) }
            SettingCard(
                title: "Show Windows in Switch Apps",
                detail: !hasApps ? "Put Switch Apps on the trackpad to use this."
                    : missing?.detail(needsOverride: Permission.needsOverride) ?? "Move your finger down on an app to pick a window.",
                isOn: Binding(get: { showsWindows.value }, set: { model.onShowsWindows?($0) }),
                isAvailable: hasApps, allow: missing == nil ? nil : { model.onAllowMissing?() }
            ) { WindowsPicture(demo: model.windowsDemo, showsWindows: showsWindows.value) }
        }
    }
}

private struct SettingCard<Picture: View>: View {
    let title: String
    let detail: String
    let isOn: Binding<Bool>
    var isAvailable = true
    /// Goes on to what macOS doesn't allow yet.
    var allow: (() -> Void)?
    @ViewBuilder let picture: Picture

    var body: some View {
        let inner = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(spacing: 16) {
            picture
                .frame(width: DemoLayout.size.width, height: DemoLayout.size.height)
                .background { DemoDesktop() }
                .clipShape(inner)
                .overlay(inner.strokeBorder(.white.opacity(0.2)))
                .opacity(isAvailable ? 1 : 0.45)
                .accessibilityHidden(true)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .fixedSize()
                Spacer(minLength: 0)
                if let allow { Button("Allow…", action: allow).buttonStyle(BubbleButton(isProminent: true)) }
                Toggle(title, isOn: isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!isAvailable)
            }
            .frame(height: 40)
            .padding(.horizontal, 6)
        }
        .padding(12)
        .padding(.bottom, 4)
        .frame(width: 444)
        .settingsCard()
    }
}

extension View {
    /// The glass below a setting.
    func settingsCard() -> some View { modifier(SettingsGlass()) }
}

private struct SettingsGlass: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        content
            .background {
                ZStack {
                    Color.clear.glass(in: shape)
                    shape.fill(.white.opacity(colorScheme == .dark ? 0.06 : 0.25))
                    GlassRim(shape: shape, strength: 0.8)
                }
            }
            // Gray switches would look turned off while another app is the active one.
            .environment(\.controlActiveState, .key)
    }
}
