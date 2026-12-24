import CoreFoundation
import Darwin
import Dispatch

/// Plays or pauses whatever app is playing, like the play/pause key on the keyboard.
/// This uses Apple's private MediaRemote framework, because pressing that key from an app
/// would need a permission.
enum MediaControl {
    private typealias SendCommand = @convention(c) (UInt32, CFDictionary?) -> Bool
    private static let togglePlayPauseCommand: UInt32 = 2

    private static let sendCommand: SendCommand? = {
        guard let library = dlopen(
            "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
            let address = dlsym(library, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(address, to: SendCommand.self)
    }()

    private static let queue = DispatchQueue(label: "MagicPad.media", qos: .userInteractive)

    /// Only used on the queue, like the two below.
    private static let state = PlaybackState()
    /// What the last press led to, and when.
    private static var lastPress: (isPlaying: Bool, time: DispatchTime)?
    /// How long an app gets to report that it reacted to a press.
    private static let settling = DispatchTimeInterval.seconds(1)

    /// Gets everything ready ahead of time, so the first press doesn't have to wait for it.
    static func prepare() {
        queue.async {
            _ = sendCommand
            state.start()
        }
    }

    /// Calls back on the main thread with whether it plays now, or nil if macOS doesn't tell.
    static func togglePlayPause(_ completion: @escaping @MainActor (Bool?) -> Void) {
        queue.async {
            // Asked before the press, because apps take a moment to react to it. For the same reason,
            // a quick second press goes by what the first one did.
            let wasPlaying: Bool?
            if let lastPress, DispatchTime.now() < lastPress.time + settling {
                wasPlaying = lastPress.isPlaying
            } else {
                wasPlaying = state.isPlaying()
            }
            _ = sendCommand?(togglePlayPauseCommand, nil)
            let isPlaying = wasPlaying.map { !$0 }
            lastPress = isPlaying.map { ($0, .now()) }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(isPlaying) } }
            state.restartIfNeeded()
        }
    }
}
