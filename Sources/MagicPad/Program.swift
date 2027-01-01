import Darwin
import Foundation
import Security

/// Another program that MagicPad starts. Nothing may be started in any other way.
///
/// For macOS, what an app starts normally counts as that app, and may do everything the user has allowed it. Someone who changes or
/// replaces a file that MagicPad starts could then look at the screen and control other apps. `Process` can't change that, but a
/// private function can: then the program is on its own. Without that function, nothing is started at all.
final class Program: @unchecked Sendable {
    enum Failure: Error {
        case notStarted
        /// It isn't signed by the one who should have made it.
        case otherSignature
    }

    private typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
    private static let disclaim: Disclaim? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim")
        .map { unsafeBitCast($0, to: Disclaim.self) }

    private let id: pid_t
    /// Its number only belongs to it until `waitpid`, so it can't be stopped after that.
    private let lock = NSLock()
    private var isThere = true

    /// Starts it. What it isn't given here goes nowhere. With `rule`, a requirement as `codesign` knows them, it only runs if its signature fits.
    /// Call `wait` once, or it stays in the list of processes until MagicPad quits.
    init(
        _ path: String, _ words: [String] = [], input: FileHandle? = nil, output: FileHandle? = nil, errors: FileHandle? = nil,
        rule: String? = nil
    ) throws {
        var settings: posix_spawnattr_t?, files: posix_spawn_file_actions_t?
        guard let disclaim = Self.disclaim, posix_spawnattr_init(&settings) == 0 else { throw Failure.notStarted }
        defer { posix_spawnattr_destroy(&settings) }
        guard posix_spawn_file_actions_init(&files) == 0 else { throw Failure.notStarted }
        defer { posix_spawn_file_actions_destroy(&files) }

        // It gets nothing else that MagicPad has open, and a group of its own, because macOS ends the group of an app that quits. The
        // installer has to go on then.
        var flags = POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        if rule != nil { flags |= POSIX_SPAWN_START_SUSPENDED }
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all)
        sigemptyset(&none)
        guard disclaim(&settings, 1) == 0, posix_spawnattr_setflags(&settings, Int16(flags)) == 0,
              posix_spawnattr_setpgroup(&settings, 0) == 0, posix_spawnattr_setsigdefault(&settings, &all) == 0,
              posix_spawnattr_setsigmask(&settings, &none) == 0
        else { throw Failure.notStarted }

        for (handle, number, way) in [(input, STDIN_FILENO, O_RDONLY), (output, STDOUT_FILENO, O_WRONLY), (errors, STDERR_FILENO, O_WRONLY)] {
            let status = handle.map { posix_spawn_file_actions_adddup2(&files, $0.fileDescriptor, number) }
                ?? posix_spawn_file_actions_addopen(&files, number, "/dev/null", way, 0)
            guard status == 0 else { throw Failure.notStarted }
        }

        var arguments = ([path] + words).map { strdup($0) } + [nil]
        var surroundings = Self.surroundings.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (arguments + surroundings).forEach { free($0) } }
        var id: pid_t = 0
        guard posix_spawn(&id, path, &files, &settings, &arguments, &surroundings) == 0 else { throw Failure.notStarted }
        self.id = id
        guard let rule else { return }
        // It has not done anything yet. This looks at the program that is in memory, so nobody can exchange the file in between.
        guard Self.fits(id, rule) else {
            stop()
            _ = wait()
            throw Failure.otherSignature
        }
        kill(id, SIGCONT)
    }

    /// Not what MagicPad was started with: that decides which programs a script finds, and what they load.
    private static let surroundings: [String: String] = [
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(), "USER": NSUserName(),
        "LOGNAME": NSUserName(), "LANG": "en_US.UTF-8",
    ]

    private static func fits(_ id: pid_t, _ rule: String) -> Bool {
        var code: SecCode?, requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: id] as CFDictionary, [], &code) == errSecSuccess, let code
        else { return false }
        // The first says who made the program that is in memory. The second reads the whole file, and so finds a change that macOS would only
        // find once it gets there.
        var file: SecStaticCode?
        guard SecCodeCheckValidity(code, [], requirement) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file else { return false }
        return SecStaticCodeCheckValidity(file, [], requirement) == errSecSuccess
    }

    /// Waits until it is done. True if it says that all went well.
    @discardableResult
    func wait() -> Bool {
        var info = siginfo_t()
        while waitid(P_PID, id_t(id), &info, WEXITED | WNOWAIT) != 0, errno == EINTR {}
        return lock.withLock {
            guard isThere else { return false }
            isThere = false
            var status: Int32 = 0
            while waitpid(id, &status, 0) != id { if errno != EINTR { return false } }
            return status == 0
        }
    }

    func stop() { lock.withLock { if isThere { kill(id, SIGKILL) } } }

    /// Like pressing Control-C: asks it to finish what it does.
    func finish() { lock.withLock { if isThere { kill(id, SIGINT) } } }

    /// What it prints, or nil if it fails, takes longer than `limit` seconds or prints more than `most` bytes. Waits for it.
    static func output(of path: String, _ words: [String], limit: Double, most: Int = 2_000_000, rule: String? = nil) throws -> Data? {
        let answers = Pipe()
        let program = try Program(path, words, output: answers.fileHandleForWriting, rule: rule)
        // Otherwise reading would never end.
        try? answers.fileHandleForWriting.close()
        let stop = DispatchWorkItem { program.stop() }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: stop)
        var answer = Data()
        while let part = try? answers.fileHandleForReading.read(upToCount: 65536), !part.isEmpty {
            answer += part
            if answer.count > most { program.stop() }
        }
        let isFine = program.wait()
        stop.cancel()
        return isFine && answer.count <= most ? answer : nil
    }
}
