import AppKit
import TeiCore

@MainActor
private func bootstrapApplication() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}

bootstrapApplication()
