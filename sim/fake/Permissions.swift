import Foundation
import MagicPadCore

/// What a pretended macOS allows. Everything, unless a scene says something else.
enum Permission: String, CaseIterable, Sendable {
    case accessibility
    case screenRecording

    static var states: [Permission: PermissionState] = [.accessibility: .allowed, .screenRecording: .allowed]
    static var needsOverride = false
    var state: PermissionState { Self.states[self] ?? .missing }
    static func forgetOldVersions() {}
    func request() {}
    func openSettings() {}
    static func answerIfAsked() {}
    static let isQuestionOpen = false
    static let settingsFrame: CGRect? = nil
    static func restart() {}
}

/// What is saved stays in memory, see `Saved`.
extension WindowsOffer {
    private static let choiceKey = "showsWindows", seenKey = "sawWindowsPanel"
    static var saved: WindowsOffer {
        get {
            let defaults = UserDefaults.standard
            return WindowsOffer(choice: defaults.object(forKey: choiceKey) as? Bool, wasSeen: defaults.bool(forKey: seenKey))
        }
        set {
            UserDefaults.standard.set(newValue.choice, forKey: choiceKey)
            UserDefaults.standard.set(newValue.wasSeen, forKey: seenKey)
        }
    }
    static var openAt: Date?
}
