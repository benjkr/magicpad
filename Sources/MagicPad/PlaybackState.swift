import Darwin
import Foundation

/// Knows whether something is playing, and how far it has come.
///
/// Since macOS 15.4 only Apple's own programs may ask MediaRemote that. `osascript` is one, so a small
/// script stays open in it and answers questions. An answer takes about a millisecond, while starting
/// the script takes a hundred. It does nothing in between, and ends by itself when MagicPad does.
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

    private struct Helper {
        let process: Process
        let questions: FileHandle
        let answers: FileHandle
    }

    private var helper: Helper?
    /// Whether it ever gave an answer. If not, trying again is no use.
    private var works = false

    func start() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", Self.script]
        process.qualityOfService = .userInteractive
        let questions = Pipe(), answers = Pipe()
        process.standardInput = questions
        process.standardOutput = answers
        process.standardError = FileHandle.nullDevice
        // Otherwise asking a script that has ended would end MagicPad too.
        _ = fcntl(questions.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return }
        helper = Helper(
            process: process, questions: questions.fileHandleForWriting,
            answers: answers.fileHandleForReading)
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
        switch ask("\n", timeout: timeout) {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    /// How far the song or video has come, or nil if there is none or it has no end, like live radio.
    func position() -> Position? {
        guard let answer = ask("p\n", timeout: 100) else { return nil }
        let numbers = answer.split(separator: " ").compactMap { Double($0) }
        guard numbers.count == 3, numbers.allSatisfy(\.isFinite), numbers[1] > 0 else { return nil }
        return Position(elapsed: min(max(numbers[0], 0), numbers[1]), duration: numbers[1], rate: numbers[2])
    }

    private func ask(_ question: String, timeout: Int32) -> String? {
        guard let helper else { return nil }
        var answer: [UInt8] = []
        if (try? helper.questions.write(contentsOf: Data(question.utf8))) != nil {
            var part = [UInt8](repeating: 0, count: 256)
            var waiting = pollfd(fd: helper.answers.fileDescriptor, events: Int16(POLLIN), revents: 0)
            // It writes every answer at once, so one that takes more than one turn is rare.
            while poll(&waiting, 1, timeout) == 1 {
                let count = read(waiting.fd, &part, part.count)
                guard count > 0 else { break }
                answer += part[..<count]
                if answer.last == UInt8(ascii: "\n") { return String(decoding: answer.dropLast(), as: UTF8.self) }
            }
        }
        // A late answer would be taken for the next one.
        stop()
        return nil
    }

    private func stop() {
        helper?.process.terminate()
        helper = nil
    }
}
