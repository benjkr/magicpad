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
        case seekToPosition = 24
    }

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
            _ = sendCommand?(Command.togglePlayPause.rawValue, nil)
            let isPlaying = wasPlaying.map { !$0 }
            lastPress = isPlaying.map { ($0, .now()) }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(isPlaying) } }
            state.restartIfNeeded()
        }
    }

    static func skip(_ skip: Skip) {
        queue.async {
            _ = sendCommand?((skip == .next ? Command.nextTrack : .previousTrack).rawValue, nil)
            // Apps may start to play when they change songs.
            lastPress = nil
        }
    }

    /// How far the song or video has come, or nil if macOS doesn't tell. Usually takes a few milliseconds.
    /// The trackpad waits for this, so it gives up after a tenth of a second whatever the queue is busy with.
    static func position() -> PlaybackState.Position? {
        var position: PlaybackState.Position?
        let isDone = DispatchSemaphore(value: 0)
        queue.async {
            position = state.position()
            isDone.signal()
            state.restartIfNeeded()
        }
        return isDone.wait(timeout: .now() + 0.1) == .success ? position : nil
    }

    static func seek(to seconds: Double) {
        queue.async {
            let options = ["kMRMediaRemoteOptionPlaybackPosition": seconds]
            _ = sendCommand?(Command.seekToPosition.rawValue, options as CFDictionary)
        }
    }
}
