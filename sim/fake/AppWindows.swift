import AppKit
import MagicPadCore

/// Windows that don't exist, instead of those of other apps.
enum AppWindows {
    struct Window: Equatable, Sendable {
        let id: UInt32
        let title: String
        let size: CGSize
        let isMinimized: Bool
        static func drawn(_ id: UInt32, _ title: String) -> Self {
            Self(id: id, title: title, size: CGSize(width: 640, height: 420), isMinimized: false)
        }
    }
    static var isAllowed: Bool { Permission.accessibility.state == .allowed }
    static func bringToFront(_ window: Window) {}
}
