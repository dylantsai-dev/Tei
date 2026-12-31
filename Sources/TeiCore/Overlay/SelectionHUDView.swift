import AppKit

/// 选区上方浮动的液态玻璃尺寸胶囊：
/// 左侧尺寸文字锚定不动，右侧状态后缀（缩放百分比 / 圆角 / 圆形）支持淡入淡出，
/// 配合外部 120Hz 弹簧宽幅伸缩实现灵动岛式平滑过渡。
@MainActor
public final class SelectionHUDView: NSView {
    public static let pillHeight: CGFloat = 28
    private static let horizontalPadding: CGFloat = 13

    private let glassSurface: LiquidGlassSurfaceView
    private let contentHost = NSView()
    private let dimensionLabel = NSTextField(labelWithString: "")
    private let suffixLabel = NSTextField(labelWithString: "")

    private var currentSuffix: String?

    public override init(frame frameRect: NSRect) {
        self.glassSurface = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: false
        )
        super.init(frame: frameRect)
        wantsLayer = true
        isHidden = true
        appearance = NSAppearance(named: .darkAqua)

        dimensionLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        dimensionLabel.textColor = LiquidGlassPalette.primaryForeground
        dimensionLabel.translatesAutoresizingMaskIntoConstraints = false

        suffixLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        suffixLabel.textColor = LiquidGlassPalette.secondaryForeground
        suffixLabel.alphaValue = 0
        suffixLabel.translatesAutoresizingMaskIntoConstraints = false

        contentHost.wantsLayer = true
        contentHost.layer?.masksToBounds = true
        contentHost.addSubview(dimensionLabel)
        contentHost.addSubview(suffixLabel)

        NSLayoutConstraint.activate([
            dimensionLabel.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor, constant: Self.horizontalPadding),
            dimensionLabel.centerYAnchor.constraint(equalTo: contentHost.centerYAnchor),

            suffixLabel.leadingAnchor.constraint(equalTo: dimensionLabel.trailingAnchor),
            suffixLabel.centerYAnchor.constraint(equalTo: contentHost.centerYAnchor),
        ])

        glassSurface.contentView = contentHost
        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)
        NSLayoutConstraint.activate([
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor),
            glassSurface.heightAnchor.constraint(equalToConstant: Self.pillHeight),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 鼠标事件完全穿透给下层选区画布
    public override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    /// 更新尺寸与可选后缀，返回目标胶囊尺寸（淡出期间保留旧文案让文字在缩窄时自然消融）
    public func updateContent(width: Int, height: Int, suffix: String?) -> CGSize {
        dimensionLabel.stringValue = "\(width) × \(height)"
        let normalizedSuffix = (suffix?.isEmpty == false) ? suffix : nil

        if normalizedSuffix != currentSuffix {
            let previous = currentSuffix
            currentSuffix = normalizedSuffix

            if let text = normalizedSuffix {
                suffixLabel.stringValue = "  ·  \(text)"
                if previous == nil {
                    animateSuffixAlpha(to: 1.0, duration: 0.16)
                } else {
                    suffixLabel.alphaValue = 1.0
                }
            } else {
                // 淡出期间保留旧字符串，避免文字比胶囊缩窄更早硬切消失
                animateSuffixAlpha(to: 0.0, duration: 0.22)
            }
        }

        let dimWidth = ceil(dimensionLabel.intrinsicContentSize.width)
        let suffixWidth: CGFloat = (normalizedSuffix != nil)
            ? ceil(suffixLabel.intrinsicContentSize.width)
            : 0
        let totalWidth = max(84, dimWidth + suffixWidth + Self.horizontalPadding * 2)
        return CGSize(width: totalWidth, height: Self.pillHeight)
    }

    public func resetSuffixImmediately() {
        currentSuffix = nil
        suffixLabel.alphaValue = 0
        suffixLabel.stringValue = ""
    }

    private func animateSuffixAlpha(to target: CGFloat, duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            suffixLabel.animator().alphaValue = target
        }
    }
}
