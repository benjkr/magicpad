import CoreFoundation
import Darwin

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

    /// Returns false if macOS did not take the command.
    @discardableResult
    static func togglePlayPause() -> Bool {
        sendCommand?(togglePlayPauseCommand, nil) ?? false
    }
}
