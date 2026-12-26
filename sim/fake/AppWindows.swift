import AppKit
import MagicPadCore

/// Windows that don't exist, instead of those of other apps.
enum AppWindows {
    struct Window: Equatable, Sendable {
        let id: UInt32
        let title: String
        let size: CGSize
        let isMinimized: Bool
    }
    static var isAllowed: Bool { Permission.accessibility.state == .allowed }
    static func bringToFront(_ window: Window) {}
}
