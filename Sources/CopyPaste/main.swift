import AppKit

MainActor.assumeIsolated {
    let app = CopyPasteApplication.shared
    #if APP_UPDATES
    if CommandLine.arguments.contains("--check-updater") { AppUpdates.verifyPackaging() }
    #endif
    let delegate = AppController()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
