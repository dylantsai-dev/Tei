import CoreGraphics
import CoreMedia
import Foundation
import os

/// 单个 60Hz 光标遥测样本（时间已与原片视频相对时间严格对齐，坐标为归一化左下原点 `[0, 1] × [0, 1]`）。
public struct CursorTelemetrySample: Sendable, Equatable {
    public let time: TimeInterval
    public let position: CGPoint

    public init(time: TimeInterval, position: CGPoint) {
        self.time = time
        self.position = position
    }
}

/// 单个全局鼠标点击遥测事件。
public struct ClickTelemetryEvent: Sendable, Equatable {
    public let time: TimeInterval
    public let position: CGPoint
    public let kind: RecordingClickKind

    public init(time: TimeInterval, position: CGPoint, kind: RecordingClickKind) {
        self.time = time
        self.position = position
        self.kind = kind
    }
}

/// 录制期间用户手动触发的镜头干预指令（如在智能跟拍模式下仍手动按 `⌥Z` / `⌥=` / `⌥-`）。
public enum ManualZoomAction: Sendable, Equatable {
    case toggle
    case adjust(CGFloat)
}

public struct ManualZoomCue: Sendable, Equatable {
    public let time: TimeInterval
    public let position: CGPoint?
    public let action: ManualZoomAction

    public init(time: TimeInterval, position: CGPoint?, action: ManualZoomAction) {
        self.time = time
        self.position = position
        self.action = action
    }
}

/// 一段完整录屏的不可变遥测轨迹包，供「事后诸葛亮」自动导播引擎 `RecordingAutoDirector` 全局分析。
public struct RecordingTelemetryLog: Sendable, Equatable {
    public let cursorSamples: [CursorTelemetrySample]
    public let clickEvents: [ClickTelemetryEvent]
    public let manualZoomCues: [ManualZoomCue]

    public init(
        cursorSamples: [CursorTelemetrySample] = [],
        clickEvents: [ClickTelemetryEvent] = [],
        manualZoomCues: [ManualZoomCue] = []
    ) {
        self.cursorSamples = cursorSamples
        self.clickEvents = clickEvents
        self.manualZoomCues = manualZoomCues
    }
}

/// 极轻量 60Hz 录屏轨迹采集器（全程在后台专用队列零锁竞争采样，每分钟仅占 ~70 KB 内存）：
/// - 共享 `VideoAssetWriter.currentMediaTimeSeconds(forHostTime:)` 暂停补偿媒体时钟，保证指针/点击与视频帧亚毫秒级对齐；
/// - 内置底层 HID 左右键上升沿检测（`CGEventSource.buttonState`）作为零权限点击兜底，并与全局事件监听智能去重，确保高速跨应用操作绝不漏点。
public final class RecordingTelemetryRecorder: @unchecked Sendable {
    private struct Storage {
        var cursorSamples: [CursorTelemetrySample] = []
        var clickEvents: [ClickTelemetryEvent] = []
        var manualZoomCues: [ManualZoomCue] = []
        var isPaused: Bool = false
    }

    private let sampleQueue = DispatchQueue(
        label: "com.tei.recording.telemetry",
        qos: .userInitiated
    )
    private let storageLock = OSAllocatedUnfairLock<Storage>(initialState: Storage())

    private var timer: DispatchSourceTimer?
    private var captureRectInScreen: CGRect = .zero
    private var ignoredControlBarRect: CGRect = .zero
    private var primaryDisplayHeight: CGFloat = 0
    private var mediaTimeProvider: (@Sendable (CMTime) -> TimeInterval?)?
    private var prevLeftButtonDown = false
    private var prevRightButtonDown = false
    private var minSampleSpacingSeconds: TimeInterval = 0.004

    public init() {}

    public func start(
        captureRectInScreen: CGRect,
        ignoredControlBarRect: CGRect = .zero,
        sampleRateHz: Int = 60,
        mediaTimeProvider: @escaping @Sendable (CMTime) -> TimeInterval?
    ) {
        stopAndDrainTimer()
        storageLock.withLock { s in
            s.cursorSamples.removeAll(keepingCapacity: true)
            s.clickEvents.removeAll(keepingCapacity: true)
            s.manualZoomCues.removeAll(keepingCapacity: true)
            s.isPaused = false
        }

        let rect = captureRectInScreen.standardized
        let ignored = ignoredControlBarRect.standardized
        let mainHeight = CGDisplayBounds(CGMainDisplayID()).height
        let resolvedHz = min(max(sampleRateHz, 30), 120)
        let intervalUs = max(4_000, Int((1_000_000.0 / Double(resolvedHz)).rounded()))
        let leewayUs = resolvedHz >= 120 ? 500 : 2_000
        let minSpacing = (resolvedHz >= 120) ? 0.0025 : 0.004

        sampleQueue.sync {
            self.captureRectInScreen = rect
            self.ignoredControlBarRect = ignored
            self.primaryDisplayHeight = mainHeight
            self.mediaTimeProvider = mediaTimeProvider
            self.minSampleSpacingSeconds = minSpacing
            self.prevLeftButtonDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
            self.prevRightButtonDown = CGEventSource.buttonState(.combinedSessionState, button: .right)

            let t = DispatchSource.makeTimerSource(queue: self.sampleQueue)
            t.schedule(
                deadline: .now(),
                repeating: .microseconds(intervalUs),
                leeway: .microseconds(leewayUs)
            )
            t.setEventHandler { [weak self] in
                self?.sampleCursorOnceLocked()
            }
            self.timer = t
            t.resume()
        }
    }

    public func setPaused(_ paused: Bool) {
        storageLock.withLock { $0.isPaused = paused }
    }

    public func recordClick(
        normalizedPoint: CGPoint,
        kind: RecordingClickKind,
        atHostTime hostTime: CMTime = CMClockGetTime(CMClockGetHostTimeClock())
    ) {
        guard let mediaTime = resolveMediaTime(forHostTime: hostTime) else { return }
        appendClickDeduplicated(time: mediaTime, normalizedPoint: normalizedPoint, kind: kind)
    }

    public func recordManualZoomCue(
        action: ManualZoomAction,
        normalizedCursor: CGPoint?,
        atHostTime hostTime: CMTime = CMClockGetTime(CMClockGetHostTimeClock())
    ) {
        guard let mediaTime = resolveMediaTime(forHostTime: hostTime) else { return }
        let pos = normalizedCursor.map(Self.clampUnit)
        storageLock.withLock { s in
            guard !s.isPaused else { return }
            s.manualZoomCues.append(ManualZoomCue(time: mediaTime, position: pos, action: action))
        }
    }

    /// 停止采样并按时间严格升序导出完整遥测日志。
    public func finish() -> RecordingTelemetryLog {
        stopAndDrainTimer()
        return storageLock.withLock { s in
            let sortedCursor = s.cursorSamples.sorted { $0.time < $1.time }
            let sortedClicks = s.clickEvents.sorted { $0.time < $1.time }
            let sortedCues = s.manualZoomCues.sorted { $0.time < $1.time }
            s.cursorSamples.removeAll()
            s.clickEvents.removeAll()
            s.manualZoomCues.removeAll()
            return RecordingTelemetryLog(
                cursorSamples: sortedCursor,
                clickEvents: sortedClicks,
                manualZoomCues: sortedCues
            )
        }
    }

    public func cancel() {
        stopAndDrainTimer()
        storageLock.withLock { s in
            s.cursorSamples.removeAll()
            s.clickEvents.removeAll()
            s.manualZoomCues.removeAll()
            s.isPaused = false
        }
    }

    private func resolveMediaTime(forHostTime hostTime: CMTime) -> TimeInterval? {
        var provider: (@Sendable (CMTime) -> TimeInterval?)?
        sampleQueue.sync {
            provider = self.mediaTimeProvider
        }
        return provider?(hostTime)
    }

    private func appendClickDeduplicated(time mediaTime: TimeInterval, normalizedPoint: CGPoint, kind: RecordingClickKind) {
        let clamped = Self.clampUnit(normalizedPoint)
        storageLock.withLock { s in
            guard !s.isPaused else { return }
            // 与 HID 上升沿兜底通道去重（90ms 内同键视为同一次真实点击，保留更早捕获的精准瞬时坐标）
            if let last = s.clickEvents.last,
               last.kind == kind,
               abs(mediaTime - last.time) < 0.09 {
                return
            }
            s.clickEvents.append(ClickTelemetryEvent(time: mediaTime, position: clamped, kind: kind))
            s.cursorSamples.append(CursorTelemetrySample(time: mediaTime, position: clamped))
        }
    }

    private func sampleCursorOnceLocked() {
        let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
        guard let provider = mediaTimeProvider,
              let mediaTime = provider(hostTime)
        else {
            return
        }
        guard let quartzLoc = CGEvent(source: nil)?.location else { return }
        let cocoaPt = CGPoint(x: quartzLoc.x, y: primaryDisplayHeight - quartzLoc.y)

        let leftDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
        let rightDown = CGEventSource.buttonState(.combinedSessionState, button: .right)
        let leftRising = leftDown && !prevLeftButtonDown
        let rightRising = rightDown && !prevRightButtonDown
        prevLeftButtonDown = leftDown
        prevRightButtonDown = rightDown

        guard let normalized = RecordingInputMonitor.normalize(screenPoint: cocoaPt, in: captureRectInScreen) else {
            return
        }

        let spacing = minSampleSpacingSeconds
        storageLock.withLock { s in
            guard !s.isPaused else { return }
            if let last = s.cursorSamples.last, mediaTime <= last.time + spacing {
                return
            }
            s.cursorSamples.append(CursorTelemetrySample(time: mediaTime, position: normalized))
        }

        // 零权限 HID 点击兜底：若目标应用吞掉全局 NSEvent 点击监听，此处仍可在 <=16ms 内精准补录（排除控制条区域）
        let isOverControlBar = !ignoredControlBarRect.isEmpty && ignoredControlBarRect.contains(cocoaPt)
        if !isOverControlBar {
            if leftRising {
                appendClickDeduplicated(time: mediaTime, normalizedPoint: normalized, kind: .left)
            } else if rightRising {
                appendClickDeduplicated(time: mediaTime, normalizedPoint: normalized, kind: .right)
            }
        }
    }

    private func stopAndDrainTimer() {
        sampleQueue.sync {
            timer?.setEventHandler {}
            timer?.cancel()
            timer = nil
            mediaTimeProvider = nil
            prevLeftButtonDown = false
            prevRightButtonDown = false
        }
    }

    private static func clampUnit(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0.0), 1.0), y: min(max(p.y, 0.0), 1.0))
    }
}
