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

        /// Whether it only says something, and there is nothing to choose or wait for.
        var isMessage: Bool {
            switch self {
            case .upToDate, .updated: return true
            default: return false
            }
        }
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

    /// How long it says that MagicPad is up to date.
    private static let readingTime = 4.0

    private let item: NSStatusItem
    private let button: NSStatusBarButton
    /// The menu of the icon. While the bubble is open, a click on the icon closes the bubble instead.
    private let menu: NSMenu?
    private let model = Model()
    private let popover = NSPopover()
    private var hasSettled = false
    private var isClosing = false
    /// Whether there was something new to show while it was closing.
    private var comesBack = false
    private var closing: DispatchWorkItem?
    private var clickMonitors: [Any] = []

    var state: State { model.state }

    /// What it is doing, in words.
    var step: String {
        guard case .working(let step, _) = model.state else { return "Checking for updates" }
        return step.replacingOccurrences(of: "…", with: "")
    }

    init?(item: NSStatusItem) {
        guard let button = item.button else { return nil }
        self.item = item
        self.button = button
        menu = item.menu
        super.init()
        button.target = self
        button.action = #selector(close)
        let content = NSHostingController(rootView: BubbleView(model: model))
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        popover.delegate = self
        // The other kinds only notice some clicks while another app is the active one, which is
        // nearly always.
        popover.behavior = .applicationDefined
        model.close = { [weak self] in self?.close() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(iconMoved), name: NSWindow.didMoveNotification, object: nil)
    }

    func show(_ state: State) {
        model.state = state
        model.hasCopied = false
        closing?.cancel()
        // Someone who waited for an update may not be looking, so only this one goes away by itself.
        if case .upToDate = state { closeLater(after: Self.readingTime) }
        if isClosing { comesBack = true } else { showWhenReady(lastPlace: nil) }
    }

    @objc private func close() { popover.close() }

    /// Any click closes a message, on the bubble or anywhere else on the screen.
    private func watchClicks() {
        guard clickMonitors.isEmpty else { return }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let clicked = { [weak self] in
            MainActor.assumeIsolated {
                if let self, self.model.state.isMessage { self.close() }
            }
        }
        // One for clicks in other apps, and one for clicks in MagicPad.
        clickMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { _ in clicked() },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { event in
                clicked()
                return event
            },
        ].compactMap { $0 }
    }

    /// Stays for as long as the pointer is on it.
    private func closeLater(after delay: Double) {
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let frame = self.popover.contentViewController?.view.window?.frame
                if frame?.contains(NSEvent.mouseLocation) == true { self.closeLater(after: 1) } else { self.close() }
            }
        }
        closing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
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
        item.menu = nil
        watchClicks()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    /// Waits a moment, so that the click that closed the bubble doesn't open the menu as well.
    private func returnMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.popover.isShown else { return }
                self.item.menu = self.menu
            }
        }
    }

    /// The icon moves when others in the menu bar come and go.
    @objc private func iconMoved(_ notification: Notification) {
        if popover.isShown, notification.object as? NSWindow === button.window { point() }
    }

    /// The progress, without bringing the bubble back.
    func update(_ text: String, _ fraction: Double) {
        model.state = .working(text, fraction)
    }

    nonisolated func popoverWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            isClosing = true
            clickMonitors.forEach(NSEvent.removeMonitor)
            clickMonitors = []
            closing?.cancel()
        }
    }

    nonisolated func popoverDidClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            isClosing = false
            returnMenu()
            if comesBack {
                comesBack = false
                showWhenReady(lastPlace: nil)
                return
            }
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
        .overlay(alignment: .topTrailing) {
            if model.state.isMessage {
                Button(action: model.close) { Image(systemName: "xmark") }
                    .buttonStyle(CloseButton())
                    .accessibilityLabel("Close")
                    .padding(10)
            }
        }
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

private struct CloseButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Color.primary)
            .frame(width: 20, height: 20)
            .background(Color.primary.opacity(0.14), in: Circle())
            .overlay(GlassRim(shape: Circle()))
            .brightness(configuration.isPressed ? -0.15 : 0)
            .contentShape(Circle())
    }
}
