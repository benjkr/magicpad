import CoreFoundation
import Darwin
import Dispatch
import MagicPadCore

/// Controls whatever app is playing, like the media keys on the keyboard.
/// This uses Apple's private MediaRemote framework, because pressing those keys from an app
/// would need a permission.
enum MediaControl {
    private typealias SendCommand = @convention(c) (UInt32, CFDictionary?) -> Bool
    private enum Command: UInt32 {
        case togglePlayPause = 2
        case nextTrack = 4
        case previousTrack = 5
    }

    private static let sendCommand: SendCommand? = {
        guard let library = dlopen(
            "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
            let address = dlsym(library, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(address, to: SendCommand.self)
    }()

    private static let queue = DispatchQueue(label: "MagicPad.media", qos: .userInteractive)

    /// Loads the framework ahead of time, so the first press doesn't have to wait for it.
    static func prepare() {
        queue.async { _ = sendCommand }
    }

    static func togglePlayPause() { send(.togglePlayPause) }

    static func skip(_ skip: Skip) { send(skip == .next ? .nextTrack : .previousTrack) }

    private static func send(_ command: Command) {
        queue.async { _ = sendCommand?(command.rawValue, nil) }
    }
}
