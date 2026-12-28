import Foundation

/// Describes this Mac, for the report about an update that failed.
enum SystemInfo {
    static func collect() async -> [(name: String, value: String)] {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: read()) }
        }
    }

    private static func read() -> [(name: String, value: String)] {
        let system = ProcessInfo.processInfo
        let bytes = ByteCountFormatter()
        let free = (try? URL(fileURLWithPath: NSTemporaryDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity
        return [
            ("macOS", system.operatingSystemVersionString),
            ("Mac", "\(sysctl("hw.model")), \(sysctl("machdep.cpu.brand_string"))"),
            ("Architecture", sysctl("hw.machine")),
            ("Memory", bytes.string(fromByteCount: Int64(system.physicalMemory))),
            ("Free disk space", free.map { bytes.string(fromByteCount: Int64($0)) } ?? ""),
            ("MagicPad is in", Bundle.main.bundlePath),
        ]
    }

    private static func sysctl(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var text = [CChar](repeating: 0, count: size + 1)
        return sysctlbyname(name, &text, &size, nil, 0) == 0 ? String(cString: text) : ""
    }
}
