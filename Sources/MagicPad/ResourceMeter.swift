import Darwin
import Foundation
import IOKit
import MagicPadCore

/// Reads what MagicPad and WindowServer use. None of this needs a permission. What macOS doesn't tell stays nil.
///
/// Only use it from one queue. Its own work is left out.
final class ResourceMeter: @unchecked Sendable {
    /// What `read` found last, because macOS only counts up.
    private struct Counts {
        var time = 0.0, mainThread = 0.0, all = 0.0, own = 0.0
        var wakeups: UInt64 = 0
        /// Of the graphics processor, for each connection to it, in nanoseconds.
        var gpu: [UInt64: (owner: pid_t, time: UInt64)] = [:]
        /// Of the processor, in seconds.
        var programs: [pid_t: Double] = [:]
    }

    private let id = getpid()
    private let mainThread: mach_port_t
    private var last = Counts()
    private var ownTime = 0.0
    private var windowServer: pid_t?
    private let power = PowerMeter()
    /// How busy the graphics processor said it was, each time, in percent.
    private(set) var deviceLoads: [Int] = []

    /// `mainThread` is `mach_thread_self()` from there.
    init(mainThread: mach_port_t) { self.mainThread = mainThread }

    /// What was used since the last time.
    func read() -> ResourceUse {
        let began = Self.threadTime
        var new = Counts()
        new.gpu = readGPU()
        new.time = ProcessInfo.processInfo.systemUptime
        new.mainThread = readMainThread()
        new.all = readAll()
        new.wakeups = readWakeups()
        let (gpuEnergy, cpuEnergy) = power?.read() ?? (nil, nil)
        new.programs = readPrograms()
        new.own = ownTime
        ownTime += Self.threadTime - began

        var use = ResourceUse()
        use.length = new.time - last.time
        use.mainThread = max(0, new.mainThread - last.mainThread)
        use.others = max(0, new.all - last.all - use.mainThread - (new.own - last.own))
        use.wakeups = Int(new.wakeups &- last.wakeups)
        use.gpuEnergy = gpuEnergy
        use.cpuEnergy = cpuEnergy
        for (program, time) in new.programs {
            guard let old = last.programs[program] else { continue }
            if program == windowServer { use.windowServer = max(0, time - old) } else { use.helpers += max(0, time - old) }
        }
        if !new.gpu.isEmpty {
            (use.ownGPU, use.windowServerGPU, use.otherGPU) = (0, 0, 0)
            let own = Set(new.programs.keys).subtracting([windowServer].compactMap { $0 }).union([id])
            for (connection, (owner, time)) in new.gpu {
                let old = last.gpu[connection]?.time ?? 0
                guard time > old else { continue }
                let seconds = Double(time - old) / 1e9
                if owner == windowServer { use.windowServerGPU! += seconds } else if own.contains(owner) { use.ownGPU! += seconds } else { use.otherGPU! += seconds }
            }
        }
        last = new
        return use
    }

    /// In bytes, now and at most.
    static var memory: (now: UInt64, most: UInt64) {
        let info = usage
        return (info.ri_phys_footprint, info.ri_lifetime_max_phys_footprint)
    }

    private static var threadTime: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    private static var usage: rusage_info_v4 {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return info
    }

    private func readWakeups() -> UInt64 {
        let info = Self.usage
        return info.ri_pkg_idle_wkups + info.ri_interrupt_wkups
    }

    private func readAll() -> Double {
        var all = rusage()
        getrusage(RUSAGE_SELF, &all)
        return [all.ru_utime, all.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 }
    }

    private func readMainThread() -> Double {
        var info = thread_basic_info(), count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(mainThread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard status == KERN_SUCCESS else { return 0 }
        return [info.user_time, info.system_time].reduce(0) { $0 + Double($1.seconds) + Double($1.microseconds) / 1e6 }
    }

    /// WindowServer, and the programs that MagicPad keeps open. Only `ps` may look at WindowServer, which belongs to another user.
    private func readPrograms() -> [pid_t: Double] {
        var ids = [pid_t](repeating: 0, count: 64)
        _ = proc_listchildpids(id, &ids, Int32(ids.count * MemoryLayout<pid_t>.size))
        ids = ids.filter { $0 > 0 && !Self.isForRecording($0) } + [windowServer].compactMap { $0 }
        guard !ids.isEmpty,
              let answer = try? Program.output(of: "/bin/ps", ["-o", "pid=,time=", "-p", ids.map(String.init).joined(separator: ",")], limit: 2)
        else { return [:] }
        var times: [pid_t: Double] = [:]
        for line in String(decoding: answer, as: UTF8.self).split(separator: "\n") {
            let words = line.split(separator: " ")
            guard words.count == 2, let id = pid_t(words[0]) else { continue }
            // Like 2:36.52, with hours in front if there are any.
            times[id] = words[1].split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
        }
        return times
    }

    private static func isForRecording(_ id: pid_t) -> Bool {
        var name = [CChar](repeating: 0, count: 64)
        proc_name(id, &name, UInt32(name.count))
        return ["sample", "ps"].contains(String(cString: name))
    }

    /// macOS lists every connection to the graphics processor, with the process it belongs to and the time it has used.
    private func readGPU() -> [UInt64: (owner: pid_t, time: UInt64)] {
        var found: [UInt64: (owner: pid_t, time: UInt64)] = [:]
        Self.each(of: { IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), $0) }) { processor in
            if let load = (Self.property("PerformanceStatistics", of: processor) as? [String: Any])?["Device Utilization %"] as? Int { deviceLoads.append(load) }
            Self.each(of: { IORegistryEntryGetChildIterator(processor, kIOServicePlane, $0) }) { connection in
                // Like "pid 192, WindowServer".
                guard let owner = Self.property("IOUserClientCreator", of: connection) as? String, let uses = Self.property("AppUsage", of: connection) as? [[String: Any]],
                      let id = pid_t(owner.dropFirst(4).prefix { $0.isNumber }) else { return }
                if owner.hasSuffix(", WindowServer") { windowServer = id }
                var number: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(connection, &number)
                found[number] = (id, uses.reduce(0) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) })
            }
        }
        return found
    }

    private static func each(of list: (UnsafeMutablePointer<io_iterator_t>) -> kern_return_t, _ action: (io_registry_entry_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard list(&iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            action(entry)
            IOObjectRelease(entry)
        }
    }

    private static func property(_ name: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

/// The energy that the processors have used, from Apple's private IOReport. Only Macs with Apple silicon tell it.
private final class PowerMeter {
    private typealias Find = @convention(c) (CFString, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias Subscribe = @convention(c) (
        UnsafeMutableRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, UnsafeRawPointer?
    ) -> UnsafeMutableRawPointer?
    private typealias Sample = @convention(c) (UnsafeMutableRawPointer, CFMutableDictionary, UnsafeRawPointer?) -> Unmanaged<CFDictionary>?
    private typealias Compare = @convention(c) (CFDictionary, CFDictionary, UnsafeRawPointer?) -> Unmanaged<CFDictionary>?
    private typealias Text = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias Number = @convention(c) (CFDictionary, Int32) -> Int64

    private let sample: Sample, compare: Compare, name: Text, unit: Text, number: Number
    private let subscription: UnsafeMutableRawPointer
    private let channels: CFMutableDictionary
    private var last: CFDictionary?

    init?() {
        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func function<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let find = function("IOReportCopyChannelsInGroup", Find.self), let subscribe = function("IOReportCreateSubscription", Subscribe.self),
              let sample = function("IOReportCreateSamples", Sample.self), let compare = function("IOReportCreateSamplesDelta", Compare.self),
              let name = function("IOReportChannelGetChannelName", Text.self), let unit = function("IOReportChannelGetUnitLabel", Text.self),
              let number = function("IOReportSimpleGetIntegerValue", Number.self),
              let found = find("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let channels = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, CFDictionaryGetCount(found), found)
        else { return nil }
        // It belongs to the subscription, which stays for as long as MagicPad runs.
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = subscribe(nil, channels, &subscribed, 0, nil) else { return nil }
        (self.sample, self.compare, self.name, self.unit, self.number) = (sample, compare, name, unit, number)
        (self.subscription, self.channels) = (subscription, channels)
    }

    /// In joules, since the last time.
    func read() -> (gpu: Double?, cpu: Double?) {
        guard let new = sample(subscription, channels, nil)?.takeRetainedValue() else { return (nil, nil) }
        defer { last = new }
        guard let last, let change = compare(last, new, nil)?.takeRetainedValue() as? [String: Any],
              let all = change["IOReportChannels"] as? [CFDictionary] else { return (nil, nil) }
        var gpu: Double?, cpu: Double?
        for channel in all {
            guard let name = name(channel)?.takeUnretainedValue() as String?, name.hasSuffix("GPU Energy") || name.hasSuffix("CPU Energy"),
                  let unit = unit(channel)?.takeUnretainedValue() as String?,
                  let size = ["mJ": 1e-3, "uJ": 1e-6, "nJ": 1e-9][unit.trimmingCharacters(in: .whitespaces)] else { continue }
            let energy = Double(number(channel, 0)) * size
            if name.hasSuffix("GPU Energy") { gpu = (gpu ?? 0) + energy } else { cpu = (cpu ?? 0) + energy }
        }
        return (gpu, cpu)
    }
}
