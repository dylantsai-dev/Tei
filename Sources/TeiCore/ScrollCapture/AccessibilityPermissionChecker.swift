import AppKit
import ApplicationServices

/// 按需检查与申请 macOS「辅助功能」权限（仅在用户主动启用长截屏自动滚动时使用）。
@MainActor
public struct AccessibilityPermissionChecker {
    private static let privacySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )

    public init() {}

    public func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public func requestPrompt() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public func openSystemSettings() {
        guard let url = Self.privacySettingsURL else { return }
        NSWorkspace.shared.open(url)
    }
}
