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
                AppWindows.Window(id: UInt32(app.id) * 100 + UInt32(index), title: title, size: CGSize(width: 640, height: 420), isMinimized: false)
            }
            windows[app.id] = Windows(all: all, chosen: 0)
            for (index, window) in all.enumerated() { pictures[window.id] = Self.draw(window.title, Int(app.id) * 3 + index) }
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

    /// A small document with a title and lines of text.
    private static func draw(_ title: String, _ look: Int) -> CGImage? {
        let papers: [(paper: NSColor, ink: NSColor)] = [
            (NSColor(red: 0.96, green: 0.84, blue: 0.66, alpha: 1), NSColor(red: 0.78, green: 0.33, blue: 0.24, alpha: 1)),
            (NSColor(red: 0.81, green: 0.93, blue: 0.87, alpha: 1), NSColor(red: 0.18, green: 0.49, blue: 0.36, alpha: 1)),
            (NSColor(red: 0.85, green: 0.86, blue: 0.98, alpha: 1), NSColor(red: 0.29, green: 0.27, blue: 0.68, alpha: 1)),
        ]
        let (paper, ink) = papers[look % papers.count], size = CGSize(width: 320, height: 210)
        guard let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 210, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        paper.setFill()
        CGRect(origin: .zero, size: size).fill()
        NSColor(white: 0.93, alpha: 1).setFill()
        CGRect(x: 0, y: 186, width: 320, height: 24).fill()
        for (index, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: 9 + index * 16, y: 193, width: 10, height: 10)).fill()
        }
        (title as NSString).draw(at: CGPoint(x: 18, y: 138), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 30), .foregroundColor: ink])
        NSColor(white: 0.25, alpha: 0.45).setFill()
        for line in 0..<5 { CGRect(x: 18, y: 114 - line * 20, width: [270, 250, 280, 230, 120][(line + look) % 5], height: 7).fill() }
        NSGraphicsContext.restoreGraphicsState()
        return image.cgImage
    }
}
