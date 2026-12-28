import Darwin
import Foundation

/// A small program that answers questions, and stays open for that. It does nothing in between, and ends by itself when MagicPad does.
/// Not safe to use from more than one thread at a time.
final class Helper {
    private let program: Program
    private let questions: FileHandle
    private let answers: FileHandle

    /// Nil if it can't start. It has to answer everything it gets.
    init?(_ path: String, _ words: [String] = []) {
        let questions = Pipe(), answers = Pipe()
        self.questions = questions.fileHandleForWriting
        self.answers = answers.fileHandleForReading
        // Otherwise asking one that has ended would end MagicPad too, and one that hangs would keep MagicPad waiting.
        _ = fcntl(self.questions.fileDescriptor, F_SETNOSIGPIPE, 1)
        _ = fcntl(self.questions.fileDescriptor, F_SETFL, O_NONBLOCK)
        guard let program = try? Program(path, words, input: questions.fileHandleForReading, output: answers.fileHandleForWriting)
        else { return nil }
        self.program = program
        try? questions.fileHandleForReading.close()
        try? answers.fileHandleForWriting.close()
    }

    /// Runs a script.
    ///
    /// Since macOS 15.4 only Apple's own programs may ask MediaRemote what is playing. `osascript` is one, so the script stays open
    /// in it. An answer takes about a millisecond, while starting the script takes a hundred.
    convenience init?(script: String) { self.init("/usr/bin/osascript", ["-l", "JavaScript", "-e", script]) }

    deinit { stop() }

    /// The answer, which is one line. Nil if there is none within `timeout` milliseconds. Then the helper is of no use
    /// any more, because a late answer would be taken for the next one.
    func ask(_ question: String, timeout: Int32) -> String? {
        let answer = read(after: Data((question + "\n").utf8), timeout: timeout, most: 1_000_000) { $0.last == UInt8(ascii: "\n") }
        return answer.map { String(decoding: $0.dropLast(), as: UTF8.self) }
    }

    /// The same for an answer that says on its first line how many bytes follow. Empty if there are none.
    func askForData(_ question: String, timeout: Int32) -> Data? { askForData(Data((question + "\n").utf8), timeout: timeout) }

    func askForData(_ question: Data, timeout: Int32, most: Int = 30_000_000) -> Data? {
        /// Where they start and how many there are.
        func contents(of answer: [UInt8]) -> (start: Int, count: Int)? {
            guard let end = answer.prefix(20).firstIndex(of: UInt8(ascii: "\n")),
                  let count = Int(String(decoding: answer[..<end], as: UTF8.self)), (0...most).contains(count) else { return nil }
            return (end + 1, count)
        }
        let answer = read(after: question, timeout: timeout, most: most + 20) { answer in
            contents(of: answer).map { answer.count >= $0.start + $0.count } ?? false
        }
        guard let answer, let (start, count) = contents(of: answer) else { return nil }
        return Data(answer[start..<start + count])
    }

    private func read(after question: Data, timeout: Int32, most: Int, until isDone: ([UInt8]) -> Bool) -> [UInt8]? {
        guard send(question, timeout: timeout) else { return nil }
        var answer: [UInt8] = [], part = [UInt8](repeating: 0, count: 65536)
        var waiting = pollfd(fd: answers.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while answer.count <= most, poll(&waiting, 1, timeout) == 1 {
            let count = Darwin.read(waiting.fd, &part, part.count)
            guard count > 0 else { break }
            answer += part[..<count]
            if isDone(answer) { return answer }
        }
        return nil
    }

    private func send(_ question: Data, timeout: Int32) -> Bool {
        question.withUnsafeBytes { bytes in
            var place = 0
            var waiting = pollfd(fd: questions.fileDescriptor, events: Int16(POLLOUT), revents: 0)
            while place < bytes.count {
                guard poll(&waiting, 1, timeout) == 1 else { return false }
                let count = write(waiting.fd, bytes.baseAddress! + place, bytes.count - place)
                if count > 0 { place += count } else if errno != EAGAIN, errno != EINTR { return false }
            }
            return true
        }
    }

    private var hasStopped = false
    func stop() {
        guard !hasStopped else { return }
        hasStopped = true
        program.stop()
        DispatchQueue.global().async { [program] in program.wait() }
    }
}
