import Darwin
import Foundation

/// A small script that answers questions about what is playing.
///
/// Since macOS 15.4 only Apple's own programs may ask MediaRemote that. `osascript` is one, so the script stays open
/// in it. An answer takes about a millisecond, while starting the script takes a hundred. It does nothing in
/// between, and ends by itself when MagicPad does. Not safe to use from more than one thread at a time.
final class HelperScript {
    private let process = Process()
    private let questions: FileHandle
    private let answers: FileHandle

    /// Nil if it can't start. The script has to answer every line it gets.
    init?(_ script: String) {
        let questions = Pipe(), answers = Pipe()
        self.questions = questions.fileHandleForWriting
        self.answers = answers.fileHandleForReading
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", script]
        process.qualityOfService = .userInteractive
        process.standardInput = questions
        process.standardOutput = answers
        process.standardError = FileHandle.nullDevice
        // Otherwise asking a script that has ended would end MagicPad too.
        _ = fcntl(self.questions.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return nil }
    }

    /// The answer, which is one line. Nil if there is none within `timeout` milliseconds. Then the script is of no use
    /// any more, because a late answer would be taken for the next one.
    func ask(_ question: String, timeout: Int32) -> String? {
        let answer = read(after: question, timeout: timeout) { $0.last == UInt8(ascii: "\n") }
        return answer.map { String(decoding: $0.dropLast(), as: UTF8.self) }
    }

    /// The same for an answer that says on its first line how many bytes follow. Empty if there are none.
    func askForData(_ question: String, timeout: Int32) -> Data? {
        /// Where they start and how many there are.
        func contents(of answer: [UInt8]) -> (start: Int, count: Int)? {
            guard let end = answer.firstIndex(of: UInt8(ascii: "\n")),
                  let count = Int(String(decoding: answer[..<end], as: UTF8.self)) else { return nil }
            return (end + 1, count)
        }
        let answer = read(after: question, timeout: timeout) { answer in
            contents(of: answer).map { answer.count >= $0.start + $0.count } ?? false
        }
        guard let answer, let (start, count) = contents(of: answer) else { return nil }
        return Data(answer[start..<start + count])
    }

    private func read(after question: String, timeout: Int32, until isDone: ([UInt8]) -> Bool) -> [UInt8]? {
        guard (try? questions.write(contentsOf: Data((question + "\n").utf8))) != nil else { return nil }
        var answer: [UInt8] = [], part = [UInt8](repeating: 0, count: 65536)
        var waiting = pollfd(fd: answers.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while poll(&waiting, 1, timeout) == 1 {
            let count = Darwin.read(waiting.fd, &part, part.count)
            guard count > 0 else { break }
            answer += part[..<count]
            if isDone(answer) { return answer }
        }
        return nil
    }

    func stop() { process.terminate() }
}
