/// A key that turns the trackpad into controls while it is held. Only keys that do nothing by themselves are here, in their order
/// on a MacBook, and none that is used to write: with Shift, every capital letter could change something.
public enum TriggerKey: String, CaseIterable, Sendable {
    /// These names are saved, so never change them.
    case function, control, leftOption, leftCommand, rightCommand, rightOption

    public static let standard: Set<TriggerKey> = [.leftOption, .rightOption]

    /// What is written on it.
    public var word: String {
        switch self {
        case .function: return "fn"
        case .control: return "control"
        case .leftOption, .rightOption: return "option"
        case .leftCommand, .rightCommand: return "command"
        }
    }

    /// Whether it is to the left of the space bar.
    public var isLeft: Bool { self != .rightCommand && self != .rightOption }

    public var title: String {
        switch self {
        case .function: return "Fn"
        case .control: return "Control"
        case .leftOption: return "Left Option"
        case .leftCommand: return "Left Command"
        case .rightCommand: return "Right Command"
        case .rightOption: return "Right Option"
        }
    }

    /// The same without the side.
    private var kind: String { title.split(separator: " ").last.map(String.init) ?? title }

    /// What to hold, for a sentence that starts with "Hold".
    public static func name(of keys: Set<TriggerKey>) -> String {
        let keys = allCases.filter(keys.contains)
        if keys.count == 1 { return keys[0].title }
        var kinds: [String] = []
        for key in keys where !kinds.contains(key.kind) { kinds.append(key.kind) }
        return kinds.count > 2 ? "a Key" : kinds.joined(separator: " or ")
    }

    /// Turns a key on or off. Nil if it is the last one, because nothing would work without any.
    public static func turn(_ key: TriggerKey, in keys: Set<TriggerKey>) -> Set<TriggerKey>? {
        let new = keys.symmetricDifference([key])
        return new.isEmpty ? nil : new
    }

    /// What was saved. Names from a newer version don't count.
    public static func load(_ names: [String]?) -> Set<TriggerKey> {
        let keys = Set((names ?? []).compactMap(TriggerKey.init))
        return keys.isEmpty ? standard : keys
    }

    public static func save(_ keys: Set<TriggerKey>) -> [String] { allCases.filter(keys.contains).map(\.rawValue) }
}
