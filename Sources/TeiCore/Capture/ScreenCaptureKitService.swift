import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit

public struct ScreenCaptureKitService: ScreenCaptureService {
    public init() {}

    public func captureDisplay(_ target: DisplayTarget) async throws -> CapturedDisplay {
        let shareableContent: SCShareableContent
        do {
            shareableContent = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
        } catch {
            if Self.isPermissionDenied(error) {
                throw CaptureError.permissionDenied
            }
            throw CaptureError.imageCaptureFailed(error.localizedDescription)
        }

        guard let display = shareableContent.displays.first(where: { $0.displayID == target.displayID })
            ?? shareableContent.displays.first
        else {
            throw CaptureError.displayNotFound
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int((target.frame.width * target.scaleFactor).rounded()))
        configuration.height = max(1, Int((target.frame.height * target.scaleFactor).rounded()))
        configuration.showsCursor = false
        configuration.scalesToFit = false

        do {
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )
            return CapturedDisplay(
                displayID: display.displayID,
                frame: target.frame,
                scaleFactor: target.scaleFactor,
                image: image
            )
        } catch {
            if Self.isPermissionDenied(error) {
                throw CaptureError.permissionDenied
            }
            throw CaptureError.imageCaptureFailed(error.localizedDescription)
        }
    }

    private static func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SCStreamErrorDomain
            && nsError.code == SCStreamError.userDeclined.rawValue
    }
}
