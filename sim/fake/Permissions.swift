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

/// Not saved, so that simulations don't get in each other's way.
extension WindowsOffer {
    static var saved = WindowsOffer(choice: true, wasSeen: true)
    static var openAt: Date?
}
