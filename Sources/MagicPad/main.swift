import AppKit

// The program starts on the main thread, but the compiler has to be told so.
MainActor.assumeIsolated {
    Permission.answerIfAsked()
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    // `app.delegate` is a weak reference, so keep the delegate alive while the app runs.
    withExtendedLifetime(delegate) {
        app.run()
    }
}
