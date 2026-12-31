import Foundation

public protocol ScreenCaptureService: Sendable {
    func captureDisplay(_ target: DisplayTarget) async throws -> CapturedDisplay
}
