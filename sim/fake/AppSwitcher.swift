import AppKit
import MagicPadCore

/// Goes through apps that are on every Mac, without switching to them. Some have several windows, with drawn pictures.
final class AppSwitcher: @unchecked Sendable {
    static let shared = AppSwitcher()

    final class App: @unchecked Sendable {
        let id: pid_t
        let name: String
        fileprivate let image: CGImage?
        fileprivate init(_ id: pid_t, _ name: String) {
            (self.id, self.name) = (id, name)
            var frame = CGRect(x: 0, y: 0, width: AppSwitcher.iconSize * 2, height: AppSwitcher.iconSize * 2)
            let place = ["Safari": "/Applications/Safari.app"][name] ?? "/System/Applications/\(name).app"
            image = NSWorkspace.shared.icon(forFile: place).cgImage(forProposedRect: &frame, context: nil, hints: nil)
        }
    }
    struct Entry { let app: App; let isAway: Bool }
    struct Windows: Equatable { var all: [AppWindows.Window]; var chosen: Int }

    static let iconSize = 64.0
    static var names = ["FaceTime", "TextEdit", "Notes", "Music", "Calendar", "Photos", "Maps", "Mail"]
    private static let titles = [
        "TextEdit": ["Trip to Rome", "Pancakes", "Letter to Grandma"], "Notes": ["Garden Plan", "Books to Read"],
        "Mail": ["Inbox", "Weekend"],
    ]

    private var apps: [App] = []
    private(set) var entries: [Entry] = []
    private var windows: [pid_t: Windows] = [:]
    private var pictures: [UInt32: CGImage] = [:]
    private var chosen: Int?
    var count: Int { entries.count }
    var showsWindows = true
    private var hasWindows: Bool { showsWindows && AppWindows.isAllowed }
    @MainActor var onPicture: ((UInt32, CGImage) -> Void)?
    @MainActor var onWindowCount: (() -> Void)?

    @MainActor
    func start() {
        guard apps.isEmpty else { return }
        apps = Self.names.enumerated().map { App(pid_t($0 + 1), $1) }
        for app in apps {
            guard let titles = Self.titles[app.name] else { continue }
            let all = titles.enumerated().map { index, title in
                AppWindows.Window(id: UInt32(app.id) * 100 + UInt32(index), title: title, size: CGSize(width: 1500, height: 940), isMinimized: false)
            }
            windows[app.id] = Windows(all: all, chosen: 0)
            for (index, window) in all.enumerated() { pictures[window.id] = DrawnWindow.picture(window.title, Int(app.id) * 3 + index) }
        }
    }
    func begin(_ completion: @escaping ([Entry]) -> Void) {
        entries = apps.map { Entry(app: $0, isAway: false) }
        let row = entries
        DispatchQueue.main.async { completion(row) }
    }
    func go(to index: Int) -> Entry? {
        guard entries.indices.contains(index) else { return nil }
        chosen = index
        return entries[index]
    }
    func go(toWindow window: Int, at index: Int) -> AppWindows.Window? {
        guard let list = windows(at: index), list.all.indices.contains(window) else { return nil }
        chosen = index
        windows[entries[index].app.id]?.chosen = window
        return list.all[window]
    }
    func windows(at index: Int) -> Windows? { hasWindows && entries.indices.contains(index) ? windows[entries[index].app.id] : nil }
    func windowCount(of app: pid_t) -> Int { hasWindows ? windows[app]?.all.count ?? 1 : 1 }
    func picture(of window: UInt32) -> CGImage? { Permission.screenRecording.state == .allowed ? pictures[window] : nil }
    func takePictures(at index: Int) {}
    func end() {
        if let chosen { apps.insert(apps.remove(at: chosen), at: 0) }
        chosen = nil
    }
    func icon(of app: App) -> CGImage? { app.image }

    private var large: [String: CGImage] = [:]
    var hasPreviews: Bool { hasWindows && Permission.screenRecording.state == .allowed }
    @MainActor var onPreview: ((UInt32, CGImage) -> Void)?
    func frontWindow(of app: pid_t) -> AppWindows.Window? {
        if let list = windows[app] { return list.all[list.chosen] }
        return apps.first { $0.id == app }.map {
            AppWindows.Window(id: UInt32(app) * 100, title: $0.name, size: CGSize(width: 1500, height: 940), isMinimized: false)
        }
    }
    /// Made-up windows, as large as real ones.
    func preview(of id: UInt32) -> CGImage? {
        let app = pid_t(id / 100), window = Int(id % 100)
        guard let one = apps.first(where: { $0.id == app }) else { return nil }
        let title = windows[app]?.all[window].title ?? one.name, key = "\(app) \(window)"
        if let old = large[key] { return old }
        let size = CGSize(width: 1500, height: 940), hue = CGFloat((Int(app) * 37 + window * 11) % 100) / 100
        let image = NSImage(size: size, flipped: true) { frame in
            NSColor(white: 0.13, alpha: 1).setFill(); frame.fill()
            NSColor(hue: hue, saturation: 0.25, brightness: 0.2, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 330, height: 940).fill()
            NSColor(white: 1, alpha: 0.06).setFill(); NSRect(x: 330, y: 0, width: 1170, height: 78).fill()
            for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() { color.setFill(); NSBezierPath(ovalIn: NSRect(x: 28 + i * 34, y: 28, width: 22, height: 22)).fill() }
            (title as NSString).draw(at: NSPoint(x: 366, y: 20), withAttributes: [.font: NSFont.systemFont(ofSize: 30, weight: .semibold), .foregroundColor: NSColor.white])
            for row in 0..<9 {
                NSColor(white: 1, alpha: row == window + 1 ? 0.18 : 0.05).setFill(); NSBezierPath(roundedRect: NSRect(x: 22, y: 100 + row * 68, width: 286, height: 54), xRadius: 12, yRadius: 12).fill()
                NSColor(white: 1, alpha: 0.35).setFill(); NSBezierPath(roundedRect: NSRect(x: 44, y: 121 + row * 68, width: 110 + (row * 53 + Int(app) * 29) % 120, height: 12), xRadius: 6, yRadius: 6).fill()
            }
            NSGradient(starting: NSColor(hue: hue, saturation: 0.65, brightness: 0.95, alpha: 1), ending: NSColor(hue: (hue + 0.14).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.55, alpha: 1))?
                .draw(in: NSBezierPath(roundedRect: NSRect(x: 372, y: 118, width: 1086, height: 330), xRadius: 24, yRadius: 24), angle: 35)
            (title as NSString).draw(at: NSPoint(x: 412, y: 350), withAttributes: [.font: NSFont.systemFont(ofSize: 58, weight: .bold), .foregroundColor: NSColor.white])
            for line in 0..<10 { NSColor(white: 1, alpha: 0.28).setFill(); NSBezierPath(roundedRect: NSRect(x: 372, y: 492 + line * 42, width: 560 + (line * 271 + window * 97 + Int(app) * 61) % 520, height: 15), xRadius: 7, yRadius: 7).fill() }
            return true
        }
        var frame = CGRect(origin: .zero, size: size)
        large[key] = image.cgImage(forProposedRect: &frame, context: nil, hints: nil)
        return large[key]
    }
}
