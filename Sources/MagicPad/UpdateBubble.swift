import AppKit
import MagicPadCore
import SwiftUI

/// The bubble under the menu bar icon that offers an update and shows how far it is.
@MainActor
final class UpdateBubble: NSObject, NSPopoverDelegate {
    enum State {
        case idle
        case checking
        case upToDate(Version)
        case available(Version, current: Version, notes: URL, install: () -> Void)
        /// What it is doing, and how much is done from 0 to 1.
        case working(String, Double)
        case updated(Version)
        /// The report is a prompt for a coding agent, with everything about this Mac and the update.
        case failed(String, log: URL?, report: Task<String, Never>)
    }

    @MainActor
    fileprivate final class Model: ObservableObject {
        @Published var state = State.idle
        @Published var hasCopied = false
        var close: () -> Void = {}

        func copy(_ report: Task<String, Never>) {
            Task {
                let text = await report.value
                NSPasteboard.general.clearContents()
                hasCopied = NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }

    private let button: NSStatusBarButton
    private let model = Model()
    private let popover = NSPopover()
    private var hasSettled = false

    var state: State { model.state }

    /// What it is doing, in words.
    var step: String {
        guard case .working(let step, _) = model.state else { return "Checking for updates" }
        return step.replacingOccurrences(of: "…", with: "")
    }

    init(button: NSStatusBarButton) {
        self.button = button
        super.init()
        let content = NSHostingController(rootView: BubbleView(model: model))
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        popover.delegate = self
        model.close = { [weak self] in self?.popover.close() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(iconMoved), name: NSWindow.didMoveNotification, object: nil)
    }

    func show(_ state: State) {
        model.state = state
        model.hasCopied = false
        popover.behavior = .applicationDefined
        switch state {
        case .upToDate, .updated: popover.behavior = .transient  // A click anywhere closes it.
        default: break
        }
        showWhenReady(lastPlace: nil)
    }

    /// Right after MagicPad starts, the icon still moves to its place in the menu bar. The bubble
    /// would point at nothing then, so this waits until the icon has stayed where it is.
    private func showWhenReady(lastPlace: NSRect?) {
        if popover.isShown { return }
        if case .idle = model.state { return }
        let place = button.window?.frame
        if hasSettled || (place != nil && place == lastPlace) {
            hasSettled = true
            point()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            MainActor.assumeIsolated { self?.showWhenReady(lastPlace: place) }
        }
    }

    private func point() {
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    /// The icon moves when others in the menu bar come and go.
    @objc private func iconMoved(_ notification: Notification) {
        if popover.isShown, notification.object as? NSWindow === button.window { point() }
    }

    /// The progress, without bringing the bubble back.
    func update(_ text: String, _ fraction: Double) {
        model.state = .working(text, fraction)
    }

    nonisolated func popoverDidClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            switch model.state {
            case .checking, .working: break
            default: model.state = .idle
            }
        }
    }
}

private struct BubbleView: View {
    @ObservedObject var model: UpdateBubble.Model

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 10) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(width: 340)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle:
            EmptyView()
        case .checking:
            text("Checking for Updates…")
            ProgressView().progressViewStyle(.linear)
        case .upToDate(let version):
            text("You're Up to Date", "MagicPad \(version) is the newest version.")
        case .available(let version, let current, let notes, let install):
            text(
                "MagicPad \(version) Is Available",
                "You have \(current). MagicPad builds the new version on this Mac and restarts.")
            HStack(spacing: 8) {
                Button("Update", action: install).buttonStyle(BubbleButton(isProminent: true))
                Button("Later", action: model.close).buttonStyle(BubbleButton())
                Spacer(minLength: 0)
                // Not blue like other links: on glass that is hard to read over a blue wallpaper.
                Button { NSWorkspace.shared.open(notes) } label: {
                    HStack(spacing: 3) {
                        Text("What's New")
                        Image(systemName: "arrow.up.right").imageScale(.small)
                    }
                    .foregroundStyle(Color.primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        case .working(let step, let fraction):
            text("Updating MagicPad")
            ProgressView(value: fraction)
                .tint(.blue)
                .animation(.linear(duration: 0.2), value: fraction)
            HStack {
                Text(step)
                Spacer()
                Text("\(Int(fraction * 100))%").monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        case .updated(let version):
            text("MagicPad Is Updated", "You now have \(version).")
        case .failed(let reason, let log, let report):
            text("Couldn't Update", reason + "\n\nYour current version still works.")
            HStack(spacing: 8) {
                Button("OK", action: model.close).buttonStyle(BubbleButton(isProminent: true))
                Button { model.copy(report) } label: {
                    // Both take up space, so that the button keeps its width.
                    ZStack {
                        Text("Copy for Agent").opacity(model.hasCopied ? 0 : 1)
                        Label("Copied", systemImage: "checkmark").opacity(model.hasCopied ? 1 : 0)
                    }
                }
                .buttonStyle(BubbleButton())
                .help("Copies a prompt with the log and details about this Mac, to paste into a coding agent")
                Spacer(minLength: 0)
                if let log {
                    Button { NSWorkspace.shared.open(log) } label: {
                        Text("Show Log").foregroundStyle(Color.primary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }
        }
    }

    private func text(_ title: String, _ detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline)
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Apple's own buttons turn gray or faint while another app is the active one, which is the usual
/// case for a menu bar app.
private struct BubbleButton: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.medium)
            .foregroundStyle(isProminent ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(isProminent ? Color.blue : Color.primary.opacity(0.14), in: Capsule())
            .overlay(GlassRim(shape: Capsule()))
            .brightness(configuration.isPressed ? -0.15 : 0)
            .contentShape(Capsule())
            .fixedSize()
    }
}
