import CoreGraphics
import Testing
@testable import TeiCore

@Suite("CoordinateConverter Tests")
struct CoordinateConverterTests {
    @Test("Retina 2x 屏幕选区正确翻转 Y 轴并换算像素")
    func retinaCropRectConversion() {
        let viewSize = CGSize(width: 1440, height: 900)
        let imagePixelSize = CGSize(width: 2880, height: 1800)
        // AppKit 左下原点：底部 y=200，高 150 -> 顶部 y=350，距顶边 900-350=550pt
        let selection = CGRect(x: 100, y: 200, width: 300, height: 150)

        let pixelRect = CoordinateConverter.pixelCropRect(
            selectionInView: selection,
            viewSize: viewSize,
            imagePixelSize: imagePixelSize
        )

        #expect(pixelRect == CGRect(x: 200, y: 1100, width: 600, height: 300))
    }

    @Test("屏幕左上角选区映射到 CGImage (0, 0)")
    func topLeftCornerMapsToOrigin() {
        let viewSize = CGSize(width: 1000, height: 800)
        let imagePixelSize = CGSize(width: 2000, height: 1600)
        let topLeftInAppKit = CGRect(x: 0, y: 600, width: 250, height: 200)

        let pixelRect = CoordinateConverter.pixelCropRect(
            selectionInView: topLeftInAppKit,
            viewSize: viewSize,
            imagePixelSize: imagePixelSize
        )

        #expect(pixelRect == CGRect(x: 0, y: 0, width: 500, height: 400))
    }

    @Test("越界选区自动裁剪到图像边界内")
    func outOfBoundsSelectionIsClamped() {
        let viewSize = CGSize(width: 500, height: 500)
        let imagePixelSize = CGSize(width: 1000, height: 1000)
        let overflowing = CGRect(x: -20, y: -10, width: 120, height: 110)

        let pixelRect = CoordinateConverter.pixelCropRect(
            selectionInView: overflowing,
            viewSize: viewSize,
            imagePixelSize: imagePixelSize
        )

        #expect(pixelRect == CGRect(x: 0, y: 800, width: 200, height: 200))
    }

    @Test("Quartz 与 AppKit 全局坐标互转可逆")
    func quartzAppKitRoundTrip() {
        let primaryHeight: CGFloat = 1080
        let quartzRect = CGRect(x: 120, y: 80, width: 400, height: 300)

        let appKitRect = CoordinateConverter.quartzToAppKit(
            rect: quartzRect,
            primaryDisplayHeight: primaryHeight
        )
        #expect(appKitRect == CGRect(x: 120, y: 700, width: 400, height: 300))

        let backToQuartz = CoordinateConverter.appKitToQuartz(
            rect: appKitRect,
            primaryDisplayHeight: primaryHeight
        )
        #expect(backToQuartz == quartzRect)
    }

    @Test("圆形裁剪四角像素真正透明、中心像素保持不透明")
    func circularCropProducesTransparentCornersAndOpaqueCenter() throws {
        let size = 100
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let srcCtx = try #require(CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        srcCtx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1.0))
        srcCtx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let solidImage = try #require(srcCtx.makeImage())

        let rounded = try #require(
            CoordinateConverter.applyRoundedCornerMask(to: solidImage, pixelCornerRadius: 50)
        )

        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let readCtx = try #require(CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        readCtx.draw(rounded, in: CGRect(x: 0, y: 0, width: size, height: size))

        let topLeftAlpha = pixels[3]
        let centerOffset = (50 * size + 50) * 4
        let centerAlpha = pixels[centerOffset + 3]

        #expect(topLeftAlpha == 0)
        #expect(centerAlpha == 255)
    }

    @Test("CornerRadiusMath 居中收束为正圆并可无损还原原尺寸")
    func cornerRadiusMathCircleAndRestoreRoundTrip() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let original = CGRect(x: 200, y: 200, width: 400, height: 240)

        let circle = CornerRadiusMath.centeredSquareRect(from: original, within: bounds)
        #expect(circle == CGRect(x: 280, y: 200, width: 240, height: 240))
        #expect(CornerRadiusMath.resolvedRadius(ratio: 1.0, in: circle) == 120)

        let movedCircle = CGRect(x: 500, y: 300, width: 240, height: 240)
        let restored = CornerRadiusMath.restoredRect(
            originalSize: original.size,
            centeredAt: movedCircle,
            within: bounds
        )
        #expect(restored == CGRect(x: 420, y: 300, width: 400, height: 240))
    }
}
