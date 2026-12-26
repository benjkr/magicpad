import Foundation

/// Knows whether something is playing, and how far it has come. A script answers that, see `HelperScript`.
/// Not safe to use from more than one thread at a time.
final class PlaybackState {
    struct Position: Equatable {
        /// Both in seconds.
        var elapsed: Double
        var duration: Double
        /// How fast it plays: 1 is normal, 0 is paused.
        var rate: Double
    }

    /// Answers every line it gets with one line, and with ? if it doesn't know. An empty line asks whether
    /// something is playing: 1 or 0. A p asks for the elapsed seconds, the duration and the speed.
    private static let script = """
        ObjC.import('Foundation');
        $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
        const known = $.NSClassFromString('MRNowPlayingRequest');
        const input = $.NSFileHandle.fileHandleWithStandardInput;
        const output = $.NSFileHandle.fileHandleWithStandardOutput;
        function position() {
            const info = known.localNowPlayingItem.nowPlayingInfo;
            const value = name => info.objectForKey('kMRMediaRemoteNowPlayingInfo' + name);
            const number = (name, other) => value(name).isNil() ? other : value(name).doubleValue;
            // Apps only say where they were at some moment, and how fast it went on from there.
            const rate = known.localIsPlaying ? number('PlaybackRate', 1) : 0;
            const since = value('Timestamp').isNil() ? 0 : -value('Timestamp').timeIntervalSinceNow;
            return [number('ElapsedTime', 0) + since * rate, number('Duration', 0), rate].join(' ');
        }
        while (true) {
            const question = input.availableData;
            if (question.length == 0) break;
            let answer = '?';
            try {
                if (question.length > 1) {
                    answer = position();
                } else {
                    const isPlaying = known.localIsPlaying;
                    // A number on Intel processors, true or false on Apple's.
                    if (isPlaying !== undefined) answer = isPlaying ? '1' : '0';
                }
            } catch (error) {}
            output.writeData($(answer + '\\n').dataUsingEncoding($.NSUTF8StringEncoding));
        }
        """

    private var helper: HelperScript?
    /// Whether it ever gave an answer. If not, trying again is no use.
    private var works = false

    func start() {
        helper = HelperScript(Self.script)
        works = isPlaying(timeout: 5000) != nil
        if works {
            // The first time takes the longest.
            _ = position()
        } else {
            stop()
        }
    }

    /// Gets a new script after the last one stopped answering.
    func restartIfNeeded() {
        if helper == nil, works { start() }
    }

    /// Whether something is playing, or nil if macOS doesn't tell. `timeout` is in milliseconds.
    func isPlaying(timeout: Int32 = 100) -> Bool? {
        switch ask("", timeout: timeout) {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    /// How far the song or video has come, or nil if there is none or it has no end, like live radio.
    func position() -> Position? {
        guard let answer = ask("p", timeout: 100) else { return nil }
        let numbers = answer.split(separator: " ").compactMap { Double($0) }
        guard numbers.count == 3, numbers.allSatisfy(\.isFinite), numbers[1] > 0 else { return nil }
        return Position(elapsed: min(max(numbers[0], 0), numbers[1]), duration: numbers[1], rate: numbers[2])
    }

    private func ask(_ question: String, timeout: Int32) -> String? {
        guard let helper else { return nil }
        let answer = helper.ask(question, timeout: timeout)
        if answer == nil { stop() }
        return answer
    }

    private func stop() {
        helper?.stop()
        helper = nil
    }
}
