import AppKit
import CoreGraphics
import Foundation
import os

/// 后台串行拼接处理器：脱离主线程运行匹配与切片拼接，保留最新待处理帧不丢尾帧，并节流生成缩略图。
private final class ScrollStitchWorker: @unchecked Sendable {
    private struct PendingState {
        var isBusy = false
        var latestFrame: CGImage?
        var latestIncludePreview = false
        var latestOnResult: (@Sendable (ScrollStitchFeedback, CGImage?) -> Void)?
    }

    private let queue = DispatchQueue(label: "com.tei.scrollcapture.stitch", qos: .userInitiated)
    private let stateLock = OSAllocatedUnfairLock<PendingState>(initialState: PendingState())
    private let stitcher: ScrollImageStitcher
    private let builder: StitchedCanvasBuilder
    private var lastPreviewTimestamp: CFAbsoluteTime = 0
    private var hasSeededFromLiveStream = false
    private var consecutiveNoOverlapCount = 0

    init(initialFrame: CGImage, scaleFactor: CGFloat, maxHeightPixels: Int) {
        self.stitcher = ScrollImageStitcher(scaleFactor: scaleFactor)
        self.stitcher.seed(with: initialFrame)
        self.builder = StitchedCanvasBuilder(
            initialFrame: initialFrame,
            maxHeightPixels: maxHeightPixels
        )
    }

    func makeInitialPreview() -> CGImage? {
        builder.makePreviewImage()
    }

    /// 接收新一帧：若当前正在拼接则暂存最新一帧，处理完立即无缝衔接最新画面，既防队列积压又不错过滚停尾帧。
    func submit(
        frame: CGImage,
        includePreview: Bool,
        onResult: @escaping @Sendable (ScrollStitchFeedback, CGImage?) -> Void
    ) {
        let shouldLaunch = stateLock.withLock { state -> Bool in
            if state.isBusy {
                state.latestFrame = frame
                state.latestIncludePreview = includePreview
                state.latestOnResult = onResult
                return false
            }
            state.isBusy = true
            return true
        }
        guard shouldLaunch else { return }

        queue.async { [weak self] in
            self?.drainLoop(
                initialFrame: frame,
                includePreview: includePreview,
                onResult: onResult
            )
        }
    }

    private func drainLoop(
        initialFrame: CGImage,
        includePreview: Bool,
        onResult: @escaping @Sendable (ScrollStitchFeedback, CGImage?) -> Void
    ) {
        var currentFrame: CGImage? = initialFrame
        var currentIncludePreview = includePreview
        var currentOnResult: (@Sendable (ScrollStitchFeedback, CGImage?) -> Void)? = onResult

        while let frame = currentFrame, let callback = currentOnResult {
            processSingleFrame(frame: frame, includePreview: currentIncludePreview, onResult: callback)

            let next: (CGImage, Bool, @Sendable (ScrollStitchFeedback, CGImage?) -> Void)? = stateLock.withLock { state in
                if let pending = state.latestFrame, let pendingCallback = state.latestOnResult {
                    let previewFlag = state.latestIncludePreview
                    state.latestFrame = nil
                    state.latestOnResult = nil
                    return (pending, previewFlag, pendingCallback)
                }
                state.isBusy = false
                return nil
            }
            if let next {
                currentFrame = next.0
                currentIncludePreview = next.1
                currentOnResult = next.2
            } else {
                currentFrame = nil
                currentOnResult = nil
            }
        }
    }

    private func processSingleFrame(
        frame: CGImage,
        includePreview: Bool,
        onResult: @escaping @Sendable (ScrollStitchFeedback, CGImage?) -> Void
    ) {
        // 收到 SCStream 首个实时帧时无缝校准基准，彻底消除冻结截图与实时流之间的色差/窗口焦点差
        if !hasSeededFromLiveStream {
            hasSeededFromLiveStream = true
            consecutiveNoOverlapCount = 0
            stitcher.seed(with: frame)
            builder.replaceInitialFrameIfUnstitched(frame)
            let preview = includePreview ? builder.makePreviewImage() : nil
            onResult(.idle, preview)
            return
        }

        if builder.hasReachedMaxHeight {
            onResult(
                .reachedMaxHeight(totalWidth: builder.width, totalHeight: builder.totalHeight),
                nil
            )
            return
        }

        switch stitcher.match(next: frame) {
        case .noChange:
            consecutiveNoOverlapCount = 0
            onResult(.noChange, nil)
        case .noOverlap:
            // 连续 3 帧确认完全无重叠才提示「滚动过快」，避免单次极快滑动瞬间误报
            consecutiveNoOverlapCount += 1
            if consecutiveNoOverlapCount >= 3 {
                onResult(.scrolledTooFast, nil)
            } else {
                onResult(.noChange, nil)
            }
        case .matched(let decision):
            consecutiveNoOverlapCount = 0
            let added = builder.append(frame: frame, decision: decision)
            guard added > 0 else {
                if builder.hasReachedMaxHeight {
                    onResult(
                        .reachedMaxHeight(totalWidth: builder.width, totalHeight: builder.totalHeight),
                        nil
                    )
                } else {
                    onResult(.noChange, nil)
                }
                return
            }

            var preview: CGImage?
            if includePreview {
                let now = CFAbsoluteTimeGetCurrent()
                if now - lastPreviewTimestamp >= 0.08 {
                    preview = builder.makePreviewImage()
                    lastPreviewTimestamp = now
                }
            }

            if builder.hasReachedMaxHeight {
                onResult(
                    .reachedMaxHeight(totalWidth: builder.width, totalHeight: builder.totalHeight),
                    preview ?? (includePreview ? builder.makePreviewImage() : nil)
                )
            } else {
                onResult(
                    .stitched(
                        deltaPixels: added,
                        totalWidth: builder.width,
                        totalHeight: builder.totalHeight
                    ),
                    preview
                )
            }
        }
    }

    func finalizeImage(cornerRadiusPixels: CGFloat) async -> CGImage? {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                let finalImage = self?.builder.finalizeImage(cornerRadiusPixels: cornerRadiusPixels)
                continuation.resume(returning: finalImage)
            }
        }
    }
}

/// 长截屏会话总协调器：串联高亮选区框、侧边实时预览、悬浮控制栏、SCStream 流与可选自动滚动。
@MainActor
public final class ScrollCaptureCoordinator {
    public private(set) var isActive = false

    private let streamService: ScrollFrameStreamService
    private let accessibilityChecker: AccessibilityPermissionChecker
    private let alertPresenter: AlertPresenter
    private let autoScrollDriver: AutoScrollDriver

    private var activeRequest: ScrollCaptureRequest?
    private var worker: ScrollStitchWorker?
    private var framePanel: ScrollRegionFramePanel?
    private var previewPanel: ScrollPreviewPanel?
    private var controlBarPanel: ScrollControlBarPanel?
    private var completionHandler: ((ScrollCaptureOutcome) -> Void)?
    private var isFinalizing = false

    public init(
        streamService: ScrollFrameStreamService = ScrollFrameStreamService(),
        accessibilityChecker: AccessibilityPermissionChecker = AccessibilityPermissionChecker(),
        alertPresenter: AlertPresenter = AlertPresenter(),
        autoScrollDriver: AutoScrollDriver = AutoScrollDriver()
    ) {
        self.streamService = streamService
        self.accessibilityChecker = accessibilityChecker
        self.alertPresenter = alertPresenter
        self.autoScrollDriver = autoScrollDriver
    }

    public func start(
        request: ScrollCaptureRequest,
        completion: @escaping (ScrollCaptureOutcome) -> Void
    ) {
        cancel()

        isActive = true
        isFinalizing = false
        activeRequest = request
        completionHandler = completion

        let scale = request.displayTarget.scaleFactor
        let worker = ScrollStitchWorker(
            initialFrame: request.initialFrame,
            scaleFactor: scale,
            maxHeightPixels: request.settings.maxHeightPixels
        )
        self.worker = worker

        // 若处于正圆模式，长截屏自动归零圆角；保留柔和圆角到最终长图四角
        let effectiveCornerRadius = Self.resolvedCornerRadius(for: request.selection)

        let framePanel = ScrollRegionFramePanel(
            captureRectInScreen: request.selection.rectInScreen,
            cornerRadius: effectiveCornerRadius
        )
        framePanel.orderFrontRegardless()
        self.framePanel = framePanel

        var excludedIDs: Set<CGWindowID> = [CGWindowID(framePanel.windowNumber)]

        if request.settings.showLivePreview {
            let previewPanel = ScrollPreviewPanel(
                captureRectInScreen: request.selection.rectInScreen,
                screenFrame: request.displayTarget.frame
            )
            previewPanel.update(
                pixelWidth: request.initialFrame.width,
                pixelHeight: request.initialFrame.height,
                previewImage: worker.makeInitialPreview(),
                hint: L10n.string(.scrollHintManual)
            )
            previewPanel.orderFrontRegardless()
            self.previewPanel = previewPanel
            excludedIDs.insert(CGWindowID(previewPanel.windowNumber))
        }

        let controlBar = ScrollControlBarPanel(
            captureRectInScreen: request.selection.rectInScreen,
            screenFrame: request.displayTarget.frame,
            callbacks: ScrollControlBarPanel.Callbacks(
                onToggleAutoScroll: { [weak self] in self?.toggleAutoScroll() },
                onPin: { [weak self] in self?.finish(with: .pinToScreen) },
                onCopy: { [weak self] in self?.finish(with: .copyImage) },
                onCancel: { [weak self] in self?.cancel() }
            )
        )
        controlBar.orderFrontRegardless()
        self.controlBarPanel = controlBar
        excludedIDs.insert(CGWindowID(controlBar.windowNumber))

        autoScrollDriver.onStopped = { [weak self] reason in
            self?.handleAutoScrollStopped(reason)
        }

        let showPreview = request.settings.showLivePreview
        let deliverFeedback: @Sendable (ScrollStitchFeedback, CGImage?) -> Void = { [weak self] feedback, preview in
            Task { @MainActor [weak self] in
                self?.handleStitchFeedback(feedback, previewImage: preview)
            }
        }
        let handleStreamFailure: @Sendable (Error) -> Void = { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                self.cancel()
                self.alertPresenter.showError(
                    title: L10n.string(.errorCaptureFailedTitle),
                    message: error.localizedDescription
                )
            }
        }

        Task { [weak self] in
            // 留 90ms 让选区遮罩完全退出屏幕合成器后再接入 SCStream，避免首帧拍到退场残影
            try? await Task.sleep(for: .milliseconds(90))
            guard let self, self.isActive else { return }
            do {
                try await self.streamService.start(
                    displayTarget: request.displayTarget,
                    selection: request.selection,
                    excludingWindowIDs: excludedIDs,
                    onFrame: { frame in
                        worker.submit(frame: frame, includePreview: showPreview, onResult: deliverFeedback)
                    },
                    onError: handleStreamFailure
                )
            } catch {
                guard self.isActive else { return }
                self.cancel()
                self.alertPresenter.showError(
                    title: L10n.string(.errorCaptureFailedTitle),
                    message: error.localizedDescription
                )
            }
        }
    }

    public func cancel() {
        guard isActive || framePanel != nil || previewPanel != nil || controlBarPanel != nil else {
            return
        }
        let callback = completionHandler
        cleanupSession()
        callback?(.cancelled)
    }

    private func finish(with action: CaptureAction) {
        guard isActive, !isFinalizing, let request = activeRequest, let worker else { return }
        isFinalizing = true
        autoScrollDriver.stop(reason: nil)

        let cornerPx = Self.resolvedCornerRadius(for: request.selection) * request.displayTarget.scaleFactor
        let callback = completionHandler

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.streamService.stop()
            let finalImage = await worker.finalizeImage(cornerRadiusPixels: cornerPx)
            self.cleanupSession()
            if let finalImage {
                callback?(.completed(finalImage, action))
            } else {
                callback?(.cancelled)
            }
        }
    }

    private func toggleAutoScroll() {
        guard isActive, let request = activeRequest else { return }

        if autoScrollDriver.isRunning {
            autoScrollDriver.stop(reason: .manualPause)
            return
        }

        guard accessibilityChecker.isTrusted() else {
            accessibilityChecker.requestPrompt()
            alertPresenter.showAccessibilityPermissionRequired { [weak self] in
                self?.accessibilityChecker.openSystemSettings()
            }
            return
        }

        framePanel?.setAutoScrolling(true)
        controlBarPanel?.setAutoScrolling(true)
        previewPanel?.update(
            pixelWidth: request.initialFrame.width,
            pixelHeight: currentDisplayedHeight,
            previewImage: nil,
            hint: L10n.string(.scrollHintAutoScrolling)
        )

        autoScrollDriver.start(
            captureRectInScreen: request.selection.rectInScreen,
            stepRatio: request.settings.autoScrollStepRatio,
            intervalMs: request.settings.autoScrollIntervalMs
        )
    }

    private var currentDisplayedWidth: Int {
        lastKnownWidth > 0 ? lastKnownWidth : (activeRequest?.initialFrame.width ?? 0)
    }

    private var currentDisplayedHeight: Int {
        lastKnownHeight > 0 ? lastKnownHeight : (activeRequest?.initialFrame.height ?? 0)
    }

    private var lastKnownWidth = 0
    private var lastKnownHeight = 0
    private var isShowingTooFastWarning = false

    private func handleStitchFeedback(_ feedback: ScrollStitchFeedback, previewImage: CGImage?) {
        guard isActive, !isFinalizing else { return }

        switch feedback {
        case .idle:
            isShowingTooFastWarning = false
            if let previewImage {
                previewPanel?.update(
                    pixelWidth: currentDisplayedWidth,
                    pixelHeight: currentDisplayedHeight,
                    previewImage: previewImage,
                    hint: autoScrollDriver.isRunning
                        ? L10n.string(.scrollHintAutoScrolling)
                        : L10n.string(.scrollHintManual),
                    isWarning: false
                )
            }
        case .noChange:
            // 用户回滚回有效重叠区后立刻清除黄色「滚动过快」警告，给出清晰恢复反馈
            if isShowingTooFastWarning {
                isShowingTooFastWarning = false
                previewPanel?.update(
                    pixelWidth: currentDisplayedWidth,
                    pixelHeight: currentDisplayedHeight,
                    previewImage: nil,
                    hint: autoScrollDriver.isRunning
                        ? L10n.string(.scrollHintAutoScrolling)
                        : L10n.string(.scrollHintManual),
                    isWarning: false
                )
            }
        case .stitched(let delta, let w, let h):
            isShowingTooFastWarning = false
            lastKnownWidth = w
            lastKnownHeight = h
            autoScrollDriver.notifyStitchedProgress(deltaPixels: delta)
            framePanel?.pulseStitchFeedback()
            let hint = autoScrollDriver.isRunning
                ? L10n.string(.scrollHintAutoScrolling)
                : L10n.string(.scrollHintManual)
            previewPanel?.update(
                pixelWidth: w,
                pixelHeight: h,
                previewImage: previewImage,
                hint: hint,
                isWarning: false
            )
        case .scrolledTooFast:
            isShowingTooFastWarning = true
            previewPanel?.update(
                pixelWidth: currentDisplayedWidth,
                pixelHeight: currentDisplayedHeight,
                previewImage: nil,
                hint: L10n.string(.scrollHintTooFast),
                isWarning: true
            )
        case .reachedMaxHeight(let w, let h):
            isShowingTooFastWarning = false
            lastKnownWidth = w
            lastKnownHeight = h
            autoScrollDriver.stop(reason: .reachedMaxHeight)
            previewPanel?.update(
                pixelWidth: w,
                pixelHeight: h,
                previewImage: previewImage,
                hint: L10n.string(.scrollHintMaxHeight),
                isWarning: true
            )
        }
    }

    private func handleAutoScrollStopped(_ reason: AutoScrollStopReason) {
        framePanel?.setAutoScrolling(false)
        controlBarPanel?.setAutoScrolling(false)

        let hint: String
        let isWarning: Bool
        switch reason {
        case .reachedBottom:
            hint = L10n.string(.scrollHintReachedBottom)
            isWarning = false
        case .reachedMaxHeight:
            hint = L10n.string(.scrollHintMaxHeight)
            isWarning = true
        case .manualPause, .userInterrupted:
            hint = L10n.string(.scrollHintManual)
            isWarning = false
        }

        previewPanel?.update(
            pixelWidth: currentDisplayedWidth,
            pixelHeight: currentDisplayedHeight,
            previewImage: nil,
            hint: hint,
            isWarning: isWarning
        )
    }

    private func cleanupSession() {
        isActive = false
        isFinalizing = false
        autoScrollDriver.stop(reason: nil)
        autoScrollDriver.onStopped = nil
        completionHandler = nil
        activeRequest = nil
        worker = nil
        lastKnownWidth = 0
        lastKnownHeight = 0
        isShowingTooFastWarning = false

        let panels: [NSPanel?] = [framePanel, previewPanel, controlBarPanel]
        framePanel = nil
        previewPanel = nil
        controlBarPanel = nil
        for panel in panels {
            panel?.orderOut(nil)
            panel?.close()
        }

        let service = streamService
        Task {
            await service.stop()
        }
    }

    private static func resolvedCornerRadius(for selection: CaptureSelection) -> CGFloat {
        let minSide = min(selection.rectInView.width, selection.rectInView.height)
        guard minSide > 0 else { return 0 }
        // 若用户在选区阶段调成了正圆形（接近 minSide/2），长截屏自动归零避免超长图被裁成胶囊
        if selection.cornerRadiusInView >= minSide * 0.45 {
            return 0
        }
        return selection.cornerRadiusInView
    }
}
