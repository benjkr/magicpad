import Foundation

/// Describes this Mac and its developer tools, for the report about an update that failed.
enum SystemInfo {
    /// Takes up to a few seconds, because it asks the developer tools.
    static func collect() async -> [(name: String, value: String)] {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: read()) }
        }
    }

    private static func read() -> [(name: String, value: String)] {
        let files = FileManager.default
        let system = ProcessInfo.processInfo
        let bytes = ByteCountFormatter()
        let free = (try? URL(fileURLWithPath: NSTemporaryDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity
        var facts = [
            ("macOS", system.operatingSystemVersionString),
            ("Mac", "\(sysctl("hw.model")), \(sysctl("machdep.cpu.brand_string"))"),
            ("Architecture", output("/usr/bin/uname", ["-m"])),
            ("Memory", bytes.string(fromByteCount: Int64(system.physicalMemory))),
            ("Free disk space", free.map { bytes.string(fromByteCount: Int64($0)) } ?? ""),
            ("MagicPad is in", Bundle.main.bundlePath),
        ]
        let tools = output("/usr/bin/xcode-select", ["-p"])
        // Without the tools, asking them for their version would open a window that offers to
        // install them.
        guard files.fileExists(atPath: tools) else { return facts + [("Developer tools", "none (\(tools))")] }
        let list = { (folder: String) in
            ((try? files.contentsOfDirectory(atPath: tools + folder)) ?? []).sorted().joined(separator: ", ")
        }
        facts += [
            ("Developer tools", tools),
            ("Command line tools package", output("/usr/sbin/pkgutil", ["--pkg-info=com.apple.pkg.CLTools_Executables"])),
            ("Xcode", Bundle(path: "/Applications/Xcode.app")?
                .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "not in Applications"),
            ("Swift", output("/usr/bin/xcrun", ["swiftc", "--version"])),
            ("SDK in use", output("/usr/bin/xcrun", ["--show-sdk-path"])
                + ", version " + output("/usr/bin/xcrun", ["--show-sdk-version"])),
            ("Installed SDKs", list("/SDKs")),
            ("Swift macro plugins", list("/usr/lib/swift/host/plugins")),
        ]
        return facts
    }

    private static func sysctl(_ name: String) -> String { output("/usr/sbin/sysctl", ["-n", name]) }

    /// What a program prints, also when it fails: that says something too.
    private static func output(_ program: String, _ arguments: [String]) -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return error.localizedDescription }
        // A broken tool must not keep the report waiting.
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if process.isRunning { process.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
