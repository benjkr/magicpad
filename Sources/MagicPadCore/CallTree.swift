import Foundation

/// What Apple's `sample` found out: which functions a program was in, looked at many times a second.
///
/// It prints thousands of lines, most of them about threads that only wait. This leaves those out, so that what is left can be pasted.
public struct CallTree: Sendable {
    public struct Node: Sendable, Equatable {
        public var name: String
        /// The program or framework it belongs to.
        public var module: String
        /// How many times it was seen while it, or something it called, did something.
        public var count: Int
        public var children: [Node] = []

        /// Without what it called.
        var own: Int { count - children.reduce(0) { $0 + $1.count } }
    }

    /// One for each thread that did something, the busiest first.
    public private(set) var threads: [Node] = []
    /// How many times it looked.
    public private(set) var looks = 0

    public init(_ text: String) {
        var open: [(column: Int, node: Node)] = []
        func close(to column: Int) {
            while let last = open.last, last.column >= column {
                open.removeLast()
                if open.isEmpty { threads.append(last.node) } else { open[open.count - 1].node.children.append(last.node) }
            }
        }
        var isInside = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard isInside else {
                isInside = line.hasPrefix("Call graph:")
                continue
            }
            guard let (column, node) = Self.parse(line) else {
                if line.first?.isWhitespace == false { break }
                continue
            }
            close(to: column)
            open.append((column, node))
        }
        close(to: 0)
        looks = threads.map(\.count).max() ?? 0
        threads = threads.compactMap { thread in
            Self.busy(thread, isIdle: false).flatMap { Self.isAsleep($0, thread.count) ? nil : $0 }
        }.sorted { $0.count > $1.count }
    }

    /// Like `    + ! 421 start  (in dyld) + 3240  [0x7ff803a721d8]`.
    private static func parse(_ line: Substring) -> (column: Int, node: Node)? {
        let start = line.drop { " +!:|".contains($0) }, digits = start.prefix { $0.isASCII && $0.isNumber }
        guard let count = Int(digits), start.dropFirst(digits.count).first == " " else { return nil }
        var name = start.dropFirst(digits.count + 1), module = ""
        if let place = name.range(of: "  (in ") {
            module = String(name[place.upperBound...].prefix { $0 != ")" })
            name = name[..<place.lowerBound]
        }
        var words = name.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        // Some names in C++ are several lines long.
        if words.count > 120 { words = words.prefix(120) + "…" }
        return (line.distance(from: line.startIndex, to: start.startIndex), Node(name: words, module: module, count: count))
    }

    /// Where a thread is while it has nothing to do.
    private static let waiting: Set<String> = [
        "__workq_kernreturn", "__psynch_cvwait", "kevent", "kevent_id", "kevent_qos", "semaphore_wait_trap", "semaphore_timedwait_trap",
        "__semwait_signal", "__select", "poll", "__poll_nocancel", "read", "__read_nocancel", "__waitid", "__wait4", "__ulock_wait", "__ulock_wait2",
    ]
    private static let asking: Set<String> = ["mach_msg2_trap", "mach_msg_trap"]
    /// A message that is waited for in here is the next thing to do. Anywhere else, it is an answer, and that holds the thread up.
    private static let resting: Set<String> = ["__CFRunLoopServiceMachPort", "mach_msg_server", "mach_msg_server_once"]

    /// Whether a thread waited for the same message the whole time. Then nobody will ever answer, it is its next thing to do.
    private static func isAsleep(_ node: Node, _ count: Int) -> Bool {
        if asking.contains(node.name) { return node.count == count }
        return node.children.count == 1 && isAsleep(node.children[0], count)
    }

    /// Without the times when it only waited. Nil if nothing is left.
    private static func busy(_ node: Node, isIdle: Bool) -> Node? {
        if waiting.contains(node.name) || isIdle && asking.contains(node.name) { return nil }
        let isIdle = isIdle || resting.contains(node.name)
        var new = node
        new.children = node.children.compactMap { busy($0, isIdle: isIdle) }.sorted { $0.count > $1.count }
        new.count = node.own + new.children.reduce(0) { $0 + $1.count }
        return new.count > 0 ? new : nil
    }

    /// The functions that did most themselves, in all threads together.
    public func hottest(_ most: Int) -> [Node] {
        var found: [String: Node] = [:]
        func visit(_ node: Node) {
            if node.own > 0, !node.module.isEmpty {
                found[node.name + "\n" + node.module, default: Node(name: node.name, module: node.module, count: 0)].count += node.own
            }
            node.children.forEach(visit)
        }
        threads.forEach(visit)
        return Array(found.values.sorted { ($1.count, $0.name) < ($0.count, $1.name) }.prefix(most))
    }

    /// The tree with no more than so many lines. What was seen least is left out first, and so are functions that only call another one,
    /// unless they are in `own`, the program itself, and those whose names nobody knows.
    public func lines(_ most: Int, own: String) -> [String] {
        var least = 1
        while true {
            var lines: [String] = []
            func visit(_ node: Node, _ depth: Int) {
                guard node.count >= least else { return }
                let isPassing = depth > 0 && node.module != own && (node.name == "???" || node.children.count == 1 && node.own == 0)
                if !isPassing {
                    lines.append(String(repeating: "  ", count: depth) + "\(node.count) \(node.name)" + (node.module.isEmpty ? "" : " (\(node.module))"))
                }
                for child in node.children { visit(child, isPassing ? depth : depth + 1) }
            }
            for thread in threads { visit(thread, 0) }
            if lines.count <= most { return lines }
            least += max(1, least / 2)
        }
    }
}
