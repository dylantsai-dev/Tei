import Carbon.HIToolbox
import Foundation

public enum AppConfiguration {
    public static let appName = "Tei"
    public static let statusBarSymbolName = "camera.viewfinder"
    public static let minimumSelectionDimension: CGFloat = 4

    /// 默认截屏快捷键：F1
    public static let captureHotKey = HotKeyDescriptor(
        id: 1,
        keyCode: UInt32(kVK_F1),
        modifiers: 0,
        displayLabel: "F1"
    )

    /// 默认全屏智能录屏快捷键：F2
    public static let recordHotKey = HotKeyDescriptor(
        id: 2,
        keyCode: UInt32(kVK_F2),
        modifiers: 0,
        displayLabel: "F2"
    )

    /// 默认剪贴板顺序贴图快捷键：F3
    public static let pinClipboardHotKey = HotKeyDescriptor(
        id: 3,
        keyCode: UInt32(kVK_F3),
        modifiers: 0,
        displayLabel: "F3"
    )
}
