import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TeiCore

@Suite("ImageFileSaver Tests")
struct ImageFileSaverTests {
    private func makeTestImage(width: Int = 80, height: Int = 80) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.15, green: 0.55, blue: 0.95, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let solid = try #require(ctx.makeImage())
        return try #require(CoordinateConverter.applyRoundedCornerMask(to: solid, pixelCornerRadius: 40))
    }

    @Test("自动创建不存在的目录、写出透明圆角 PNG，并在同秒连拍时追加防覆盖序号")
    func savesTransparentPNGAndDeduplicatesSameSecondCollisions() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeiSaverTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let nestedDir = rootDir.appendingPathComponent("Nested/Captures", isDirectory: true)
        let settings = AutoSaveSettings(
            enabled: true,
            directory: nestedDir.path,
            triggers: [.copy, .pin],
            format: .png,
            fileNamePrefix: "Tei"
        )
        let image = try makeTestImage()
        let fixedDate = Date(timeIntervalSince1970: 1_798_276_800)
        let saver = ImageFileSaver()

        let first = try await saver.save(image: image, settings: settings, date: fixedDate)
        let second = try await saver.save(image: image, settings: settings, date: fixedDate)
        let third = try await saver.save(image: image, settings: settings, date: fixedDate)

        #expect(FileManager.default.fileExists(atPath: first.url.path))
        #expect(FileManager.default.fileExists(atPath: second.url.path))
        #expect(FileManager.default.fileExists(atPath: third.url.path))
        #expect(second.fileName.hasSuffix("_2.png"))
        #expect(third.fileName.hasSuffix("_3.png"))

        // 验证写出的 PNG 可正常解码且尺寸正确
        let source = try #require(CGImageSourceCreateWithURL(first.url as CFURL, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(decoded.width == 80)
        #expect(decoded.height == 80)
    }
}
