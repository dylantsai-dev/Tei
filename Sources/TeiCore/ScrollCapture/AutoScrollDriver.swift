import AppKit
import CoreGraphics
import Foundation

public enum AutoScrollStopReason: Sendable, Equatable {
    case manualPause
    case reachedBottom
    case userInterrupted
    case reachedMaxHeight
}

/// 可选自动滚动驱动器：
/// - 启动时将鼠标移至选区中心（默认滚动中心），并解除 CGWarp 的 250ms 输入冻结；
/// - 滚动过程中若用户在选区框内微调光标位置，会跟随光标实时滚对应分栏（适配微信/浏览器分栏窗口）；
/// - 一旦用户将鼠标移出选区框、按下鼠标按键、触发触底（连续 7 拍无新增内容）或达到最大高度，立即自动停止。
@MainActor
public final class AutoScrollDriver {
    public private(set) var isRunning = false
    public var onStopped: ((AutoScrollStopReason) -> Void)?

    private var tickTimer: Timer?
    private var guardTimer: Timer?
    private var pulseTasks: [DispatchWorkItem] = []

    private var captureRectInScreen: CGRect = .zero
    private var guardActiveAfter: CFAbsoluteTime = 0
    private var stepPixels: Int = 240
    private var stagnantTicks = 0
    private var hadGrowthSinceLastTick = false
    private let maxStagnantTicks = 7

    public init() {}

    public func start(
        captureRectInScreen: CGRect,
        stepRatio: Double,
        intervalMs: Int
    ) {
        stop(reason: nil)

        self.captureRectInScreen = captureRectInScreen

        // 默认滚动中心点：选区几何中心 (midX, midY)
        let centerAppKit = CGPoint(x: captureRectInScreen.midX, y: captureRectInScreen.midY)
        if let quartzPoint = Self.appKitToQuartzPoint(centerAppKit) {
            CGWarpMouseCursorPosition(quartzPoint)
            // 立即恢复指针关联，消除 CGWarpMouseCursorPosition 默认 250ms 的事件抑制
            CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
        }

        let clampedRatio = min(max(stepRatio, 0.2), 0.65)
        let rawStep = captureRectInScreen.height * clampedRatio
        stepPixels = Int(min(max(rawStep, 110), 420).rounded())

        stagnantTicks = 0
        hadGrowthSinceLastTick = true
        isRunning = true

        // 留出 300ms 宽限期，确保光标落稳且按钮点击释放后再开始检测用户移出选区
        guardActiveAfter = CFAbsoluteTimeGetCurrent() + 0.30

        // 等 60ms 让光标在 WindowServer 落稳进选区中心后再发第一拍，避免首拍打在底部控制栏上
        let initialBurst = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.sendSmoothScrollBurst()
            }
        }
        pulseTasks.append(initialBurst)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(60), execute: initialBurst)

        let interval = Double(max(120, min(intervalMs, 800))) / 1000.0
        tickTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.handleTick()
            }
        }

        // 每 60ms 检查用户是否将鼠标移出选区或按下按键
        guardTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkUserInterrupt()
            }
        }
    }

    public func notifyStitchedProgress(deltaPixels: Int) {
        guard isRunning, deltaPixels > 0 else { return }
        hadGrowthSinceLastTick = true
        stagnantTicks = 0
    }

    public func stop(reason: AutoScrollStopReason?) {
        let wasRunning = isRunning
        isRunning = false

        tickTimer?.invalidate()
        tickTimer = nil
        guardTimer?.invalidate()
        guardTimer = nil
        pulseTasks.forEach { $0.cancel() }
        pulseTasks.removeAll()

        if wasRunning, let reason {
            onStopped?(reason)
        }
    }

    private func handleTick() {
        guard isRunning else { return }
        checkUserInterrupt()
        guard isRunning else { return }

        if hadGrowthSinceLastTick {
            hadGrowthSinceLastTick = false
            stagnantTicks = 0
        } else {
            stagnantTicks += 1
            if stagnantTicks >= maxStagnantTicks {
                stop(reason: .reachedBottom)
                return
            }
        }

        sendSmoothScrollBurst()
    }

    private func checkUserInterrupt() {
        guard isRunning, CFAbsoluteTimeGetCurrent() >= guardActiveAfter else { return }
        if NSEvent.pressedMouseButtons != 0 {
            stop(reason: .userInterrupted)
            return
        }
        // 光标保持在选区内（含 12pt 边缘容差）允许用户自由微调指向不同分栏；移出选区则立刻暂停
        let allowedZone = captureRectInScreen.insetBy(dx: -12, dy: -12)
        if !allowedZone.contains(NSEvent.mouseLocation) {
            stop(reason: .userInterrupted)
        }
    }

    /// 将单拍总位移拆成 3 个间隔 22ms 的小脉冲，滚动更顺滑且利于 SCStream 捕获清晰过渡帧。
    private func sendSmoothScrollBurst() {
        pulseTasks.forEach { $0.cancel() }
        pulseTasks.removeAll()

        let chunks = 3
        let perChunk = max(16, stepPixels / chunks)
        for i in 0..<chunks {
            let item = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    guard let self, self.isRunning else { return }
                    Self.postPixelScroll(deltaY: -perChunk)
                }
            }
            pulseTasks.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(i * 22), execute: item)
        }
    }

    private static func postPixelScroll(deltaY: Int) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 1,
            wheel1: Int32(deltaY),
            wheel2: 0,
            wheel3: 0
        ) else {
            return
        }
        if let loc = appKitToQuartzPoint(NSEvent.mouseLocation) {
            event.location = loc
        }
        event.post(tap: .cghidEventTap)
    }

    private static func appKitToQuartzPoint(_ appKitPoint: CGPoint) -> CGPoint? {
        // AppKit 主屏（原点为 0,0 的屏）高度用于转换到 Quartz 左上原点全局坐标
        guard let primaryScreen = NSScreen.screens.first(where: { $0.frame.origin == .zero })
            ?? NSScreen.screens.first
        else {
            return nil
        }
        return CGPoint(x: appKitPoint.x, y: primaryScreen.frame.height - appKitPoint.y)
    }
}
