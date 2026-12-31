import AppKit

public enum LiquidGlassStyle: Sendable {
    case regular
    case clear
}

public enum LiquidGlassPalette {
    public static var primaryForeground: NSColor {
        NSColor.white.withAlphaComponent(0.96)
    }

    public static var secondaryForeground: NSColor {
        NSColor.white.withAlphaComponent(0.86)
    }
}

/// 原生液态玻璃容器：macOS 26+ 使用 NSGlassEffectView（默认 .regular + tintColor = nil），
/// 在活跃 Key Window 中呈现完整光学折射、通透感与亮白曲面高光边。
@MainActor
public final class LiquidGlassSurfaceView: NSView {
    private let fixedCornerRadius: CGFloat?
    private let isCapsule: Bool
    private let style: LiquidGlassStyle
    private let isInteractive: Bool
    private let tintColor: NSColor?

    private var backdropView: NSView?

    public var contentView: NSView? {
        didSet {
            installContentView(contentView, replacing: oldValue)
        }
    }

    public init(
        cornerRadius: CGFloat? = nil,
        isCapsule: Bool = true,
        style: LiquidGlassStyle = .regular,
        isInteractive: Bool = false,
        tintColor: NSColor? = nil
    ) {
        self.fixedCornerRadius = cornerRadius
        self.isCapsule = isCapsule
        self.style = style
        self.isInteractive = isInteractive
        self.tintColor = tintColor
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        setupBackdrop()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layout() {
        let radius = resolvedCornerRadius
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = backdropView as? NSGlassEffectView {
            if abs(glass.cornerRadius - radius) > 0.01 {
                glass.cornerRadius = radius
            }
            super.layout()
            return
        }
        #endif
        if let layer = backdropView?.layer, abs(layer.cornerRadius - radius) > 0.01 {
            layer.cornerRadius = radius
        }
        super.layout()
    }

    private var resolvedCornerRadius: CGFloat {
        if let fixedCornerRadius {
            return fixedCornerRadius
        }
        if isCapsule {
            return bounds.height > 0 ? bounds.height / 2 : 19
        }
        return 14
    }

    private func setupBackdrop() {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = resolvedCornerRadius
            glass.style = (style == .clear) ? .clear : .regular
            glass.tintColor = tintColor
            #if compiler(>=6.4)
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = isInteractive
            }
            #endif
            attachBackdrop(glass)
            return
        }
        #endif
        let fallback = NSVisualEffectView()
        fallback.material = .hudWindow
        fallback.blendingMode = .withinWindow
        fallback.state = .active
        fallback.wantsLayer = true
        fallback.layer?.cornerRadius = resolvedCornerRadius
        fallback.layer?.masksToBounds = true
        fallback.layer?.borderWidth = 0.75
        fallback.layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
        attachBackdrop(fallback)
    }

    private func attachBackdrop(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        backdropView = view
    }

    private func installContentView(_ newView: NSView?, replacing oldView: NSView?) {
        oldView?.removeFromSuperview()
        guard let newView else { return }

        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = backdropView as? NSGlassEffectView {
            glass.contentView = newView
            return
        }
        #endif
        if let fallback = backdropView {
            newView.translatesAutoresizingMaskIntoConstraints = false
            fallback.addSubview(newView)
            NSLayoutConstraint.activate([
                newView.leadingAnchor.constraint(equalTo: fallback.leadingAnchor),
                newView.trailingAnchor.constraint(equalTo: fallback.trailingAnchor),
                newView.topAnchor.constraint(equalTo: fallback.topAnchor),
                newView.bottomAnchor.constraint(equalTo: fallback.bottomAnchor),
            ])
        }
    }
}
