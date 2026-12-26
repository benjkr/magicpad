import AppKit

// The program starts on the main thread, but the compiler has to be told so.
MainActor.assumeIsolated {
    Permission.answerIfAsked()
    // install.sh asks a new version for this, to find out whether it runs on this Mac at all.
    if CommandLine.arguments.contains("--version") {
        print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        exit(0)
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    // `app.delegate` is a weak reference, so keep the delegate alive while the app runs.
    withExtendedLifetime(delegate) {
        app.run()
    }
}
