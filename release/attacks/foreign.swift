import ApplicationServices
import CoreGraphics

// Someone's program. Says what macOS lets it do, and what it was given.
let secret = ProcessInfo.processInfo.environment["SECRET"] != nil || fcntl(9, F_GETFD) != -1
print("accessibility=\(AXIsProcessTrusted()) screen=\(CGPreflightScreenCaptureAccess()) secret=\(secret)")
