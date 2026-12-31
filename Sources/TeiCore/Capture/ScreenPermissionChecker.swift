import AppKit
import CoreGraphics

@MainActor
public struct ScreenPermissionChecker {
    private static let privacySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )

    public init() {}

    public func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public func requestPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func openSystemSettings() {
        guard let url = Self.privacySettingsURL else { return }
        NSWorkspace.shared.open(url)
    }
}
