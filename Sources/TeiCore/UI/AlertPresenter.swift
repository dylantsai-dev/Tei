import AppKit

@MainActor
public struct AlertPresenter {
    public init() {}

    public func showScreenPermissionRequired(onOpenSettings: () -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.string(.permissionAlertTitle)
        alert.informativeText = L10n.format(.permissionAlertMessage, AppConfiguration.appName)
        alert.addButton(withTitle: L10n.string(.permissionAlertOpenSettings))
        alert.addButton(withTitle: L10n.string(.commonCancel))

        if alert.runModal() == .alertFirstButtonReturn {
            onOpenSettings()
        }
    }

    public func showAccessibilityPermissionRequired(onOpenSettings: () -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.string(.accessibilityAlertTitle)
        alert.informativeText = L10n.format(.accessibilityAlertMessage, AppConfiguration.appName)
        alert.addButton(withTitle: L10n.string(.permissionAlertOpenSettings))
        alert.addButton(withTitle: L10n.string(.commonCancel))

        if alert.runModal() == .alertFirstButtonReturn {
            onOpenSettings()
        }
    }

    public func showOCRMissingCredentials(onOpenConfig: () -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.string(.ocrMissingCredentialsTitle)
        alert.informativeText = L10n.string(.ocrMissingCredentialsMessage)
        alert.addButton(withTitle: L10n.string(.ocrOpenConfigButton))
        alert.addButton(withTitle: L10n.string(.commonCancel))

        if alert.runModal() == .alertFirstButtonReturn {
            onOpenConfig()
        }
    }

    public func showInfo(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.string(.commonOK))
        alert.runModal()
    }

    public func showError(title: String, message: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.string(.commonOK))
        alert.runModal()
    }

    public func showActionableError(
        title: String,
        message: String,
        primaryButtonTitle: String,
        onPrimaryAction: () -> Void
    ) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: primaryButtonTitle)
        alert.addButton(withTitle: L10n.string(.commonCancel))

        if alert.runModal() == .alertFirstButtonReturn {
            onPrimaryAction()
        }
    }
}
