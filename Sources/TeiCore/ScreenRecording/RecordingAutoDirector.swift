import CoreGraphics
import Foundation

/// 离线精修单帧渲染所需的完整导演指令（归一化左下原点坐标，与 `CIImage` 严格对齐）。
public struct DirectedFrameState: Sendable, Equatable {
    /// 严格钳制在 `[0, 1] × [0, 1]` 内的裁剪视口（零黑边）
    public let viewportNormalized: CGRect
    /// 当前平滑缩放倍率（`>= 1.0`）
    public let currentZoom: CGFloat
    /// 经相位提前解析弹簧平滑且点击精准锚定的光标归一化坐标（关闭光标或无样本时为 `nil`）
    public let cursorNormalized: CGPoint?
    /// 点击瞬间的微按压缩放系数（`0.84...1.0`，常态 `1.0`）
    public let cursorPressScale: CGFloat
    /// 当前时刻活跃的点击波纹列表
    public let ripples: [RecordingRippleSnapshot]
    /// 镜头视口中心的归一化瞬时移动速度（每秒屏幕宽/高比），供 GPU 施加极轻微推镜动态模糊
    public let panVelocityNormalized: CGVector

    public init(
        viewportNormalized: CGRect,
        currentZoom: CGFloat,
        cursorNormalized: CGPoint?,
        cursorPressScale: CGFloat = 1.0,
        ripples: [RecordingRippleSnapshot] = [],
        panVelocityNormalized: CGVector = .zero
    ) {
        self.viewportNormalized = viewportNormalized
        self.currentZoom = currentZoom
        self.cursorNormalized = cursorNormalized
        self.cursorPressScale = cursorPressScale
        self.ripples = ripples
        self.panVelocityNormalized = panVelocityNormalized
    }
}

/// 解析解阻尼弹簧仿真器（参考 Cap `SpringMassDamperSimulation`，无欧拉积分漂移，任意步长精确收敛）：
/// 支持临界阻尼、过阻尼与欠阻尼闭式解析解，切目标时完整继承当前速度，绝不出现加速度突变或顿挫。
public struct AnalyticSpring1D: Sendable, Equatable {
    public var stiffness: Double
    public var damping: Double
    public var mass: Double
    public var position: Double
    public var velocity: Double

    public init(
        stiffness: Double,
        damping: Double,
        mass: Double = 1.0,
        position: Double = 0.0,
        velocity: Double = 0.0
    ) {
        self.stiffness = max(1e-3, stiffness)
        self.damping = max(0.0, damping)
        self.mass = max(1e-3, mass)
        self.position = position
        self.velocity = velocity
    }

    public mutating func step(towards target: Double, dt: Double) {
        guard dt > 0 else { return }
        let disp = position - target
        if abs(disp) < 1e-6 && abs(velocity) < 1e-5 {
            position = target
            velocity = 0.0
            return
        }

        let omega0 = sqrt(stiffness / mass)
        let zeta = damping / (2.0 * sqrt(stiffness * mass))
        let newDisp: Double
        let newVel: Double

        if abs(zeta - 1.0) <= 0.01 {
            // 临界阻尼闭式解：最快收敛、严格零过冲
            let decay = exp(-omega0 * dt)
            let b = velocity + omega0 * disp
            newDisp = decay * (disp + b * dt)
            newVel = decay * (velocity - omega0 * b * dt)
        } else if zeta > 1.01 {
            // 过阻尼闭式解：零过冲柔顺收口
            let root = sqrt(zeta * zeta - 1.0)
            let s1 = -omega0 * (zeta - root)
            let s2 = -omega0 * (zeta + root)
            let denom = s2 - s1
            if abs(denom) < 1e-9 {
                let decay = exp(-omega0 * dt)
                let b = velocity + omega0 * disp
                newDisp = decay * (disp + b * dt)
                newVel = decay * (velocity - omega0 * b * dt)
            } else {
                let c2 = (velocity - s1 * disp) / denom
                let c1 = disp - c2
                let e1 = exp(s1 * dt)
                let e2 = exp(s2 * dt)
                newDisp = c1 * e1 + c2 * e2
                newVel = c1 * s1 * e1 + c2 * s2 * e2
            }
        } else {
            // 欠阻尼闭式解
            let omegaD = max(1e-4, omega0 * sqrt(max(0.0, 1.0 - zeta * zeta)))
            let decay = exp(-zeta * omega0 * dt)
            let a = disp
            let b = (velocity + disp * zeta * omega0) / omegaD
            let cTerm = cos(omegaD * dt)
            let sTerm = sin(omegaD * dt)
            newDisp = decay * (a * cTerm + b * sTerm)
            newVel = decay * ((b * omegaD - a * zeta * omega0) * cTerm - (a * omegaD + b * zeta * omega0) * sTerm)
        }

        position = target + newDisp
        velocity = newVel
    }
}

/// 预积分完成的离线电影镜头时间线（125Hz / 8ms 步进，O(1) 任意时间戳查表）。
public struct RecordingCameraTimeline: Sendable {
    public struct BakedFrame: Sendable {
        public let viewport: CGRect
        public let zoom: CGFloat
        public let cursor: CGPoint?
        public let panVelocity: CGVector
    }

    public let duration: TimeInterval
    public let sampleRate: Double
    public let frames: [BakedFrame]
    public let clicks: [ClickTelemetryEvent]
    public let showsCursor: Bool
    public let showClickRipples: Bool

    /// O(1) 采样指定相对视频时刻的导演帧状态（线性插值相邻 125Hz 烘焙点）。
    public func sample(at time: TimeInterval) -> DirectedFrameState {
        guard !frames.isEmpty else {
            return DirectedFrameState(
                viewportNormalized: CGRect(x: 0, y: 0, width: 1, height: 1),
                currentZoom: 1.0,
                cursorNormalized: nil
            )
        }

        let clampedT = min(max(time, 0.0), max(0.0, duration))
        let exactIndex = clampedT * sampleRate
        let idx0 = min(max(0, Int(floor(exactIndex))), frames.count - 1)
        let idx1 = min(idx0 + 1, frames.count - 1)
        let frac = CGFloat(exactIndex - Double(idx0))

        let f0 = frames[idx0]
        let f1 = frames[idx1]

        let viewport: CGRect
        let zoom: CGFloat
        let cursor: CGPoint?
        let panVel: CGVector

        if idx0 == idx1 || frac <= 1e-4 {
            viewport = f0.viewport
            zoom = f0.zoom
            cursor = f0.cursor
            panVel = f0.panVelocity
        } else {
            viewport = CGRect(
                x: f0.viewport.minX + (f1.viewport.minX - f0.viewport.minX) * frac,
                y: f0.viewport.minY + (f1.viewport.minY - f0.viewport.minY) * frac,
                width: f0.viewport.width + (f1.viewport.width - f0.viewport.width) * frac,
                height: f0.viewport.height + (f1.viewport.height - f0.viewport.height) * frac
            )
            zoom = f0.zoom + (f1.zoom - f0.zoom) * frac
            if let c0 = f0.cursor, let c1 = f1.cursor {
                cursor = CGPoint(x: c0.x + (c1.x - c0.x) * frac, y: c0.y + (c1.y - c0.y) * frac)
            } else {
                cursor = f0.cursor ?? f1.cursor
            }
            panVel = CGVector(
                dx: f0.panVelocity.dx + (f1.panVelocity.dx - f0.panVelocity.dx) * frac,
                dy: f0.panVelocity.dy + (f1.panVelocity.dy - f0.panVelocity.dy) * frac
            )
        }

        var pressScale: CGFloat = 1.0
        var activeRipples: [RecordingRippleSnapshot] = []
        let pressDuration: TimeInterval = 0.16
        let rippleDuration = RecordingCameraEngine.rippleDuration

        for click in clicks {
            let age = clampedT - click.time
            if age < 0 { break }
            if age < pressDuration {
                let s = 1.0 - 0.16 * CGFloat(sin(.pi * age / pressDuration))
                pressScale = min(pressScale, s)
            }
            if showClickRipples && age < rippleDuration {
                activeRipples.append(
                    RecordingRippleSnapshot(
                        originNormalized: click.position,
                        progress: CGFloat(age / rippleDuration),
                        kind: click.kind
                    )
                )
            }
        }

        return DirectedFrameState(
            viewportNormalized: viewport,
            currentZoom: zoom,
            cursorNormalized: showsCursor ? cursor : nil,
            cursorPressScale: pressScale,
            ripples: activeRipples,
            panVelocityNormalized: panVel
        )
    }
}

/// Cap 级「事后诸葛亮」全知离线自动导播引擎（纯逻辑，零 AppKit/AVFoundation 依赖）：
/// 1. **时间加权移动聚类（Time-Weighted Clustering）**：按 `52% × 55%` 可见视口盒将全段鼠标轨迹与点击聚类，高速掠过不牵引镜头、停留与点击（附 `+350ms` 锚点权重）稳稳吸住画面中心；
/// 2. **行程空间（Travel Space）+ 锁中心退全景**：退回 `1.0×` 时保持焦心不动原地向外展开，彻底消除传统算法退镜横漂的晕眩感；
/// 3. **Cap 同款解析阻尼弹簧（`stiffness=286, damping=42.2, mass=1.5`）+ `0.35s` 提前预推镜**：123ms 到达 50%、290ms 到达 90%，零过冲，高速连续操作下依然精准提前抵达每一次点击；
/// 4. **高速跨屏自适应呼吸缩放**：0.65s 内跨屏超过 48% 距离时中段柔和略退视野再落焦，让观众清晰看懂高速操作路径；
/// 5. **相位提前解析弹簧光标**：以 `tension=470, friction=40` 配 `85ms` 相位提前补偿与点击前硬化，平滑零延迟且点击瞬间 0px 贴合波纹中心。
public enum RecordingAutoDirector {
    public struct Parameters: Sendable, Equatable {
        public let zoomScale: CGFloat
        /// 首次点击前提前推镜时间（Cap EARLY_START_SECS = 0.35s，确保点下瞬间 90%+ 到位）
        public let leadInSeconds: TimeInterval
        /// 聚类切换提前引导时间，确保快速切区点击时画面已丝滑到位
        public let panLeadInSeconds: TimeInterval
        /// 合并为同一特写段的点击间隔阈值
        public let mergeGapSeconds: TimeInterval
        /// 末次点击后的静默停留时间，超时后平滑退全景
        public let tailHoldSeconds: TimeInterval
        /// 硬件微抖重复点击去噪窗口
        public let bounceDebounceSeconds: TimeInterval
        /// 片尾优雅收口回全景窗口
        public let outroGraceSeconds: TimeInterval
        /// 时间加权聚类盒占可见缩放视口的宽高比（Cap FollowRule::TimeWeighted = 0.52 × 0.55）
        public let clusterWidthRatio: Double
        public let clusterHeightRatio: Double

        public static func standard(zoomScale: CGFloat) -> Parameters {
            Parameters(
                zoomScale: RecordingCameraEngine.clampPreset(zoomScale),
                leadInSeconds: 0.35,
                panLeadInSeconds: 0.26,
                mergeGapSeconds: 2.60,
                tailHoldSeconds: 1.60,
                bounceDebounceSeconds: 0.08,
                outroGraceSeconds: 0.55,
                clusterWidthRatio: 0.52,
                clusterHeightRatio: 0.55
            )
        }
    }

    private struct TimeWeightedCluster {
        let startTime: TimeInterval
        let endTime: TimeInterval
        let center: CGPoint
        let hasClick: Bool
    }

    private struct ZoomSegment {
        let startTime: TimeInterval
        let endTime: TimeInterval
        let zoom: CGFloat
        let clusters: [TimeWeightedCluster]
        let isManualOverride: Bool
    }

    // 240Hz 固定预计算步长（24/30/60/120fps 精确整数倍对齐，解析阻尼弹簧零步长漂移）
    private static let bakeSampleRate: Double = 240.0
    // Cap `ScreenMovementSpring::NEW_PROJECT`（临界阻尼：123ms 到 50%、290ms 到 90%，零过冲）
    private static let cameraStiffness: Double = 286.0
    private static let cameraDamping: Double = 42.2
    private static let cameraMass: Double = 1.5
    // 低于此倍率视为完整全景，允许中心瞬间预瞄下一次放大目标（误差 < 0.05% 像素）
    private static let centerPreAimMaxAmount: Double = 1.0005

    // Cap 光标解析弹簧参数（Mellow 预设 + 点击前硬化窗口）
    private static let cursorTension: Double = 470.0
    private static let cursorFriction: Double = 40.0
    private static let cursorMass: Double = 1.0
    private static let clickStiffTension: Double = 680.0
    private static let clickStiffFriction: Double = 52.0
    private static let clickAnchorBoostWeight: Double = 0.35

    public static func buildTimeline(
        from log: RecordingTelemetryLog,
        duration: TimeInterval,
        zoomScale: CGFloat = RecordingCameraEngine.defaultZoomPreset,
        showsCursor: Bool = true,
        showClickRipples: Bool = true,
        parameters customParameters: Parameters? = nil
    ) -> RecordingCameraTimeline {
        let safeDuration = max(0.05, duration)
        let params = customParameters ?? Parameters.standard(zoomScale: zoomScale)
        let frameCount = max(2, Int(ceil(safeDuration * bakeSampleRate)) + 1)

        // 1. 点击去噪
        let cleanedClicks = deduplicateClicks(
            log.clickEvents,
            debounce: params.bounceDebounceSeconds,
            maxDuration: safeDuration
        )

        // 2. 合并原始轨迹与点击点形成完整移动流，并用 Cap 相位提前解析弹簧平滑光标
        let rawMergedMoves = mergeMovesAndClicks(samples: log.cursorSamples, clicks: cleanedClicks)
        let smoothedCursors = buildSpringSmoothedCursorTrack(
            rawMoves: rawMergedMoves,
            clicks: cleanedClicks,
            frameCount: frameCount,
            sampleRate: bakeSampleRate
        )

        // 3. 规划全局特写段，并在每段内执行 Cap 时间加权移动聚类（高速掠过不乱晃，点击/停留稳稳对准）
        let segments = planZoomSegments(
            clicks: cleanedClicks,
            rawMoves: rawMergedMoves,
            manualCues: log.manualZoomCues,
            duration: safeDuration,
            params: params
        )

        // 4. 三通道解析弹簧仿真（amount 缩放 + travelCenterX / travelCenterY 行程空间焦心）
        let dt = 1.0 / bakeSampleRate
        var amountSpring = AnalyticSpring1D(
            stiffness: cameraStiffness,
            damping: cameraDamping,
            mass: cameraMass,
            position: 1.0
        )
        var centerXSpring = AnalyticSpring1D(
            stiffness: cameraStiffness,
            damping: cameraDamping,
            mass: cameraMass,
            position: 0.5
        )
        var centerYSpring = AnalyticSpring1D(
            stiffness: cameraStiffness,
            damping: cameraDamping,
            mass: cameraMass,
            position: 0.5
        )

        // 退回全景时锁死上次有效行程中心，让画面从焦点原地平滑向外展开，绝不横漂
        var heldTravelCenter = CGPoint(x: 0.5, y: 0.5)
        var prevViewportMid = CGPoint(x: 0.5, y: 0.5)
        var bakedFrames: [RecordingCameraTimeline.BakedFrame] = []
        bakedFrames.reserveCapacity(frameCount)

        for i in 0..<frameCount {
            let t = Double(i) / bakeSampleRate
            let stepTarget = evaluateStepTarget(
                at: t,
                segments: segments,
                heldTravelCenter: heldTravelCenter,
                params: params
            )

            if stepTarget.isActive {
                heldTravelCenter = stepTarget.travelCenter
            }

            // 处于全景静止时直接预瞄即将开启的放大目标（全画幅下中心不影响画面，开始推进瞬间沿直线丝滑推入）
            if amountSpring.position <= centerPreAimMaxAmount && stepTarget.travelCenter != CGPoint(x: centerXSpring.position, y: centerYSpring.position) {
                if stepTarget.isActive || stepTarget.isPreAiming {
                    centerXSpring.position = Double(stepTarget.travelCenter.x)
                    centerXSpring.velocity = 0.0
                    centerYSpring.position = Double(stepTarget.travelCenter.y)
                    centerYSpring.velocity = 0.0
                }
            }

            amountSpring.step(towards: Double(stepTarget.targetAmount), dt: dt)
            amountSpring.position = max(1.0, amountSpring.position)
            centerXSpring.step(towards: Double(stepTarget.travelCenter.x), dt: dt)
            centerYSpring.step(towards: Double(stepTarget.travelCenter.y), dt: dt)
            centerXSpring.position = min(max(centerXSpring.position, 0.0), 1.0)
            centerYSpring.position = min(max(centerYSpring.position, 0.0), 1.0)

            let viewport = viewportInTravelSpace(
                amount: amountSpring.position,
                travelCenterX: centerXSpring.position,
                travelCenterY: centerYSpring.position
            )

            let vpMid = CGPoint(x: viewport.midX, y: viewport.midY)
            let panVel: CGVector
            if i == 0 {
                panVel = .zero
            } else {
                panVel = CGVector(
                    dx: (vpMid.x - prevViewportMid.x) / CGFloat(dt),
                    dy: (vpMid.y - prevViewportMid.y) / CGFloat(dt)
                )
            }
            prevViewportMid = vpMid

            bakedFrames.append(
                RecordingCameraTimeline.BakedFrame(
                    viewport: viewport,
                    zoom: CGFloat(amountSpring.position),
                    cursor: smoothedCursors[i],
                    panVelocity: panVel
                )
            )
        }

        return RecordingCameraTimeline(
            duration: safeDuration,
            sampleRate: bakeSampleRate,
            frames: bakedFrames,
            clicks: cleanedClicks,
            showsCursor: showsCursor,
            showClickRipples: showClickRipples
        )
    }

    // MARK: - 1. 点击去噪与原始轨迹合并

    private static func deduplicateClicks(
        _ raw: [ClickTelemetryEvent],
        debounce: TimeInterval,
        maxDuration: TimeInterval
    ) -> [ClickTelemetryEvent] {
        let sorted = raw
            .filter { $0.time >= 0 && $0.time <= maxDuration + 0.05 }
            .sorted { $0.time < $1.time }
        var result: [ClickTelemetryEvent] = []
        for click in sorted {
            if let prev = result.last,
               (click.time - prev.time) < debounce,
               hypot(click.position.x - prev.position.x, click.position.y - prev.position.y) < 0.025 {
                continue
            }
            result.append(click)
        }
        return result
    }

    private static func mergeMovesAndClicks(
        samples: [CursorTelemetrySample],
        clicks: [ClickTelemetryEvent]
    ) -> [(time: TimeInterval, pos: CGPoint, isClick: Bool)] {
        var combined: [(time: TimeInterval, pos: CGPoint, isClick: Bool)] = []
        combined.reserveCapacity(samples.count + clicks.count)
        for s in samples {
            combined.append((s.time, clampUnit(s.position), false))
        }
        for c in clicks {
            combined.append((c.time, clampUnit(c.position), true))
        }
        combined.sort { lhs, rhs in
            if abs(lhs.time - rhs.time) < 1e-6 {
                return lhs.isClick && !rhs.isClick
            }
            return lhs.time < rhs.time
        }
        return combined
    }

    // MARK: - 2. Cap 同款相位提前解析弹簧光标平滑 + 点击精准落点

    private static func buildSpringSmoothedCursorTrack(
        rawMoves: [(time: TimeInterval, pos: CGPoint, isClick: Bool)],
        clicks: [ClickTelemetryEvent],
        frameCount: Int,
        sampleRate: Double
    ) -> [CGPoint?] {
        guard let first = rawMoves.first else {
            return Array(repeating: nil, count: frameCount)
        }

        // 先构造线性查表函数 sampleRaw(at:)
        func sampleRaw(at time: TimeInterval) -> CGPoint {
            if time <= first.time { return first.pos }
            if let last = rawMoves.last, time >= last.time { return last.pos }
            var lo = 0
            var hi = rawMoves.count - 1
            while lo + 1 < hi {
                let mid = (lo + hi) >> 1
                if rawMoves[mid].time <= time { lo = mid } else { hi = mid }
            }
            let a = rawMoves[lo]
            let b = rawMoves[hi]
            let span = b.time - a.time
            guard span > 1e-6 else { return a.pos }
            let frac = CGFloat(min(max((time - a.time) / span, 0.0), 1.0))
            return CGPoint(
                x: a.pos.x + (b.pos.x - a.pos.x) * frac,
                y: a.pos.y + (b.pos.y - a.pos.y) * frac
            )
        }

        let dt = 1.0 / sampleRate
        let baseLeadSecs = cursorFriction / cursorTension // 85ms 稳态滞后解析补偿
        let stiffLeadSecs = clickStiffFriction / clickStiffTension

        var simX = AnalyticSpring1D(stiffness: cursorTension, damping: cursorFriction, mass: cursorMass, position: Double(first.pos.x))
        var simY = AnalyticSpring1D(stiffness: cursorTension, damping: cursorFriction, mass: cursorMass, position: Double(first.pos.y))

        var track = [CGPoint](repeating: first.pos, count: frameCount)
        var nextClickIdx = 0

        for i in 0..<frameCount {
            let t = Double(i) / sampleRate
            while nextClickIdx < clicks.count && clicks[nextClickIdx].time < t - 0.02 {
                nextClickIdx += 1
            }

            // Cap 点击前 175ms 硬化窗口：即将点击按钮时弹簧轻微收紧，迅速干脆落上目标点
            let upcomingClick: ClickTelemetryEvent? = (nextClickIdx < clicks.count) ? clicks[nextClickIdx] : nil
            let timeToClick = upcomingClick.map { $0.time - t } ?? Double.greatestFiniteMagnitude
            let inClickWindow = (timeToClick >= -0.02 && timeToClick <= 0.175)

            simX.stiffness = inClickWindow ? clickStiffTension : cursorTension
            simX.damping = inClickWindow ? clickStiffFriction : cursorFriction
            simY.stiffness = simX.stiffness
            simY.damping = simX.damping

            let lead = inClickWindow ? stiffLeadSecs : baseLeadSecs
            let targetPos: CGPoint
            if let click = upcomingClick, timeToClick >= 0 && timeToClick <= lead {
                targetPos = click.position
            } else {
                targetPos = sampleRaw(at: t + lead)
            }

            simX.step(towards: Double(targetPos.x), dt: dt)
            simY.step(towards: Double(targetPos.y), dt: dt)
            track[i] = CGPoint(
                x: CGFloat(min(max(simX.position, 0.0), 1.0)),
                y: CGFloat(min(max(simY.position, 0.0), 1.0))
            )
        }

        // 极微幅 C1 余弦平方残差补偿（±0.06s 窗口），保证点击瞬间指针尖端与波纹圆心 0.0px 严丝合缝
        let pinRadiusSecs = 0.06
        let pinSteps = Int(ceil(pinRadiusSecs * sampleRate))
        for click in clicks {
            let centerIdx = min(max(0, Int((click.time * sampleRate).rounded())), frameCount - 1)
            let errX = click.position.x - track[centerIdx].x
            let errY = click.position.y - track[centerIdx].y
            guard hypot(errX, errY) > 1e-5 else { continue }
            let lo = max(0, centerIdx - pinSteps)
            let hi = min(frameCount - 1, centerIdx + pinSteps)
            for idx in lo...hi {
                let dist = abs(Double(idx) / sampleRate - click.time)
                guard dist < pinRadiusSecs else { continue }
                let c = cos(0.5 * .pi * (dist / pinRadiusSecs))
                let w = CGFloat(c * c)
                track[idx] = CGPoint(
                    x: min(max(track[idx].x + errX * w, 0.0), 1.0),
                    y: min(max(track[idx].y + errY * w, 0.0), 1.0)
                )
            }
        }

        return track.map { Optional($0) }
    }

    // MARK: - 3. Cap 时间加权移动聚类 + 特写区间规划

    private static func planZoomSegments(
        clicks: [ClickTelemetryEvent],
        rawMoves: [(time: TimeInterval, pos: CGPoint, isClick: Bool)],
        manualCues: [ManualZoomCue],
        duration: TimeInterval,
        params: Parameters
    ) -> [ZoomSegment] {
        var segments: [ZoomSegment] = []

        // A. 按时间间隔聚类自动点击特写段
        var clickGroups: [[ClickTelemetryEvent]] = []
        for click in clicks {
            if var lastGroup = clickGroups.last,
               let prev = lastGroup.last,
               (click.time - prev.time) <= params.mergeGapSeconds {
                lastGroup.append(click)
                clickGroups[clickGroups.count - 1] = lastGroup
            } else {
                clickGroups.append([click])
            }
        }

        for (gIdx, group) in clickGroups.enumerated() {
            guard let first = group.first, let last = group.last else { continue }
            let start = max(0.0, first.time - params.leadInSeconds)
            var end = min(duration, last.time + params.tailHoldSeconds)

            if gIdx + 1 < clickGroups.count, let nextFirst = clickGroups[gIdx + 1].first {
                let nextStart = max(0.0, nextFirst.time - params.leadInSeconds)
                end = min(end, nextStart)
            }

            if gIdx == clickGroups.count - 1,
               duration >= 1.8,
               last.time < duration - 0.90,
               end > duration - params.outroGraceSeconds {
                end = max(last.time + 0.35, duration - params.outroGraceSeconds)
            }

            guard end > start + 0.12 else { continue }

            // 在特写段内运行 Cap 同款 TimeWeighted 移动聚类（包含全部鼠标移动与点击，高速掠过不牵引，停留与点击稳稳对焦）
            let clusters = buildTimeWeightedClusters(
                rawMoves: rawMoves,
                segmentStart: start,
                segmentEnd: end,
                zoom: Double(params.zoomScale),
                widthRatio: params.clusterWidthRatio,
                heightRatio: params.clusterHeightRatio,
                fallbackFocus: first.position
            )

            segments.append(
                ZoomSegment(
                    startTime: start,
                    endTime: end,
                    zoom: params.zoomScale,
                    clusters: clusters,
                    isManualOverride: false
                )
            )
        }

        // B. 叠加用户录制中手动按 ⌥Z / ⌥= / ⌥- 留下的高优先级干预段
        if !manualCues.isEmpty {
            let sortedCues = manualCues.sorted { $0.time < $1.time }
            var manualOpenTime: TimeInterval?
            var manualFocus = CGPoint(x: 0.5, y: 0.5)
            var manualZoom = params.zoomScale

            for cue in sortedCues {
                switch cue.action {
                case .toggle:
                    if let openT = manualOpenTime {
                        if cue.time > openT + 0.1 {
                            let clusters = buildTimeWeightedClusters(
                                rawMoves: rawMoves,
                                segmentStart: openT,
                                segmentEnd: cue.time,
                                zoom: Double(manualZoom),
                                widthRatio: params.clusterWidthRatio,
                                heightRatio: params.clusterHeightRatio,
                                fallbackFocus: manualFocus
                            )
                            segments.append(ZoomSegment(
                                startTime: openT,
                                endTime: cue.time,
                                zoom: manualZoom,
                                clusters: clusters,
                                isManualOverride: true
                            ))
                        }
                        manualOpenTime = nil
                    } else {
                        manualOpenTime = max(0.0, cue.time - 0.18)
                        manualFocus = cue.position ?? CGPoint(x: 0.5, y: 0.5)
                    }
                case .adjust(let delta):
                    manualZoom = RecordingCameraEngine.clampPreset(manualZoom + delta)
                    if manualOpenTime == nil && delta > 0 {
                        manualOpenTime = max(0.0, cue.time - 0.18)
                        manualFocus = cue.position ?? CGPoint(x: 0.5, y: 0.5)
                    }
                }
            }
            if let openT = manualOpenTime, duration > openT + 0.1 {
                let clusters = buildTimeWeightedClusters(
                    rawMoves: rawMoves,
                    segmentStart: openT,
                    segmentEnd: duration,
                    zoom: Double(manualZoom),
                    widthRatio: params.clusterWidthRatio,
                    heightRatio: params.clusterHeightRatio,
                    fallbackFocus: manualFocus
                )
                segments.append(ZoomSegment(
                    startTime: openT,
                    endTime: duration,
                    zoom: manualZoom,
                    clusters: clusters,
                    isManualOverride: true
                ))
            }
        }

        return segments.sorted { $0.startTime < $1.startTime }
    }

    /// 贪心时间加权聚类（忠实复刻 Cap `build_clusters` + 点击注意力锚点权重）：
    /// - 只要连续样本仍能塞进 `clusterW × clusterH` 盒内就留在当前聚类，保持画面纹丝不动；
    /// - 一旦光标离开盒子立刻开启新聚类，确保快操作切区永远及时跟镜；
    /// - 聚类焦心按每点停留时长加权（并对真实点击附加 `+0.35s` 锚点权重），高速路过几乎不偏移镜头。
    private static func buildTimeWeightedClusters(
        rawMoves: [(time: TimeInterval, pos: CGPoint, isClick: Bool)],
        segmentStart: TimeInterval,
        segmentEnd: TimeInterval,
        zoom: Double,
        widthRatio: Double,
        heightRatio: Double,
        fallbackFocus: CGPoint
    ) -> [TimeWeightedCluster] {
        let maxW = widthRatio / max(1.0, zoom)
        let maxH = heightRatio / max(1.0, zoom)

        // 取特写区间内的所有轨迹点（含起点前紧邻 1 点作为初始停留锚）
        let inRange = rawMoves.filter { $0.time >= segmentStart && $0.time <= segmentEnd }
        guard !inRange.isEmpty else {
            return [TimeWeightedCluster(startTime: segmentStart, endTime: segmentEnd, center: fallbackFocus, hasClick: true)]
        }

        struct MutableCluster {
            var minX: Double
            var maxX: Double
            var minY: Double
            var maxY: Double
            var startTime: TimeInterval
            var lastTime: TimeInterval
            var lastX: Double
            var lastY: Double
            var weightSum: Double = 0
            var weightedX: Double = 0
            var weightedY: Double = 0
            var hasClick: Bool

            init(x: Double, y: Double, time: TimeInterval, isClick: Bool) {
                self.minX = x; self.maxX = x
                self.minY = y; self.maxY = y
                self.startTime = time
                self.lastTime = time
                self.lastX = x; self.lastY = y
                self.hasClick = isClick
                if isClick {
                    let boost = RecordingAutoDirector.clickAnchorBoostWeight
                    self.weightSum += boost
                    self.weightedX += x * boost
                    self.weightedY += y * boost
                }
            }

            func canFit(x: Double, y: Double, maxW: Double, maxH: Double) -> Bool {
                (max(maxX, x) - min(minX, x)) <= maxW && (max(maxY, y) - min(minY, y)) <= maxH
            }

            mutating func add(x: Double, y: Double, time: TimeInterval, isClick: Bool) {
                let dt = max(0.0, time - lastTime)
                weightSum += dt
                weightedX += lastX * dt
                weightedY += lastY * dt
                if isClick {
                    let boost = RecordingAutoDirector.clickAnchorBoostWeight
                    hasClick = true
                    weightSum += boost
                    weightedX += x * boost
                    weightedY += y * boost
                }
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                lastTime = time
                lastX = x; lastY = y
            }

            mutating func finalize(until endTime: TimeInterval) -> TimeWeightedCluster {
                let tailDt = max(0.0, endTime - lastTime)
                weightSum += tailDt
                weightedX += lastX * tailDt
                weightedY += lastY * tailDt
                let cx = weightSum > 1e-6 ? (weightedX / weightSum) : lastX
                let cy = weightSum > 1e-6 ? (weightedY / weightSum) : lastY
                return TimeWeightedCluster(
                    startTime: startTime,
                    endTime: max(startTime, endTime),
                    center: CGPoint(x: min(max(cx, 0.0), 1.0), y: min(max(cy, 0.0), 1.0)),
                    hasClick: hasClick
                )
            }
        }

        var built: [TimeWeightedCluster] = []
        let first = inRange[0]
        var current = MutableCluster(
            x: Double(first.pos.x),
            y: Double(first.pos.y),
            time: max(segmentStart, first.time),
            isClick: first.isClick
        )

        for evt in inRange.dropFirst() {
            let x = Double(evt.pos.x)
            let y = Double(evt.pos.y)
            if current.canFit(x: x, y: y, maxW: maxW, maxH: maxH) {
                current.add(x: x, y: y, time: evt.time, isClick: evt.isClick)
            } else {
                built.append(current.finalize(until: evt.time))
                current = MutableCluster(x: x, y: y, time: evt.time, isClick: evt.isClick)
            }
        }
        built.append(current.finalize(until: min(segmentEnd, current.lastTime + 0.12)))

        // 过滤中间纯高速掠过且无点击的极短瞬态过渡聚类（< 0.14s），防止横移中途顿一下
        var filtered: [TimeWeightedCluster] = []
        for (idx, c) in built.enumerated() {
            let isMiddleTransient = idx > 0 && idx < built.count - 1 && !c.hasClick && (c.endTime - c.startTime) < 0.14
            if !isMiddleTransient {
                filtered.append(c)
            }
        }
        return filtered.isEmpty ? built : filtered
    }

    // MARK: - 4. 单步目标评估（含提前预瞄 + 跨屏高速呼吸缩放 + 行程空间映射）

    private struct StepTarget {
        let targetAmount: CGFloat
        let travelCenter: CGPoint
        let isActive: Bool
        let isPreAiming: Bool
    }

    private static func evaluateStepTarget(
        at time: TimeInterval,
        segments: [ZoomSegment],
        heldTravelCenter: CGPoint,
        params: Parameters
    ) -> StepTarget {
        if let active = segments.last(where: { time >= $0.startTime && time <= $0.endTime }) {
            // 提前 panLeadInSeconds 向前预瞄即将进入的下一个时间加权聚类，令高速操作切区时画面始终提前就位
            let lookaheadTime = time + params.panLeadInSeconds
            var chosenIdx = 0
            for (idx, cluster) in active.clusters.enumerated() {
                let triggerTime = (idx == 0) ? active.startTime : max(active.startTime, cluster.startTime)
                if triggerTime <= lookaheadTime {
                    chosenIdx = idx
                } else {
                    break
                }
            }
            let chosen = active.clusters[chosenIdx]

            // 高速大跨度切区呼吸缩放：若刚切换到距上一聚类超过 0.48 屏幕距离的新聚类，在过渡 0.28s 内柔和微退倍率（最低 1.35x）展现空间语境，再随落点顺滑推进
            var effectiveZoom = active.zoom
            if chosenIdx > 0 {
                let prev = active.clusters[chosenIdx - 1]
                let jumpDist = hypot(chosen.center.x - prev.center.x, chosen.center.y - prev.center.y)
                let transitionAge = abs(time - chosen.startTime)
                if jumpDist > 0.48 && transitionAge < 0.24 {
                    let dip = CGFloat(cos(0.5 * .pi * (transitionAge / 0.24)))
                    let relaxedZoom = max(1.38, active.zoom * 0.78)
                    effectiveZoom = active.zoom - (active.zoom - relaxedZoom) * dip
                }
            }

            let travel = focusToTravelCenter(chosen.center, zoom: Double(active.zoom))
            return StepTarget(
                targetAmount: effectiveZoom,
                travelCenter: travel,
                isActive: true,
                isPreAiming: false
            )
        }

        // 未进入任何特写段：若即将迎来下一段特写，全景静止时提前把中心预瞄到下一段焦点，推近瞬间直奔目标
        if let upcoming = segments.first(where: { $0.startTime > time && ($0.startTime - time) <= 0.45 }),
           let firstCluster = upcoming.clusters.first {
            let preAimTravel = focusToTravelCenter(firstCluster.center, zoom: Double(upcoming.zoom))
            return StepTarget(
                targetAmount: 1.0,
                travelCenter: preAimTravel,
                isActive: false,
                isPreAiming: true
            )
        }

        // 退回全景阶段：锁死上次行程空间中心 heldTravelCenter，原地平滑展开绝不横漂
        return StepTarget(
            targetAmount: 1.0,
            travelCenter: heldTravelCenter,
            isActive: false,
            isPreAiming: false
        )
    }

    /// 将屏幕 UV 焦点映射到「行程空间 `[0, 1]`」：
    /// 令 `[0.5/zoom, 1 - 0.5/zoom]` 内任意点精确居于画面正中，外缘点平滑锁齐屏边且严格不露黑边。
    private static func focusToTravelCenter(_ focus: CGPoint, zoom: Double) -> CGPoint {
        let z = max(1.001, zoom)
        let edgeRatio = 0.5 / z
        let span = max(1e-5, 1.0 - 2.0 * edgeRatio)
        let tx = min(max((Double(focus.x) - edgeRatio) / span, 0.0), 1.0)
        let ty = min(max((Double(focus.y) - edgeRatio) / span, 0.0), 1.0)
        return CGPoint(x: tx, y: ty)
    }

    /// 根据放大倍率与行程空间中心计算严格无黑边的归一化视口矩形。
    private static func viewportInTravelSpace(
        amount: Double,
        travelCenterX: Double,
        travelCenterY: Double
    ) -> CGRect {
        let z = max(1.0, amount)
        let vw = 1.0 / z
        let vh = 1.0 / z
        let cx = min(max(travelCenterX, 0.0), 1.0)
        let cy = min(max(travelCenterY, 0.0), 1.0)
        let x = cx * (1.0 - vw)
        let y = cy * (1.0 - vh)
        return CGRect(x: x, y: y, width: vw, height: vh)
    }

    private static func clampUnit(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0.0), 1.0), y: min(max(p.y, 0.0), 1.0))
    }
}
