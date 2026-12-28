import CryptoKit
import Foundation
import Security

// Signs an app: sign <app>. Reads the key and the certificate from the input, so that they are never in a file or a keychain on the Mac
// where this runs. release.py starts it. Does what `codesign` does, with the same private functions: `codesign` itself only takes
// keys from a keychain.

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

func find(_ name: String) -> UnsafeMutableRawPointer {
    dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) ?? { fail("macOS has no \(name) any more.") }()
}
func option(_ name: String) -> CFString { find(name).assumingMemoryBound(to: CFString.self).pointee }
func check(_ status: OSStatus, _ step: String) { if status != errSecSuccess { fail("\(step) failed with \(status)") } }

typealias MakeIdentity = @convention(c) (CFAllocator?, SecCertificate, SecKey) -> Unmanaged<CFTypeRef>?
typealias MakeSigner = @convention(c) (CFDictionary, UInt32, UnsafeMutablePointer<Unmanaged<CFTypeRef>?>) -> OSStatus
typealias AddSignature = @convention(c) (CFTypeRef, SecStaticCode, UInt32, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> OSStatus

let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
let marker = "-----BEGIN CERTIFICATE-----"
guard CommandLine.arguments.count == 2, let start = input.range(of: marker) else { fail("usage: sign <app>, with the key and the certificate as input") }
let body = input[start.upperBound...].components(separatedBy: "-----END")[0]
let app = URL(fileURLWithPath: CommandLine.arguments[1])
guard let bytes = Data(base64Encoded: body, options: .ignoreUnknownCharacters),
      let certificate = SecCertificateCreateWithData(nil, bytes as CFData),
      let key = try? P256.Signing.PrivateKey(pemRepresentation: String(input[..<start.lowerBound])),
      let item = SecKeyCreateWithData(
        key.x963Representation as CFData,
        [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary, nil),
      let identity = unsafeBitCast(find("SecIdentityCreate"), to: MakeIdentity.self)(nil, certificate, item)?.takeRetainedValue(),
      let bundle = Bundle(url: app), let name = bundle.bundleIdentifier,
      let since = bundle.object(forInfoDictionaryKey: "PermissionsSince") as? String
else { fail("The key, the certificate or the app can't be read.") }

let hash = Insecure.SHA1.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
let options: [CFString: Any] = [
    option("kSecCodeSignerIdentity"): identity, option("kSecCodeSignerIdentifier"): name,
    // macOS remembers this when the user allows MagicPad something. So a version before `since`, with the holes it had, gets nothing.
    option("kSecCodeSignerRequirements"):
        "designated => identifier \"\(name)\" and certificate leaf = H\"\(hash)\" and info[CFBundleShortVersionString] >= \"\(since)\"",
    // The hardened runtime, see build.sh.
    option("kSecCodeSignerFlags"): 0x10000,
]
var signer: Unmanaged<CFTypeRef>?, code: SecStaticCode?
check(unsafeBitCast(find("SecCodeSignerCreate"), to: MakeSigner.self)(options as CFDictionary, 0, &signer), "Preparing the signature")
check(SecStaticCodeCreateWithPath(app as CFURL, [], &code), "Opening the app")
check(unsafeBitCast(find("SecCodeSignerAddSignatureWithErrors"), to: AddSignature.self)(signer!.takeRetainedValue(), code!, 0, nil), "Signing")
print("Signed \(app.lastPathComponent) as \(name)")
