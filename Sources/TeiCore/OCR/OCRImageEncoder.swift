import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 编码后图片载荷及向原始图像像素坐标的逆映射参数（保证缩放/补边后 `location` 框依然严丝合缝）。
public struct EncodedOCRImage: Sendable {
    public let base64: String
    public let originalSize: CGSize
    public let encodedSize: CGSize
    public let padOffsetX: CGFloat
    public let padOffsetY: CGFloat
    public let scaleX: CGFloat
    public let scaleY: CGFloat

    /// 将百度返回的编码图左上原点像素框逆映射回原图左上原点像素框。
    public func mapLocationToOriginal(_ rect: CGRect) -> CGRect {
        let x = (rect.origin.x - padOffsetX) / max(0.0001, scaleX)
        let y = (rect.origin.y - padOffsetY) / max(0.0001, scaleY)
        let w = rect.width / max(0.0001, scaleX)
        let h = rect.height / max(0.0001, scaleY)
        let clamped = CGRect(x: x, y: y, width: w, height: h)
            .intersection(CGRect(origin: .zero, size: originalSize))
        return clamped.isNull ? CGRect(x: max(0, x), y: max(0, y), width: max(1, w), height: max(1, h)) : clamped
    }
}

/// 面向云端 OCR API 的图片预处理与 Base64 编码器：
/// - 满足百度高精度版尺寸要求（最短边 >= 15px，最长边 <= 8192px，默认限 4096px 兼顾清晰度与速度）；
/// - 透明圆角图自动铺底为纯白；
/// - 小图优先无损 PNG，大图自动切 JPEG 并确保 Base64 + URLEncode 体积远低于 10 MB 上限。
public enum OCRImageEncoder {
    public static let minimumSide = 15
    public static let preferredMaxSide = 4096
    public static let maxEncodedByteBudget = 7_000_000

    public static func encodePayload(from image: CGImage) throws -> EncodedOCRImage {
        let originalSize = CGSize(width: image.width, height: image.height)
        let (normalized, padX, padY, scaleX, scaleY) = normalizeDimensions(image)
        let encodedSize = CGSize(width: normalized.width, height: normalized.height)

        if let pngData = encode(normalized, utType: .png, quality: nil),
           pngData.count <= 2_500_000
        {
            return EncodedOCRImage(
                base64: pngData.base64EncodedString(),
                originalSize: originalSize,
                encodedSize: encodedSize,
                padOffsetX: padX,
                padOffsetY: padY,
                scaleX: scaleX,
                scaleY: scaleY
            )
        }

        let flattened = flattenOnWhite(normalized) ?? normalized
        for quality in [0.90, 0.80, 0.68] {
            if let jpegData = encode(flattened, utType: .jpeg, quality: quality),
               jpegData.count <= maxEncodedByteBudget
            {
                return EncodedOCRImage(
                    base64: jpegData.base64EncodedString(),
                    originalSize: originalSize,
                    encodedSize: encodedSize,
                    padOffsetX: padX,
                    padOffsetY: padY,
                    scaleX: scaleX,
                    scaleY: scaleY
                )
            }
        }

        throw OCRError.imageEncodingFailed
    }

    public static func encodeBase64(from image: CGImage) throws -> String {
        try encodePayload(from: image).base64
    }

    public static func normalizeDimensions(
        _ image: CGImage
    ) -> (image: CGImage, padX: CGFloat, padY: CGFloat, scaleX: CGFloat, scaleY: CGFloat) {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return (image, 0, 0, 1, 1) }

        if w < minimumSide || h < minimumSide {
            let targetW = max(w, minimumSide)
            let targetH = max(h, minimumSide)
            let padX = CGFloat((targetW - w) / 2)
            let padY = CGFloat((targetH - h) / 2)
            // CoreGraphics 绘图坐标原点在左下，top padY 对应 CG y = targetH - padY - h
            let cgY = CGFloat(targetH) - padY - CGFloat(h)
            if let padded = render(
                image,
                canvasWidth: targetW,
                canvasHeight: targetH,
                drawRect: CGRect(x: padX, y: cgY, width: CGFloat(w), height: CGFloat(h))
            ) {
                return (padded, padX, padY, 1, 1)
            }
        }

        let longest = max(w, h)
        if longest > preferredMaxSide {
            let ratio = CGFloat(preferredMaxSide) / CGFloat(longest)
            let targetW = max(minimumSide, Int((CGFloat(w) * ratio).rounded()))
            let targetH = max(minimumSide, Int((CGFloat(h) * ratio).rounded()))
            if let resized = render(
                image,
                canvasWidth: targetW,
                canvasHeight: targetH,
                drawRect: CGRect(x: 0, y: 0, width: targetW, height: targetH)
            ) {
                return (resized, 0, 0, CGFloat(targetW) / CGFloat(w), CGFloat(targetH) / CGFloat(h))
            }
        }

        return (image, 0, 0, 1, 1)
    }

    private static func flattenOnWhite(_ image: CGImage) -> CGImage? {
        render(
            image,
            canvasWidth: image.width,
            canvasHeight: image.height,
            drawRect: CGRect(x: 0, y: 0, width: image.width, height: image.height)
        )
    }

    private static func render(
        _ image: CGImage,
        canvasWidth: Int,
        canvasHeight: Int,
        drawRect: CGRect
    ) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: canvasWidth,
            height: canvasHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(colorSpace: space, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
        ctx.draw(image, in: drawRect)
        return ctx.makeImage()
    }

    private static func encode(_ image: CGImage, utType: UTType, quality: Double?) -> Data? {
        let buffer = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(buffer, utType.identifier as CFString, 1, nil) else {
            return nil
        }
        var opts: [CFString: Any] = [:]
        if let quality {
            opts[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(dest, image, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return buffer as Data
    }
}
