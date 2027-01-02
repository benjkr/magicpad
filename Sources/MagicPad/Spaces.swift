import Foundation

/// The spaces of the user. Private, and without these functions, MagicPad only knows the windows in the one that is shown.
enum Spaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias OfWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias OfScreens = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static let connection = function("SLSMainConnectionID", Connection.self)
    private static let ofWindows = function("SLSCopySpacesForWindows", OfWindows.self)
    private static let ofScreens = function("SLSCopyManagedDisplaySpaces", OfScreens.self)
    private static let all: Int32 = 7

    /// Those that at least one of the windows is in. Nil if macOS doesn't tell.
    static func of(_ windows: [UInt32]) -> [UInt64]? {
        guard let connection, let ofWindows else { return nil }
        let found = ofWindows(connection(), all, windows as CFArray)?.takeRetainedValue() as? [NSNumber]
        return (found ?? []).map(\.uint64Value)
    }

    /// The one on each screen. Nil if macOS doesn't tell.
    static var shown: Set<UInt64>? {
        guard let connection, let screens = ofScreens?(connection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        let ids = screens.compactMap { (($0["Current Space"] as? [String: Any])?["id64"] as? NSNumber)?.uint64Value }
        return ids.isEmpty ? nil : Set(ids)
    }

    private static func function<Function>(_ name: String, _ type: Function.Type) -> Function? {
        guard let library, let address = dlsym(library, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }
}
