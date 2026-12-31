import AppKit

/// 透明阴影留白根容器：在 `hasShadow = false` 的无边框透明 `NSPanel` 中为液态玻璃卡片预留四边留白，
/// 让 `NSGlassEffectView` 自带的原生液态玻璃投影平滑衰减至 `alpha = 0` 而不在窗口边缘硬裁切或产生四角黑边；
/// 同时覆写 `hitTest(_:)` 使透明留白区的点击与拖拽穿透到底层应用。
@MainActor
public final class GlassPanelContainerView: NSView {
    public let surfaceView: NSView
    public let shadowPadding: CGFloat

    public init(
        frame frameRect: NSRect = .zero,
        surfaceView: NSView,
        shadowPadding: CGFloat
    ) {
        let clampedPadding = max(0, shadowPadding)
        self.surfaceView = surfaceView
        self.shadowPadding = clampedPadding
        super.init(frame: frameRect)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false
        appearance = NSAppearance(named: .darkAqua)

        surfaceView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surfaceView)
        NSLayoutConstraint.activate([
            surfaceView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: clampedPadding),
            surfaceView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -clampedPadding),
            surfaceView.topAnchor.constraint(equalTo: topAnchor, constant: clampedPadding),
            surfaceView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -clampedPadding),
        ])

        if bounds.width >= clampedPadding * 2, bounds.height >= clampedPadding * 2 {
            surfaceView.frame = bounds.insetBy(dx: clampedPadding, dy: clampedPadding)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isOpaque: Bool { false }

    public var visibleSurfaceFrame: CGRect {
        if !surfaceView.frame.isEmpty {
            return surfaceView.frame
        }
        return bounds.insetBy(dx: shadowPadding, dy: shadowPadding)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = superview.map { convert(point, from: $0) } ?? point
        guard visibleSurfaceFrame.contains(localPoint) else {
            return nil
        }
        return super.hitTest(point)
    }

    /// 根据可见玻璃卡片位置与尺寸，向外扩展四边 `shadowPadding` 得到面板窗口 frame。
    public static func expandedFrame(for visibleFrame: CGRect, shadowPadding: CGFloat) -> CGRect {
        let pad = max(0, shadowPadding)
        return visibleFrame.insetBy(dx: -pad, dy: -pad)
    }
}
