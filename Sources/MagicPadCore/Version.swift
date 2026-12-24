/// A version number such as 1.2 or v1.2.3.
public struct Version: Comparable, Sendable, CustomStringConvertible {
    private let parts: [Int]

    /// Nil for anything but numbers and dots, optionally after a "v".
    public init?(_ text: String) {
        let digits = text.hasPrefix("v") ? text.dropFirst() : text[...]
        let fields = digits.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { field in
            field.allSatisfy { ("0"..."9").contains($0) } ? Int(field) : nil
        }
        guard numbers.count == fields.count else { return nil }
        parts = numbers
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func < (a: Version, b: Version) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) where a[i] != b[i] { return a[i] < b[i] }
        return false
    }

    /// 1.2 and 1.2.0 are the same version.
    public static func == (a: Version, b: Version) -> Bool { !(a < b) && !(b < a) }

    private subscript(i: Int) -> Int { i < parts.count ? parts[i] : 0 }
}
