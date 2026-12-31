import CoreGraphics
import Foundation

public enum CoordinateConverter {
    /// 将 AppKit 视图坐标（左下原点，点单位）换算为 CGImage 像素裁剪区域（左上原点，像素单位）
    public static func pixelCropRect(
        selectionInView: CGRect,
        viewSize: CGSize,
        imagePixelSize: CGSize
    ) -> CGRect? {
        let normalized = selectionInView.standardized
        guard viewSize.width > 0,
              viewSize.height > 0,
              imagePixelSize.width > 0,
              imagePixelSize.height > 0,
              normalized.width > 0,
              normalized.height > 0
        else {
            return nil
        }

        let scaleX = imagePixelSize.width / viewSize.width
        let scaleY = imagePixelSize.height / viewSize.height

        let topYInView = viewSize.height - normalized.maxY
        let rawPixelRect = CGRect(
            x: normalized.minX * scaleX,
            y: topYInView * scaleY,
            width: normalized.width * scaleX,
            height: normalized.height * scaleY
        )

        let imageBounds = CGRect(origin: .zero, size: imagePixelSize)
        let clamped = rawPixelRect.integral.intersection(imageBounds)
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else {
            return nil
        }
        return clamped
    }

    /// 裁剪冻结截屏中的选区图像；当 cornerRadiusInView > 0 时生成抗锯齿透明圆角/圆形图像
    public static func crop(
        image: CGImage,
        selectionInView: CGRect,
        viewSize: CGSize,
        cornerRadiusInView: CGFloat = 0
    ) -> CGImage? {
        let imageSize = CGSize(width: image.width, height: image.height)
        guard let cropRect = pixelCropRect(
            selectionInView: selectionInView,
            viewSize: viewSize,
            imagePixelSize: imageSize
        ),
        let cropped = image.cropping(to: cropRect)
        else {
            return nil
        }

        guard cornerRadiusInView > 0.5, viewSize.width > 0 else {
            return cropped
        }

        let scale = imageSize.width / viewSize.width
        let pixelRadius = cornerRadiusInView * scale
        return applyRoundedCornerMask(to: cropped, pixelCornerRadius: pixelRadius) ?? cropped
    }

    /// 对 CGImage 应用抗锯齿圆角/圆形 Alpha 透明遮罩
    public static func applyRoundedCornerMask(
        to image: CGImage,
        pixelCornerRadius: CGFloat
    ) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let maxRadius = CGFloat(min(width, height)) / 2.0
        let clampedRadius = min(max(0, pixelCornerRadius), maxRadius)
        guard clampedRadius > 0.5 else { return image }

        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let clipPath = CGPath(
            roundedRect: bounds,
            cornerWidth: clampedRadius,
            cornerHeight: clampedRadius,
            transform: nil
        )
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.addPath(clipPath)
        context.clip()
        context.draw(image, in: bounds)
        return context.makeImage()
    }

    /// 将 Quartz 全局坐标（主屏左上原点，用于 CGWindowList 元数据）转换为 AppKit 全局坐标（主屏左下原点）
    public static func quartzToAppKit(rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        let normalized = rect.standardized
        return CGRect(
            x: normalized.minX,
            y: primaryDisplayHeight - normalized.maxY,
            width: normalized.width,
            height: normalized.height
        )
    }

    /// 将 AppKit 全局坐标转换为 Quartz 全局坐标
    public static func appKitToQuartz(rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        let normalized = rect.standardized
        return CGRect(
            x: normalized.minX,
            y: primaryDisplayHeight - normalized.maxY,
            width: normalized.width,
            height: normalized.height
        )
    }
}
