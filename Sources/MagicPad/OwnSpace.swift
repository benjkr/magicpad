import AppKit

/// A space of MagicPad's own, which is always shown on top of the one the user is in.
///
/// macOS can put a window in every space by itself, but on some Macs it leaves out apps that were already in
/// full screen when MagicPad started. There is no public API for a space like this. If the private one
/// is missing, only what macOS does by itself is left.
@MainActor
enum OwnSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, CFArray, CFArray) -> Int32

    /// Above the user's spaces, and below the ones that ask for a password (200) or lock the screen (300).
    private static let level: Int32 = 100
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static let add = symbol("SLSAddWindowsToSpaces", Add.self)
    private static let space: (connection: Int32, id: UInt64)? = {
        guard let connect = symbol("SLSMainConnectionID", Connection.self),
              let create = symbol("SLSSpaceCreate", Create.self),
              let setLevel = symbol("SLSSpaceSetAbsoluteLevel", SetLevel.self),
              let show = symbol("SLSShowSpaces", Show.self)
        else { return nil }
        let connection = connect()
        // The 1 says that it isn't a desktop with icons.
        let id = create(connection, 1, nil)
        guard id != 0 else { return nil }
        _ = setLevel(connection, id, level)
        _ = show(connection, [NSNumber(value: id)] as CFArray)
        return (connection, id)
    }()

    static func take(_ window: NSWindow) {
        guard let space, let add, window.windowNumber > 0 else { return }
        _ = add(space.connection, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space.id)] as CFArray)
    }

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        guard let library, let found = dlsym(library, name) else { return nil }
        return unsafeBitCast(found, to: type)
    }
}

extension NSPanel {
    /// Lets it lie above an app in full screen, whose content can be higher than the menu bar.
    func liesOverEverything() {
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary]
    }

    /// Shows it in whichever space the user is in, also when they switch to another one.
    func showInEverySpace() {
        orderFrontRegardless()
        OwnSpace.take(self)
    }
}
