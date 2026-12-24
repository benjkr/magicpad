import Darwin
import Foundation

/// Knows whether something is playing.
///
/// Since macOS 15.4 only Apple's own programs may ask MediaRemote that. `osascript` is one, so a small
/// script stays open in it and answers questions. An answer takes about a millisecond, while starting
/// the script takes a hundred. It does nothing in between, and ends by itself when MagicPad does.
/// Not safe to use from more than one thread at a time.
final class PlaybackState {
    /// Answers every line it gets with 1 (playing), 0 (not playing) or ? (this macOS can't tell).
    private static let script = """
        ObjC.import('Foundation');
        $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
        const known = $.NSClassFromString('MRNowPlayingRequest');
        const input = $.NSFileHandle.fileHandleWithStandardInput;
        const output = $.NSFileHandle.fileHandleWithStandardOutput;
        while (input.availableData.length > 0) {
            let answer = '?';
            try {
                const isPlaying = known.localIsPlaying;
                // A number on Intel processors, true or false on Apple's.
                if (isPlaying !== undefined) answer = isPlaying ? '1' : '0';
            } catch (error) {}
            output.writeData($(answer).dataUsingEncoding($.NSUTF8StringEncoding));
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
        if !works { stop() }
    }

    /// Gets a new script after the last one stopped answering.
    func restartIfNeeded() {
        if helper == nil, works { start() }
    }

    /// Whether something is playing, or nil if macOS doesn't tell. `timeout` is in milliseconds.
    func isPlaying(timeout: Int32 = 100) -> Bool? {
        guard let helper else { return nil }
        var answer: UInt8 = 0
        var waiting = pollfd(fd: helper.answers.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard (try? helper.questions.write(contentsOf: Data("\n".utf8))) != nil,
            poll(&waiting, 1, timeout) == 1, read(waiting.fd, &answer, 1) == 1
        else {
            // A late answer would be taken for the next one.
            stop()
            return nil
        }
        switch answer {
        case UInt8(ascii: "1"): return true
        case UInt8(ascii: "0"): return false
        default: return nil
        }
    }

    private func stop() {
        helper?.process.terminate()
        helper = nil
    }
}
