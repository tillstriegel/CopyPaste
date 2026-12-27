import AppKit

MainActor.assumeIsolated {
    let app = CopyPasteApplication.shared
    let delegate = AppController()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
