import AppKit
import AVFoundation
import Foundation

/// 麦克风设备枚举与权限管理服务（支持内置麦克风、AirPods、外接 USB 麦与虚拟音频输入设备）。
@MainActor
public final class AudioInputDeviceService {
    public init() {}

    /// 列出当前 macOS 可用的全部音频输入设备，系统默认设备排在首位。
    public func availableMicrophones() -> [AudioInputDevice] {
        let defaultID = AVCaptureDevice.default(for: .audio)?.uniqueID
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        let mapped = discovery.devices.map { device in
            AudioInputDevice(
                id: device.uniqueID,
                name: device.localizedName,
                isDefault: device.uniqueID == defaultID
            )
        }
        return mapped.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault {
                return lhs.isDefault
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// 按偏好设备 ID 解析实际可用设备；若指定设备已拔出则回退到系统默认输入设备。
    public func resolveDevice(preferredID: String?) -> AudioInputDevice? {
        let devices = availableMicrophones()
        if let preferredID, let exact = devices.first(where: { $0.id == preferredID }) {
            return exact
        }
        return devices.first(where: { $0.isDefault }) ?? devices.first
    }

    public func authorizationStatus() -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    /// 仅在用户主动开启麦克风时按需申请授权；已授权直接返回 `true`。
    public func ensureMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    public func openMicrophoneSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
