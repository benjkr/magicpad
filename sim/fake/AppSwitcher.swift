import AppKit
import MagicPadCore

/// Goes through apps that are on every Mac, without switching to them.
final class AppSwitcher: @unchecked Sendable {
    static let shared = AppSwitcher()

    final class App: @unchecked Sendable {
        let id: pid_t
        let name: String
        fileprivate let image: CGImage?
        fileprivate init(_ id: pid_t, _ path: String) {
            self.id = id
            name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            var frame = CGRect(x: 0, y: 0, width: AppSwitcher.iconSize * 2, height: AppSwitcher.iconSize * 2)
            image = NSWorkspace.shared.icon(forFile: path).cgImage(forProposedRect: &frame, context: nil, hints: nil)
        }
    }
    struct Entry { let app: App; let isAway: Bool }

    static let iconSize = 64.0
    static var names = ["FaceTime", "Mail", "Messages", "Music", "Notes", "Calendar", "Photos", "Maps"]

    private var apps: [App] = []
    private(set) var entries: [Entry] = []
    private var chosen: Int?
    var count: Int { entries.count }

    @MainActor
    func start() {
        guard apps.isEmpty else { return }
        apps = Self.names.enumerated().map {
            App(pid_t($0 + 1), ($1.hasPrefix("/") ? $1 : "/System/Applications/" + $1) + ".app")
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
    func end() {
        if let chosen { apps.insert(apps.remove(at: chosen), at: 0) }
        chosen = nil
    }
    func icon(of app: App) -> CGImage? { app.image }
}
