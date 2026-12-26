import Darwin
import Foundation

/// Runs a program of another app.
///
/// For macOS, what an app starts normally counts as that app, and may do everything the user has allowed it. So any app that says it is
/// Spotify could look at the screen and control other apps through MagicPad. `Process` can't change that, but a private function
/// can: then the program is on its own. Without that function, it isn't started at all.
enum ForeignProgram {
    private typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
    private static let disclaim: Disclaim? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim")
        .map { unsafeBitCast($0, to: Disclaim.self) }

    /// What it prints, or nil if it fails or takes longer than `limit` seconds. Waits for it.
    static func output(of program: URL, _ words: [String], limit: Double) -> Data? {
        var settings: posix_spawnattr_t?, files: posix_spawn_file_actions_t?
        guard let disclaim, posix_spawnattr_init(&settings) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&settings) }
        guard posix_spawn_file_actions_init(&files) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&files) }
        // It gets nothing else that MagicPad has open.
        guard disclaim(&settings, 1) == 0, posix_spawnattr_setflags(&settings, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0
        else { return nil }
        let answers = Pipe()
        posix_spawn_file_actions_addopen(&files, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&files, answers.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        posix_spawn_file_actions_addopen(&files, STDERR_FILENO, "/dev/null", O_WRONLY, 0)

        var arguments = ([program.path] + words).map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        var id: pid_t = 0
        guard posix_spawn(&id, program.path, &files, &settings, &arguments, environ) == 0 else { return nil }
        // Otherwise reading would never end.
        try? answers.fileHandleForWriting.close()

        // Its number only belongs to it until `waitpid`, so it can't be stopped after that.
        let lock = NSLock()
        var isRunning = true
        let stop = DispatchWorkItem { [id] in lock.withLock { if isRunning { kill(id, SIGKILL) } } }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: stop)
        let answer = answers.fileHandleForReading.readDataToEndOfFile()
        var info = siginfo_t()
        while waitid(P_PID, id_t(id), &info, WEXITED | WNOWAIT) != 0, errno == EINTR {}
        stop.cancel()
        var status: Int32 = 0
        lock.withLock {
            isRunning = false
            while waitpid(id, &status, 0) != id, errno == EINTR {}
        }
        return status == 0 ? answer : nil
    }
}
