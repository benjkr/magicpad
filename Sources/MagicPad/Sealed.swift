import Darwin
import Foundation
import Security

/// What is inside MagicPad's program itself, and not in a file next to it. `build.sh` puts it there.
///
/// Any program that runs as the user can change the files in the app, also while MagicPad is running, and macOS doesn't take back what
/// the user has allowed MagicPad. But it stops a program that was changed itself. So everything that decides what
/// gets installed comes from here.
enum Sealed {
    /// `assets/install.sh`.
    static let installer = part("__installer").map { String(decoding: $0, as: UTF8.self) }

    /// `Info.plist`, as it was when this was built.
    private static let info: [String: Any] = part("__settings")
        .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
    static let name = info["CFBundleIdentifier"] as? String
    /// The SHA-1 of the certificate that all releases are signed with.
    static let certificate = info["ReleaseCertificate"] as? String
    /// The oldest version that may use what the user allows this one.
    static let permissionsSince = info["PermissionsSince"] as? String

    /// Whether this is a release, and not one that someone has built themselves.
    static var isRelease: Bool {
        guard let name, let certificate else { return false }
        var code: SecCode?, rule: SecRequirement?
        let text = "identifier \"\(name)\" and certificate leaf = H\"\(certificate)\""
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess else { return false }
        return SecCodeCheckValidity(code, [], rule) == errSecSuccess
    }

    private static func part(_ name: String) -> Data? {
        var size: UInt = 0
        // The first one is always the program itself.
        guard let header = _dyld_get_image_header(0) else { return nil }
        let start = header.withMemoryRebound(to: mach_header_64.self, capacity: 1) { getsectiondata($0, "__TEXT", name, &size) }
        return start.map { Data(bytes: $0, count: Int(size)) }
    }
}
