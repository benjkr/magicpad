import Foundation

/// Whether macOS allows something.
public enum PermissionState: Equatable {
    case missing
    /// Allowed, but only for a MagicPad that starts from now on.
    case afterRestart
    /// Allowed, but only for some of the other apps. Since macOS 27.3, the user can choose them.
    case someApps
    case allowed

    /// Whether it can be used, even if not everywhere.
    public var isUsable: Bool { self == .allowed || self == .someApps }
}

/// What a small sign on Switch Apps says about its windows.
public enum WindowsBadge: Equatable, Sendable {
    /// macOS doesn't allow them.
    case windows
    /// The same, but the user said Not Now.
    case off
    /// They are there, but only as drawings.
    case pictures

    /// The others are fine as they are.
    public var isUrgent: Bool { self == .windows }
    public var title: String { "Get More from Switch Apps" }
    /// One short line. The user wants it simple.
    public func detail(needsOverride: Bool) -> String {
        if self == .pictures { return "Turn on Screen Recording for window previews." }
        return needsOverride ? "Allow App Control to pick windows too." : "Turn on Accessibility to pick windows too."
    }
}

/// What the user decided about the windows in Switch Apps, and when MagicPad asks for the permissions they need.
public struct WindowsOffer: Equatable {
    /// Whether they are turned on, or nil if that was never decided.
    public var choice: Bool?
    /// Whether the panel that asks has ever been there.
    public var wasSeen: Bool

    public init(choice: Bool?, wasSeen: Bool) {
        self.choice = choice
        self.wasSeen = wasSeen
    }

    /// False if the panel stays away whatever macOS allows. Then there is no need to ask it.
    public var mayComeUp: Bool { choice ?? !wasSeen }

    /// Whether the panel comes up by itself after Switch Apps was used.
    public func comesUp(accessibility: PermissionState, screenRecording: PermissionState) -> Bool {
        guard mayComeUp else { return false }
        if choice == nil || !accessibility.isUsable { return true }
        // Without pictures it still works, so this is worth saying only once.
        return screenRecording != .allowed && !wasSeen
    }

    /// What the control on the picture of the trackpad says is missing, or nil if everything is as the user wants it.
    public func badge(accessibility: PermissionState, screenRecording: PermissionState) -> WindowsBadge? {
        if accessibility != .allowed { return choice == false ? .off : .windows }
        return choice == true && screenRecording != .allowed ? .pictures : nil
    }

    /// Not Now: without the permission, it is turned off, so that the settings say what is true and nobody asks again.
    public mutating func decline() { choice = false }

    /// Whether a panel that was open when MagicPad quit is there again. System Settings restarts apps that were just
    /// allowed to record the screen.
    public static func comesBack(openAt last: Date?, now: Date) -> Bool {
        guard let last else { return false }
        return (0...60).contains(now.timeIntervalSince(last))
    }
}
