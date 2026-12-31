import AppKit

/// 液态玻璃百度文字识别配置弹窗：
/// 用户无需手动编辑 JSON，可直接在弹窗内粘贴 API Key / Secret Key、切换高精度含位置/纯文字模式与语种，
/// 保存后写入 `config.json` 并立即生效；若由截图「识字」触发，保存后自动续接识别刚才的截图。
@MainActor
public final class OCRSettingsPanel: NSPanel {
    private static let languageOptions: [(code: String, labelKey: L10nKey?)] = [
        ("auto_detect", .ocrLangAuto),
        ("CHN_ENG", nil),
        ("ENG", nil),
        ("JAP", nil),
        ("KOR", nil),
        ("FRE", nil),
        ("SPA", nil),
        ("POR", nil),
        ("GER", nil),
        ("ITA", nil),
        ("RUS", nil),
        ("IND", nil),
    ]

    private static let shadowPadding: CGFloat = 24
    private static let visibleCardSize = CGSize(width: 448, height: 392)

    private let initialSettings: OCRSettings
    private let requiresCredentials: Bool
    private let onSave: (OCRSettings) -> Void
    private let onClose: () -> Void

    private let apiKeyField = NSTextField()
    internal let secretKeyField = MaskedSecretTextField()
    private var secretFieldEditor: MaskedSecretFieldEditor?
    private let revealSecretButton = NSButton()
    private let accessTokenField = NSTextField()
    private let endpointPopup = NSPopUpButton()
    private let languagePopup = NSPopUpButton()
    private let autoCopyCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let showPanelCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let validationLabel = NSTextField(labelWithString: "")
    private var isSecretVisible = false

    public init(
        settings: OCRSettings,
        continuesOCR: Bool,
        onSave: @escaping (OCRSettings) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.initialSettings = settings
        self.requiresCredentials = continuesOCR
        self.onSave = onSave
        self.onClose = onClose

        let visibleSize = Self.visibleCardSize
        let screen = NSScreen.screenUnderMouse() ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visibleOrigin = CGPoint(
            x: round(bounds.midX - visibleSize.width / 2),
            y: round(bounds.midY - visibleSize.height / 2)
        )
        let visibleRect = CGRect(origin: visibleOrigin, size: visibleSize)
        let panelRect = GlassPanelContainerView.expandedFrame(
            for: visibleRect,
            shadowPadding: Self.shadowPadding
        )

        super.init(
            contentRect: panelRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)

        buildContent(visibleSize: visibleSize, panelSize: panelRect.size, continuesOCR: continuesOCR)
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        if let secretField = object as? MaskedSecretTextField {
            if secretFieldEditor == nil, createFlag {
                secretFieldEditor = MaskedSecretFieldEditor.makeFieldEditor()
            }
            secretFieldEditor?.ownerField = secretField
            return secretFieldEditor
        }
        return super.fieldEditor(createFlag, for: object)
    }

    public func presentAndFocus() {
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(apiKeyField)
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            dismissOCRSettings()
            return
        }
        super.keyDown(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        dismissOCRSettings()
    }

    private func buildContent(visibleSize: CGSize, panelSize: CGSize, continuesOCR: Bool) {
        let host = NSView(frame: CGRect(origin: .zero, size: visibleSize))
        host.wantsLayer = true
        host.appearance = NSAppearance(named: .darkAqua)

        let titleLabel = NSTextField(labelWithString: L10n.string(.ocrSettingsTitle))
        titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = LiquidGlassPalette.primaryForeground

        let subtitleLabel = NSTextField(labelWithString: L10n.string(.ocrSettingsSubtitle))
        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = LiquidGlassPalette.secondaryForeground
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.preferredMaxLayoutWidth = 366

        let closeBtn = LiquidGlassButton(
            symbolName: "xmark",
            title: nil,
            toolTip: L10n.string(.commonCancel),
            isPrimary: false,
            isDestructive: true,
            height: 26,
            usesSharedSlider: false,
            target: self,
            action: #selector(dismissOCRSettings)
        )
        closeBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleStack = NSStackView(views: [titleLabel, subtitleLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let headerSpacer = Self.makeFlexibleSpacer()
        let header = NSStackView(views: [titleStack, headerSpacer, closeBtn])
        header.orientation = .horizontal
        header.alignment = .top
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        // 表单字段（Secret Key 使用普通 NSTextField 自定义脱敏，彻底避免 NSSecureTextField 唤起系统密码自动填充气泡）
        styleInputField(apiKeyField, value: initialSettings.baidu.apiKey, placeholder: "Baidu API Key")
        styleInputField(secretKeyField, value: nil, placeholder: "Baidu Secret Key")
        secretKeyField.secretValue = initialSettings.baidu.secretKey

        revealSecretButton.isBordered = false
        revealSecretButton.refusesFirstResponder = true
        revealSecretButton.image = NSImage(systemSymbolName: "eye", accessibilityDescription: nil)
        revealSecretButton.contentTintColor = LiquidGlassPalette.secondaryForeground
        revealSecretButton.target = self
        revealSecretButton.action = #selector(toggleSecretVisibility)
        revealSecretButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            revealSecretButton.widthAnchor.constraint(equalToConstant: 24),
            revealSecretButton.heightAnchor.constraint(equalToConstant: 24),
        ])

        let secretContainer = NSView()
        secretContainer.translatesAutoresizingMaskIntoConstraints = false
        secretContainer.addSubview(secretKeyField)
        secretContainer.addSubview(revealSecretButton)
        NSLayoutConstraint.activate([
            secretKeyField.leadingAnchor.constraint(equalTo: secretContainer.leadingAnchor),
            secretKeyField.trailingAnchor.constraint(equalTo: revealSecretButton.leadingAnchor, constant: -6),
            secretKeyField.topAnchor.constraint(equalTo: secretContainer.topAnchor),
            secretKeyField.bottomAnchor.constraint(equalTo: secretContainer.bottomAnchor),

            revealSecretButton.trailingAnchor.constraint(equalTo: secretContainer.trailingAnchor),
            revealSecretButton.centerYAnchor.constraint(equalTo: secretContainer.centerYAnchor),
        ])

        styleInputField(
            accessTokenField,
            value: initialSettings.baidu.accessToken,
            placeholder: L10n.string(.ocrSettingsTokenPlaceholder)
        )

        endpointPopup.addItems(withTitles: [
            L10n.string(.ocrEndpointAccurate),
            L10n.string(.ocrEndpointAccurateBasic),
        ])
        endpointPopup.selectItem(at: initialSettings.baidu.endpoint == .accurateBasic ? 1 : 0)
        endpointPopup.translatesAutoresizingMaskIntoConstraints = false

        let langTitles = Self.languageOptions.map { option -> String in
            if let key = option.labelKey {
                return L10n.string(key)
            }
            return option.code
        }
        languagePopup.addItems(withTitles: langTitles)
        if let idx = Self.languageOptions.firstIndex(where: { $0.code == initialSettings.baidu.languageType }) {
            languagePopup.selectItem(at: idx)
        } else {
            languagePopup.selectItem(at: 0)
        }
        languagePopup.translatesAutoresizingMaskIntoConstraints = false

        autoCopyCheckbox.title = L10n.string(.ocrSettingsAutoCopy)
        autoCopyCheckbox.state = initialSettings.autoCopyResult ? .on : .off
        autoCopyCheckbox.font = NSFont.systemFont(ofSize: 12.5)
        autoCopyCheckbox.contentTintColor = LiquidGlassPalette.primaryForeground
        autoCopyCheckbox.target = self
        autoCopyCheckbox.action = #selector(handleOutputModeToggle(_:))

        showPanelCheckbox.title = L10n.string(.ocrSettingsShowPanel)
        showPanelCheckbox.state = initialSettings.showResultPanel ? .on : .off
        showPanelCheckbox.font = NSFont.systemFont(ofSize: 12.5)
        showPanelCheckbox.contentTintColor = LiquidGlassPalette.primaryForeground
        showPanelCheckbox.target = self
        showPanelCheckbox.action = #selector(handleOutputModeToggle(_:))

        let formStack = NSStackView(views: [
            makeFieldRow(label: "API Key", control: apiKeyField),
            makeFieldRow(label: "Secret Key", control: secretContainer),
            makeFieldRow(label: "Access Token", control: accessTokenField),
            makeFieldRow(label: L10n.string(.ocrSettingsEndpointLabel), control: endpointPopup),
            makeFieldRow(label: L10n.string(.ocrSettingsLanguageLabel), control: languagePopup),
            makeCheckboxRow(autoCopyCheckbox),
            makeCheckboxRow(showPanelCheckbox),
        ])
        formStack.orientation = .vertical
        formStack.alignment = .leading
        formStack.spacing = 10
        formStack.translatesAutoresizingMaskIntoConstraints = false

        validationLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        validationLabel.textColor = NSColor(srgbRed: 1.0, green: 0.45, blue: 0.42, alpha: 0.96)
        validationLabel.lineBreakMode = .byTruncatingTail
        validationLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        validationLabel.isHidden = true
        validationLabel.translatesAutoresizingMaskIntoConstraints = false

        let cancelBtn = LiquidGlassButton(
            symbolName: "xmark",
            title: L10n.string(.commonCancel),
            toolTip: L10n.string(.commonCancel),
            isPrimary: false,
            height: 30,
            horizontalPadding: 14,
            usesSharedSlider: false,
            target: self,
            action: #selector(dismissOCRSettings)
        )
        let saveTitle = L10n.string(continuesOCR ? .ocrSettingsSaveAndRun : .ocrSettingsSave)
        let saveBtn = LiquidGlassButton(
            symbolName: "checkmark",
            title: saveTitle,
            toolTip: saveTitle,
            isPrimary: true,
            height: 30,
            horizontalPadding: 16,
            usesSharedSlider: false,
            target: self,
            action: #selector(saveOCRSettings)
        )

        let footerSpacer = Self.makeFlexibleSpacer()
        let footer = NSStackView(views: [validationLabel, footerSpacer, cancelBtn, saveBtn])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false

        host.addSubview(header)
        host.addSubview(formStack)
        host.addSubview(footer)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: host.topAnchor, constant: 16),
            header.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 18),
            header.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),

            formStack.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            formStack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 18),
            formStack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -18),

            footer.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 18),
            footer.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -18),
            footer.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -16),
        ])

        let glass = LiquidGlassSurfaceView(
            cornerRadius: 18,
            isCapsule: false,
            style: .regular,
            isInteractive: false
        )
        glass.contentView = host

        let container = GlassPanelContainerView(
            frame: CGRect(origin: .zero, size: panelSize),
            surfaceView: glass,
            shadowPadding: Self.shadowPadding
        )
        container.autoresizingMask = [.width, .height]
        contentView = container
    }

    private func styleInputField(_ field: NSTextField, value: String?, placeholder: String) {
        if let value {
            field.stringValue = value
        }
        field.placeholderString = placeholder
        field.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        field.bezelStyle = .roundedBezel
        field.isBezeled = true
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.32)
        field.textColor = LiquidGlassPalette.primaryForeground
        field.lineBreakMode = .byTruncatingHead
        field.usesSingleLineMode = true
        field.isAutomaticTextCompletionEnabled = false
        if #available(macOS 15.2, *) {
            field.allowsWritingTools = false
        }
        field.translatesAutoresizingMaskIntoConstraints = false
        field.heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    private static func makeFlexibleSpacer() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        spacer.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return spacer
    }

    private func makeFieldRow(label: String, control: NSView) -> NSView {
        let labelField = NSTextField(labelWithString: label)
        labelField.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        labelField.textColor = LiquidGlassPalette.secondaryForeground
        labelField.alignment = .right
        labelField.translatesAutoresizingMaskIntoConstraints = false
        labelField.widthAnchor.constraint(equalToConstant: 96).isActive = true

        control.widthAnchor.constraint(equalToConstant: 306).isActive = true

        let row = NSStackView(views: [labelField, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: 412).isActive = true
        return row
    }

    private func makeCheckboxRow(_ checkbox: NSButton) -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(equalToConstant: 96).isActive = true
        spacer.heightAnchor.constraint(equalToConstant: 1).isActive = true

        checkbox.setContentHuggingPriority(.required, for: .horizontal)
        let trailingSpacer = Self.makeFlexibleSpacer()

        let row = NSStackView(views: [spacer, checkbox, trailingSpacer])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: 412).isActive = true
        return row
    }

    @objc internal func toggleSecretVisibility() {
        isSecretVisible.toggle()
        secretKeyField.isSecretVisible = isSecretVisible
        let symbolName = isSecretVisible ? "eye.slash" : "eye"
        revealSecretButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
    }

    @objc private func handleOutputModeToggle(_ sender: NSButton) {
        // 至少保留一种输出方式（直接复制到剪贴板 / 弹窗显示结果），避免勾选全关后识别结果无处输出
        if autoCopyCheckbox.state == .off && showPanelCheckbox.state == .off {
            if sender === autoCopyCheckbox {
                showPanelCheckbox.state = .on
            } else {
                autoCopyCheckbox.state = .on
            }
        }
    }

    @objc internal func saveOCRSettings() {
        let apiKey = apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let secretKey = secretKeyField.secretValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let accessToken = accessTokenField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        let endpoint: BaiduOCREndpoint = endpointPopup.indexOfSelectedItem == 1 ? .accurateBasic : .accurate
        let langIdx = max(0, min(languagePopup.indexOfSelectedItem, Self.languageOptions.count - 1))
        let langCode = Self.languageOptions[langIdx].code

        var updated = initialSettings
        updated.autoCopyResult = (autoCopyCheckbox.state == .on)
        updated.showResultPanel = (showPanelCheckbox.state == .on)
        updated.baidu.endpoint = endpoint
        updated.baidu.apiKey = apiKey
        updated.baidu.secretKey = secretKey
        updated.baidu.accessToken = accessToken
        updated.baidu.languageType = langCode

        if requiresCredentials && !updated.baidu.hasCredentials {
            validationLabel.stringValue = L10n.string(.errorOCRInvalidCredentials)
            validationLabel.isHidden = false
            return
        }

        orderOut(nil)
        close()
        onSave(updated)
    }

    @objc private func dismissOCRSettings() {
        orderOut(nil)
        close()
        onClose()
    }
}

/// 不继承 `NSSecureTextField` 的脱敏密钥输入框：
/// 规避 macOS Password AutoFill（「密码…」浮窗）与 `TextInputMenuAgent` ViewBridge XPC，
/// 同时完整支持盲输脱敏、明文切换、粘贴（⌘V）、复制（⌘C）、剪切（⌘X）与撤销（⌘Z），始终保留真实原始密钥。
@MainActor
public final class MaskedSecretTextField: NSTextField {
    private static let maskBullet = "•"

    private var rawSecret: String = ""

    public var secretValue: String {
        get { rawSecret }
        set {
            rawSecret = newValue
            syncDisplayedText()
        }
    }

    public var isSecretVisible: Bool = false {
        didSet {
            guard oldValue != isSecretVisible else { return }
            syncDisplayedText()
        }
    }

    @discardableResult
    public func applyEdit(in rawRange: NSRange, replacement: String) -> (displayed: String, newCaretLocation: Int) {
        applyEdits(rawRanges: [rawRange], replacements: [replacement])
    }

    @discardableResult
    internal func applyEdits(
        rawRanges: [NSRange],
        replacements: [String]
    ) -> (displayed: String, newCaretLocation: Int) {
        guard rawRanges.count == replacements.count, !rawRanges.isEmpty else {
            let displayed = displayedString(for: rawSecret)
            return (displayed, (displayed as NSString).length)
        }

        let pairs = zip(rawRanges, replacements).sorted { $0.0.location > $1.0.location }
        var mutable = rawSecret as NSString
        for (range, replacement) in pairs {
            let loc = max(0, min(range.location, mutable.length))
            let len = max(0, min(range.length, mutable.length - loc))
            mutable = mutable.replacingCharacters(
                in: NSRange(location: loc, length: len),
                with: replacement
            ) as NSString
        }
        rawSecret = mutable as String

        let earliest = zip(rawRanges, replacements).min { $0.0.location < $1.0.location }
        let rawCaret = (earliest?.0.location ?? 0) + ((earliest?.1 ?? "") as NSString).length
        let clampedCaret = max(0, min(rawCaret, (rawSecret as NSString).length))
        let displayed = displayedString(for: rawSecret)
        if currentEditor() == nil {
            stringValue = displayed
        }
        return (displayed, clampedCaret)
    }

    internal func rawSubstring(in rawRange: NSRange) -> String {
        let ns = rawSecret as NSString
        let loc = max(0, min(rawRange.location, ns.length))
        let len = max(0, min(rawRange.length, ns.length - loc))
        guard len > 0 else { return "" }
        return ns.substring(with: NSRange(location: loc, length: len))
    }

    public override func textDidChange(_ notification: Notification) {
        if isSecretVisible, let editor = currentEditor() {
            rawSecret = editor.string
        }
        super.textDidChange(notification)
    }

    public override func textDidEndEditing(_ notification: Notification) {
        if isSecretVisible, let editor = currentEditor() {
            rawSecret = editor.string
        }
        super.textDidEndEditing(notification)
        let expected = displayedString(for: rawSecret)
        if stringValue != expected {
            stringValue = expected
        }
    }

    private func displayedString(for raw: String) -> String {
        if isSecretVisible {
            return raw
        }
        return String(repeating: Self.maskBullet, count: (raw as NSString).length)
    }

    private func syncDisplayedText() {
        let displayed = displayedString(for: rawSecret)
        if let editor = currentEditor() as? MaskedSecretFieldEditor {
            editor.replaceDisplayedString(displayed, restoringSelection: editor.selectedRange())
        } else {
            stringValue = displayed
        }
    }
}

/// 专用于 `MaskedSecretTextField` 的自定义 Field Editor，负责脱敏态下的键入、粘贴、复制、剪切与撤销。
@MainActor
internal final class MaskedSecretFieldEditor: NSTextView {
    weak var ownerField: MaskedSecretTextField?
    private var isApplyingInternalSync = false

    static func makeFieldEditor() -> MaskedSecretFieldEditor {
        let editor = MaskedSecretFieldEditor(frame: .zero)
        editor.isFieldEditor = true
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.insertionPointColor = LiquidGlassPalette.primaryForeground
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        if #available(macOS 15.0, *) {
            editor.writingToolsBehavior = .none
        }
        return editor
    }

    func replaceDisplayedString(_ displayed: String, restoringSelection selection: NSRange) {
        isApplyingInternalSync = true
        defer { isApplyingInternalSync = false }

        if hasMarkedText() {
            unmarkText()
        }
        let attrs = currentDisplayAttributes()
        textStorage?.beginEditing()
        textStorage?.replaceCharacters(
            in: NSRange(location: 0, length: textStorage?.length ?? 0),
            with: NSAttributedString(string: displayed, attributes: attrs)
        )
        textStorage?.endEditing()

        let maxLen = (displayed as NSString).length
        let clampedLoc = max(0, min(selection.location, maxLen))
        let clampedLen = max(0, min(selection.length, maxLen - clampedLoc))
        setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
    }

    override func shouldChangeText(
        inRanges affectedRanges: [NSValue],
        replacementStrings: [String]?
    ) -> Bool {
        if isApplyingInternalSync {
            return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
        }
        guard let replacementStrings,
              let ownerField,
              !ownerField.isSecretVisible,
              affectedRanges.count == replacementStrings.count
        else {
            return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
        }

        let rawLength = (ownerField.secretValue as NSString).length
        let rawRanges = affectedRanges.map { rawRange(from: $0.rangeValue, rawUTF16Length: rawLength) }
        let sanitized = replacementStrings.map { Self.stripLineBreaks($0) }
        applyMaskedEdits(rawRanges: rawRanges, replacements: sanitized)
        return false
    }

    override func paste(_ sender: Any?) {
        pasteSanitizedPlainText()
    }

    override func pasteAsPlainText(_ sender: Any?) {
        pasteSanitizedPlainText()
    }

    override func copy(_ sender: Any?) {
        guard let ownerField, !ownerField.isSecretVisible else {
            super.copy(sender)
            return
        }
        let rawLength = (ownerField.secretValue as NSString).length
        let range = rawRange(from: selectedRange(), rawUTF16Length: rawLength)
        let text = ownerField.rawSubstring(in: range)
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    override func cut(_ sender: Any?) {
        guard let ownerField, !ownerField.isSecretVisible else {
            super.cut(sender)
            return
        }
        let rawLength = (ownerField.secretValue as NSString).length
        let range = rawRange(from: selectedRange(), rawUTF16Length: rawLength)
        guard range.length > 0 else { return }
        let text = ownerField.rawSubstring(in: range)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        applyMaskedEdits(rawRanges: [range], replacements: [""])
    }

    private func pasteSanitizedPlainText() {
        guard let pasted = NSPasteboard.general.string(forType: .string) else { return }
        let cleaned = Self.stripLineBreaks(pasted)
        if let ownerField, !ownerField.isSecretVisible {
            let rawLength = (ownerField.secretValue as NSString).length
            let range = rawRange(from: selectedRange(), rawUTF16Length: rawLength)
            applyMaskedEdits(rawRanges: [range], replacements: [cleaned])
        } else {
            insertText(cleaned, replacementRange: selectedRange())
        }
    }

    private func applyMaskedEdits(rawRanges: [NSRange], replacements: [String]) {
        guard let ownerField else { return }
        let previousSecret = ownerField.secretValue
        let previousSelection = selectedRange()

        undoManager?.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated {
                editor.restoreSecretSnapshot(previousSecret, selection: previousSelection)
            }
        }

        let (displayed, caret) = ownerField.applyEdits(rawRanges: rawRanges, replacements: replacements)
        replaceDisplayedString(displayed, restoringSelection: NSRange(location: caret, length: 0))
        didChangeText()
    }

    private func restoreSecretSnapshot(_ snapshot: String, selection: NSRange) {
        guard let ownerField else { return }
        let currentSecret = ownerField.secretValue
        let currentSelection = selectedRange()

        undoManager?.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated {
                editor.restoreSecretSnapshot(currentSecret, selection: currentSelection)
            }
        }

        ownerField.secretValue = snapshot
        let maxLen = (ownerField.secretValue as NSString).length
        let loc = max(0, min(selection.location, maxLen))
        let len = max(0, min(selection.length, maxLen - loc))
        setSelectedRange(NSRange(location: loc, length: len))
        didChangeText()
    }

    private func rawRange(from editorRange: NSRange, rawUTF16Length: Int) -> NSRange {
        let marked = markedRange()
        var loc = editorRange.location
        var len = editorRange.length
        if marked.location != NSNotFound, marked.length > 0 {
            let intersection = NSIntersectionRange(editorRange, marked)
            if loc > marked.location {
                loc -= min(marked.length, loc - marked.location)
            }
            len = max(0, len - intersection.length)
        }
        let clampedLoc = max(0, min(loc, rawUTF16Length))
        let clampedLen = max(0, min(len, rawUTF16Length - clampedLoc))
        return NSRange(location: clampedLoc, length: clampedLen)
    }

    private func currentDisplayAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: ownerField?.font ?? font ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: ownerField?.textColor ?? textColor ?? LiquidGlassPalette.primaryForeground,
        ]
    }

    private static func stripLineBreaks(_ value: String) -> String {
        value.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
    }
}
