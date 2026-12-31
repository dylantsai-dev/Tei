import CoreGraphics
import Foundation
import Testing
@testable import TeiCore

@Suite("StitchedCanvasBuilder Tests")
struct StitchedCanvasBuilderTests {
    private static let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private static func makeSolidColorImage(
        width: Int,
        height: Int,
        r: CGFloat,
        g: CGFloat,
        b: CGFloat
    ) -> CGImage {
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: sRGBSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: sRGBSpace, components: [r, g, b, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    private static func pixelRGBA(of image: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
        let w = image.width
        let h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: sRGBSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let idx = (y * w + x) * 4
        return (bytes[idx], bytes[idx + 1], bytes[idx + 2], bytes[idx + 3])
    }

    @Test("分块追加后最终合成图像按从顶到底顺序精确拼接，并生成限宽缩略图")
    func compositesStripsInTopToBottomOrderAndBuildsPreview() throws {
        let redFrame = Self.makeSolidColorImage(width: 400, height: 200, r: 1, g: 0, b: 0)
        let greenFrame = Self.makeSolidColorImage(width: 400, height: 200, r: 0, g: 1, b: 0)
        let blueFrame = Self.makeSolidColorImage(width: 400, height: 200, r: 0, g: 0, b: 1)

        let builder = StitchedCanvasBuilder(initialFrame: redFrame, maxHeightPixels: 5_000)
        let added1 = builder.append(
            frame: greenFrame,
            decision: ScrollStitchDecision(deltaPixels: 80, stickyTopPixels: 0, stickyBottomPixels: 0, confidence: 1)
        )
        let added2 = builder.append(
            frame: blueFrame,
            decision: ScrollStitchDecision(deltaPixels: 100, stickyTopPixels: 0, stickyBottomPixels: 0, confidence: 1)
        )

        #expect(added1 == 80)
        #expect(added2 == 100)
        #expect(builder.totalHeight == 380)

        let finalImage = try #require(builder.finalizeImage())
        #expect(finalImage.width == 400)
        #expect(finalImage.height == 380)

        // 顶部红、中段绿、底部蓝
        let topPx = Self.pixelRGBA(of: finalImage, x: 200, y: 50)
        let midPx = Self.pixelRGBA(of: finalImage, x: 200, y: 240)
        let botPx = Self.pixelRGBA(of: finalImage, x: 200, y: 340)
        #expect(topPx.0 > 240 && topPx.1 < 15)
        #expect(midPx.1 > 240 && midPx.0 < 15)
        #expect(botPx.2 > 240 && botPx.1 < 15)

        let preview = try #require(builder.makePreviewImage(maxPixelWidth: 160))
        #expect(preview.width == 160)
        #expect(preview.height == 152)
    }

    @Test("达到 maxHeightPixels 上限时严格截断不再溢出")
    func enforcesMaximumHeightLimit() {
        let base = Self.makeSolidColorImage(width: 200, height: 300, r: 0.2, g: 0.4, b: 0.8)
        let next = Self.makeSolidColorImage(width: 200, height: 300, r: 0.8, g: 0.4, b: 0.2)

        let builder = StitchedCanvasBuilder(initialFrame: base, maxHeightPixels: 450)
        let firstAdd = builder.append(
            frame: next,
            decision: ScrollStitchDecision(deltaPixels: 200, stickyTopPixels: 0, stickyBottomPixels: 0, confidence: 1)
        )
        #expect(firstAdd == 150)
        #expect(builder.totalHeight == 450)
        #expect(builder.hasReachedMaxHeight == true)

        let secondAdd = builder.append(
            frame: next,
            decision: ScrollStitchDecision(deltaPixels: 100, stickyTopPixels: 0, stickyBottomPixels: 0, confidence: 1)
        )
        #expect(secondAdd == 0)
        #expect(builder.totalHeight == 450)
    }

    @Test("最终合成应用圆角时四角真正透明且中心保持不透明")
    func appliesRoundedCornersOnFinalImage() throws {
        let base = Self.makeSolidColorImage(width: 200, height: 200, r: 0.3, g: 0.6, b: 0.9)
        let next = Self.makeSolidColorImage(width: 200, height: 200, r: 0.3, g: 0.6, b: 0.9)

        let builder = StitchedCanvasBuilder(initialFrame: base, maxHeightPixels: 2_000)
        builder.append(
            frame: next,
            decision: ScrollStitchDecision(deltaPixels: 100, stickyTopPixels: 0, stickyBottomPixels: 0, confidence: 1)
        )

        let rounded = try #require(builder.finalizeImage(cornerRadiusPixels: 28))
        #expect(Self.pixelRGBA(of: rounded, x: 1, y: 1).3 == 0)
        #expect(Self.pixelRGBA(of: rounded, x: 198, y: 1).3 == 0)
        #expect(Self.pixelRGBA(of: rounded, x: 1, y: 298).3 == 0)
        #expect(Self.pixelRGBA(of: rounded, x: 198, y: 298).3 == 0)
        #expect(Self.pixelRGBA(of: rounded, x: 100, y: 150).3 == 255)
    }
}
