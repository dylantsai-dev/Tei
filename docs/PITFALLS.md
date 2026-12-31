# Tei 开发踩坑记录（macOS 原生 AppKit / Liquid Glass / ScreenCaptureKit）

本文记录项目迭代中实际踩过并已验证根因的坑点，后续开发与重构务必遵守对应约束。

---

## 1. 构建、签名与权限

### 1.1 SwiftPM 产物 `LC_BUILD_VERSION.sdk` 写死 14.0，导致液态玻璃被系统禁用
- **现象**：在 macOS 26/27 上使用了原生 `NSGlassEffectView`，但渲染出来是毫无折射、毫无高光边的不透明死灰块。
- **根因**：`Package.swift` 声明 `platforms: [.macOS(.v14)]` 后，SwiftPM 链接时把 Mach-O `LC_BUILD_VERSION` 里的 `sdk` 也写成了 `14.0`。macOS 26/27 检测到 `sdk < 26.0` 会强制开启旧系统兼容模式，关闭整个液态玻璃 GPU 着色器。
- **解法**：在 [scripts/bundle.sh](../scripts/bundle.sh) 签名之前，用 `/usr/bin/vtool -set-build-version macos 14.0 "$(xcrun --show-sdk-version)" -replace` 写入真实 SDK 版本号（保持 `minos 14.0`）。

### 1.2 临时签名（ad-hoc `--sign -`）每次重编变更 `cdhash`，导致录屏权限反复弹窗
- **现象**：系统设置「录屏与系统录音」里 `Tei` 开关明明是蓝色开启状态，但每次改完代码重新 `make run` 依然提示无权限。
- **根因**：ad-hoc 签名的 designated requirement 绑定的是二进制哈希（`cdhash`），重新编译后哈希变化，TCC 数据库里记录的仍是旧哈希；且光开关拨片不会刷新旧哈希。
- **解法**：
  1. 在「钥匙串访问」创建自签名代码签名证书 `Tei Dev`，**必须双击展开「信任」将「代码签名」设为「始终信任」**（否则 `security find-identity -v -p codesigning` 过滤掉 `CSSMERR_TP_NOT_TRUSTED` 并回退到 ad-hoc）。
  2. [scripts/bundle.sh](../scripts/bundle.sh) 自动优先使用 `Tei Dev` / `Apple Development`，若发现未信任证书则明确打印警告，绝不静默误导。

### 1.3 `CGPreflightScreenCaptureAccess()` 与 `ScreenCaptureKit` 状态偶发不同步
- **现象**：已授权情况下旧预检接口仍可能返回 `false`。
- **解法**：不再用 `CGPreflightScreenCaptureAccess()` 做前置硬拦截，直接调用 `SCShareableContent`，仅在捕获到 `SCStreamError.userDeclined (-3801)` 时再触发权限引导。

### 1.4 无完整 Xcode（纯 CommandLineTools）下 `swift test` 找不到 `TestingMacros`
- **现象**：运行 `swift test` 报错 `plugin for module 'TestingMacros' not found`。
- **根因**：CommandLineTools 自带 `libTestingMacros.dylib`，但位于 `$(xcode-select -p)/usr/lib/swift/host/plugins/testing/`，默认构建未自动注入该插件路径。
- **解法**：[Makefile](../Makefile) 的 `test` 目标动态探测该路径并传 `-Xswiftc -plugin-path -Xswiftc <dir>`。

---

## 2. Liquid Glass（`NSGlassEffectView`）与 AppKit 渲染

### 2.1 `NSGlassEffectView` 放进非激活子浮窗（`canBecomeKey = false`）会失活发灰
- **现象**：把工具栏放进独立的 `nonactivatingPanel` 子窗并使用 `.clear` 时，液态玻璃退化成不透明灰块，且还引发跨窗口光标错乱。
- **解法**：将选区 HUD 与工具栏直接作为活跃 Key Window（`OverlayPanel`）的顶层同级视图（与 `SelectionCanvasView` 并列），配合 `.regular` + `tintColor = nil` 获得完整活跃态光学折射与高光边。

### 2.2 `NSGlassEffectContainerView.spacing` 过大且静止间距偏近，会把按钮拉成尖头柠檬
- **现象**：将 `container.spacing` 设为 `20` 且相邻胶囊间距 `12pt` 时，静止状态下每个按钮两端被 SDF 融合着色器扯出尖角。
- **解法**：分组胶囊容器使用 `spacing = 0` 保持规整全圆角；不要让静止态相邻胶囊长期卡在半融合临界区间。

### 2.3 `NSGlassEffectView.tintColor` 高透明度会直接涂死玻璃折射
- **现象**：给关闭球传 `NSColor.systemRed.withAlphaComponent(0.68)` 会变成不透明红漆块；低透明度在深色遮罩上又会发暗。
- **解法**：整条工具栏保持统一的纯净无色液态玻璃，破坏性/关闭按钮仅在悬停时通过 `CABasicAnimation` 平滑渐亮亮红色，静止态零违和感。

### 2.4 纯 `NSView` 仅在 `init` 设置 `layer?.backgroundColor` 会被 AppKit 刷新清空
- **现象**：滑动悬停高光视图 `SliderLensView` 在真实窗口里完全不显示。
- **根因**：未覆写 `wantsUpdateLayer`/`updateLayer()` 也未覆写 `draw(_:)` 的 layer-backed `NSView`，进入窗口渲染周期时自定义 `layer.backgroundColor` 容易被清掉。
- **解法**：直接覆写 `draw(_:)` 用 CoreGraphics 绘制渐变高光与细描边，在 frame 变更时调用 `needsDisplay = true`。

### 2.5 透明无边框液态玻璃面板设 `hasShadow = true` 且零留白挂载 `contentView = glass`，会同时导致「四角黑边」与 WindowServer 高负载卡顿
- **现象**：`OCRResultPanel` / `OCRSettingsPanel` / `ScrollPreviewPanel` 四角圆弧外出现一圈尖锐的 90° 黑色矩形边框，且拖动、悬停、滚动时 `WindowServer` CPU 飙升至 ~59% 引发明显掉帧。
- **根因**：macOS 26/27 的 `NSGlassEffectView` 自带溢出其 `cornerRadius` 边界的原生液态玻璃投影。零留白贴紧无边框窗口边缘会硬裁切该投影，使四角透明区出现非零 alpha；再叠加 `isOpaque = false` + `hasShadow = true`，WindowServer 会被迫退回逐帧 alpha-mask 阴影重算（在 160 Hz 显示器上极大拖累合成器），并沿着矩形窗口边沿投出一圈黑色硬框。
- **解法**：所有液态玻璃悬浮面板一律 `hasShadow = false`，并用透明根容器 [GlassPanelContainerView.swift](../Sources/TeiCore/UI/GlassPanelContainerView.swift) 四边预留 `20~24pt`（紧凑胶囊条 `12pt`）阴影留白（面板 frame 同步外扩 `2 * shadowPadding` 保持卡片位置尺寸不变），同时覆写 `hitTest(_:)` 使透明留白区点击穿透到底层应用。

### 2.6 大尺寸整窗 `NSGlassEffectView` 开启 `effectIsInteractive = true` 会触发整面实时形变并干扰窗口拖拽
- **现象**：在 `448×392` / `480×480` 的大弹窗背景上开启 `isInteractive: true` 后，鼠标任意移动都会触发整面交互折射着色器，并与 `isMovableByWindowBackground = true` 争抢事件。
- **解法**：遵循 `NSGlassEffectView.h` 语义，仅紧凑交互胶囊（工具栏、圆角旋钮、控制条、贴图悬浮条）开启 `isInteractive: true`；整窗大容器面板（`OCRSettingsPanel`、`OCRResultPanel`、`ScrollPreviewPanel`、`GlassToastPresenter`）统一使用 `isInteractive: false`。

### 2.7 160 Hz 下的全屏 5K CPU 重绘、离屏无 `shadowPath` 阴影与按钮悬停 `attributedTitle` 重排
- **现象**：截图拖拽/缩放时物理内存峰值飙升至 `800 MB~1.25 GB`（`5×112 MB` RIP 图像缓存抖动）；OCR 原图悬停、长截屏选区脉动与按钮悬停均造成不必要的主线程/GPU 开销。
- **解法**：
  1. 选区遮罩与 [OCRImageOverlayView.swift](../Sources/TeiCore/OCR/OCRImageOverlayView.swift) 均将静态原图 `CGImage` 交给独立 GPU `CALayer` 承载，交互仅更新轻量遮罩/文字框层，彻底消除逐帧 CPU 整图重采样；
  2. 描边发光层（如 [ScrollRegionFramePanel.swift](../Sources/TeiCore/ScrollCapture/ScrollRegionFramePanel.swift)）必须用 `path.copy(strokingWithWidth:...)` 生成空心环形 `shadowPath`（不能留 `nil` 触发 160 Hz 离屏阴影光栅化，也不能直接赋实心矩形 `path` 把选区内部染蓝）；
  3. [LiquidGlassSurfaceView.swift](../Sources/TeiCore/UI/LiquidGlassSurfaceView.swift) 与 [LiquidGlassButton.swift](../Sources/TeiCore/UI/LiquidGlassButton.swift) 在 `layout()` 中对 `cornerRadius` 加差值守卫，并缓存按钮上次的 `(title, foregroundColor)`，避免悬停/按下反复重赋 `attributedTitle` 触发整窗 Auto Layout 重排。

---

## 3. 布局、交互与生命周期

### 3.1 `NSButton` 默认非对称 `alignmentRectInsets` 导致胶囊内上下间隙不等
- **现象**：38pt 胶囊里放 30pt 按钮（四边 4pt 间距），实测顶部空隙比底部小一截。
- **根因**：带图标和文字的 `NSButton` 默认上报 `alignmentRectInsets(top: 0.5, bottom: 1.5)`，Auto Layout 会把它撑成 32pt 并向上偏移。
- **解法**：在自定义按钮中覆写 `public override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }`，并保持 `外圆角 − 内距 = 内圆角` 的同心几何关系。

### 3.2 按钮间 `2pt` 缝隙导致滑动高光「时而丝滑、时而闪现」
- **现象**：鼠标快扫滑块丝滑跟手，慢移跨过按钮间 `2pt` 缝隙时高光先消失再瞬间闪现到下一个按钮。
- **解法**：只要指针仍在主胶囊边界内就锁定最近按钮不清空悬停态；并用 `layer?.presentation()?.opacity` 判断真实视觉淡出状态，只要高光仍可见一律走弹簧滑动而非 `snap`。

### 3.3 圆角 / 圆形贴图把悬浮控制条放进 `masksToBounds = true` 的同一层导致被裁切
- **现象**：大圆角或正圆形贴图悬停时，贴在右上角的悬浮工具条右半边直接被圆弧切掉。
- **解法**：拆分为未裁切的顶层 `PinRootView` 与独立圆角裁切的 `PinImageClipView`；悬浮控制条作为兄弟视图置于顶层，并改为**底部水平居中悬浮**，兼容直角、大圆角与正圆形贴图。

### 3.4 `NSWindow` 脚本方法 `handleClose(_:)` 与自定义 selector 冲突
- **现象**：`NSPanel` 子类里写 `#selector(handleClose)` 报 `ambiguous use of 'handleClose'`。
- **解法**：面板内关闭 action 避免命名为 `handleClose`，使用更明确的命名如 `closePinWindow`。

### 3.5 `CADisplayLink` 强持有 target 需在离窗时显式停止
- **规范**：凡使用 `NSView.displayLink(target:selector:)` 或 `NSWindow.displayLink(target:selector:)` 的控制器（如 `SpringFrameDriver`、`SelectionZoomController`、`CornerRadiusAnimator`、`SelectionDragMotionController`、`PinDragMotionController`），必须在静止收敛后自动 `invalidate()`，并在宿主离窗或关闭时兜底停止，防止内存泄漏与后台空转耗电。

### 3.6 `NSView` 覆写 `mouseDown` 会拦截 `isMovableByWindowBackground = true` 的窗口拖拽
- **现象**：无边框 `NSPanel` 设了 `isMovableByWindowBackground = true`，但内容视图为了处理双击覆写 `mouseDown` 后，按住窗口无法拖动。
- **解法**：将 `isMovableByWindowBackground` 设为 `false`，在内容视图的 `mouseDown`/`mouseDragged`/`mouseUp` 里显式处理窗口平移（如交由 `PinDragMotionController` 做 120Hz 弹性拖动，或调 `window?.performDrag(with:)`）。

### 3.7 未激活悬浮 `NSPanel` 默认吞掉第一次点击（需要点两次才能拖/点按钮）
- **现象**：用户在其他 App 工作时，直接按住桌面贴图拖动没反应，必须先点一下激活再拖一次；外部按钮也需要点两次才生效。
- **根因**：`NSView.acceptsFirstMouse(for:)` 默认返回 `false`，非活跃窗口收到的首次 `mouseDown` 只用于激活窗口而不会传给视图。
- **解法**：在贴图交互容器（`PinRootView`）及悬浮按钮（`LiquidGlassButton`）中覆写 `acceptsFirstMouse(for:) -> true`，实现未激活状态下直接一把拖走、单次点击即响应。

### 3.8 未激活 `NSPanel` 跨透明空隙移入外部工具栏时，子视图 `mouseEntered` 不可靠
- **现象**：鼠标悬停未激活贴图唤出外部控制条后，跨过 `10pt` 透明空隙移到外部按钮上时，控制条直接收起无法停留。
- **根因**：跨越透明空隙时 `hitTest` 放行到底层 App，且从 `isHidden = true` 刚显出的子视图在非激活 `NSPanel` 中未必立刻补发 `mouseEntered`。
- **解法**：在工具栏显示期间启动轻量指针巡检（每 60ms 读 `NSEvent.mouseLocation` 判断是否在「图片 + 桥接走廊 + 外部工具栏」联合区域内，连续离开 240ms 再收起并立刻停止巡检）。

### 3.9 无边框贴图若开启 `NSWindow.hasShadow`，边缘会残留系统阴影轮廓线且拖动时产生高额 alpha-mask 开销
- **现象**：把贴图 `layer.borderWidth` 设为 `0` 后，若窗口仍开启系统阴影，四周依然会残留一圈暗边；且透明窗口设 `hasShadow = true` 在高刷拖动时会触发 WindowServer 逐帧 alpha-mask 阴影重算（见 `2.5`）。
- **解法**：`PinPanel` 永久保持 `panel.hasShadow = false`，改在透明外扩边距内用带显式 `CALayer.shadowPath`（`CGPath(roundedRect:...)`）的独立 GPU 阴影层绘制有边框投影；切换为无边框模式时将 `shadowOpacity` 置为 `0` 即可实现零开销无缝融合。

### 3.10 剪贴板同时写入未压缩 `.tiff` 会把剪贴板历史工具撑爆
- **现象**：每复制一张 Retina 截图，剪贴板历史软件（如 Maccy）内存会暴涨 10~25 MB。
- **根因**：同时向 `NSPasteboard` 写入 `.png` 和未压缩 `.tiff` 时，剪贴板历史工具会把所有类型全量缓存进历史库。
- **解法**：[PasteboardService.swift](../Sources/TeiCore/System/PasteboardService.swift) 只写 `.png`（现代 macOS 应用均原生支持且保留透明通道，仅在 PNG 编码失败时才回退 `.tiff`）。

### 3.11 `.accessory` 菜单栏应用弹 `NSOpenPanel` 容易被压在其他窗口背后
- **现象**：`LSUIElement = true` 的菜单栏应用直接调用 `NSOpenPanel.runModal()` 时，文件夹选择框可能出现在当前浏览器/IDE 窗口后面，用户以为没弹出来。
- **解法**：在 [DirectoryPickerService.swift](../Sources/TeiCore/System/DirectoryPickerService.swift) 调用 `runModal()` 前先执行 `NSApp.activate(ignoringOtherApps: true)`。

### 3.12 Foundation `URL.resourceValues(forKeys:)` 会缓存文件元信息导致热重载漏检
- **现象**：在同一个 `URL` 实例上反复读取 `.contentModificationDateKey` / `.fileSizeKey` 检查配置文件是否被外部修改，修改后依然返回旧的缓存值，导致 `reloadIfModified()` 误判未改动。
- **解法**：对小体积配置文件（如 `config.json`）在按需重载时直接读取磁盘字节与 `lastLoadedData` 比对（或改用 `FileManager.attributesOfItem(atPath:)` / 先调用 `removeAllCachedResourceValues()`），同时避免同秒等字节改写被时间戳精度漏检。

### 3.13 `SCStream` 长期持有 `CVPixelBuffer` 包装的 `CGImage` 会耗尽 IOSurface 帧池
- **现象**：长截屏用 `SCStream` 实时抓帧时，如果直接把未拷贝的 `CVPixelBuffer` 底层图像切块存进内存数组，几秒后 `SCStream` 帧池耗尽卡死不再回调新帧。
- **解法**：在 [ScrollFrameStreamService.swift](../Sources/TeiCore/ScrollCapture/ScrollFrameStreamService.swift) 锁住 `CVPixelBuffer` 后立刻拷贝出独立 `Data` 生成 `CGImage` 并立即 `CVPixelBufferUnlockBaseAddress`，当帧归还 IOSurface；同时通过 `SCContentFilter(display:excludingWindows:)` 排除自身边框/预览/控制栏窗口 ID。

### 3.14 Swift 6 严格并发下 `kAXTrustedCheckOptionPrompt` 触发全局非隔离警告，且 `CGEvent` 滚轮依赖指针位置
- **现象**：直接引用 C 全局变量 `kAXTrustedCheckOptionPrompt` 在 Swift 6 会报 concurrency 警告；此外合成 `CGEvent` 滚轮事件会投递给当前鼠标指针所在窗口（而非刚点击的底部控制栏）。
- **解法**：在 [AccessibilityPermissionChecker.swift](../Sources/TeiCore/ScrollCapture/AccessibilityPermissionChecker.swift) 使用 `"AXTrustedCheckOptionPrompt"` 字面量构造字典；在 [AutoScrollDriver.swift](../Sources/TeiCore/ScrollCapture/AutoScrollDriver.swift) 启动自动滚动时轻柔将指针移入截屏区中心，并监测指针位移（>28pt）或按键以随时归还控制权。

### 3.15 长截屏首帧来自 `SCScreenshotManager`、后续帧来自 `SCStream` 时，若拼接器未比对 `dy == 0` 会立刻误报「滚动过快」
- **现象**：点开长截屏还没滚动，界面就瞬间报「滚动过快」。
- **根因**：冻结选区退场瞬间底层窗口焦点切换、且 `SCScreenshotManager` 与 `SCStream` 存在细微色差/亚像素对齐差，若拼接算法只搜索 `dy >= 3` 而忽略 `dy == 0` 原地微变与 `dy < 0` 向上回滚，会直接落入 `.noOverlap`。
- **解法**：
  1. 在 [ScrollCaptureCoordinator.swift](../Sources/TeiCore/ScrollCapture/ScrollCaptureCoordinator.swift) 等待遮罩完全退场（~90ms）并用 `SCStream` 首个实时帧重设拼接基线，且连续 3 帧无重叠才弹提示；
  2. 在 [ScrollFrameStreamService.swift](../Sources/TeiCore/ScrollCapture/ScrollFrameStreamService.swift) 按自身 PID `excludingApplications` 排除全部 Tei UI 窗口，避免新建悬浮窗尚未注册进 WindowServer 的竞态。

### 3.16 全图单锚点 MAD/NCC 拼接在暗黑稀疏页、固定侧边栏和往返滚动场景下极易丢锁
- **现象**：在暗黑模式或大面积纯色背景页面上滚动时动辄报「滚动过快」，且往回滚也无法恢复拼接。
- **根因**：纯色背景占比 80%+ 会把常规内点比例拉高导致漏检小步滚动；单锚点条带遇到侧边栏/浮动元素易失效；此外不追踪双向游标（`currentPosition`）且未在 `.noChange` 清除警告会导致回滚后锚点脱节。
- **解法**：参考开源 `ScrollSnap` 与 `screen-capture-macos` 架构，在 [ScrollImageStitcher.swift](../Sources/TeiCore/ScrollCapture/ScrollImageStitcher.swift) 采用**三列独立加权投票 + 仅统计高对比度内容行 + 丢弃最差 1/3 行的截尾均值 + 峰值唯一性校验**，配合双向游标追踪与 30 fps `SCStream` + 最新帧排队，天然免疫暗黑背景、固定顶底栏和固定侧边栏，回滚进 `±85%` 视口高度即可秒恢复并清除警告。

### 3.17 `CGWarpMouseCursorPosition` 异步生效且默认抑制事件 250ms，立刻读 `NSEvent.mouseLocation` 会拿到旧坐标
- **现象**：自动滚动启动时调用 `CGWarpMouseCursorPosition` 把光标移到选区中心，紧接着读 `NSEvent.mouseLocation` 记作基准点，结果拿到的是刚点按钮前的旧坐标；60ms 后守卫定时器以为用户大幅移动了鼠标，导致自动滚动「只滚一下就立刻停止」。
- **解法**：在 [AutoScrollDriver.swift](../Sources/TeiCore/ScrollCapture/AutoScrollDriver.swift) 调用 `CGWarpMouseCursorPosition` 后立刻补调 `CGAssociateMouseAndMouseCursorPosition(1)` 解除 250ms 抑制，延迟 60ms 发首拍滚轮，设 300ms 启动宽限期，并改为「鼠标留在选区内允许微调指哪滚哪、移出选区或按下按键才停止」。

### 3.18 Swift `.urlQueryAllowed` 不会转义 Base64 的 `+`、`/`、`=`，提交百度 OCR 表单会报 `216201`
- **现象**：使用 `base64.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)` 拼 `application/x-www-form-urlencoded` 表单发送给百度 OCR 时，服务端把未转义的 `+` 解码成空格，导致 Base64 损坏并报 `216201 image format error`。
- **解法**：在 [OCRService.swift](../Sources/TeiCore/OCR/OCRService.swift) 使用仅放行 `A-Za-z0-9-_.~` 的 `FormURLEncoder`，确保 `+`/`/`/`=` 严格转义为 `%2B`/`%2F`/`%3D`。

### 3.19 `.accessory` 无主菜单的纯 AppKit 应用里，输入框无法使用 `⌘V` / `⌘C` / `⌘A`
- **现象**：`LSUIElement = true` 的纯代码 AppKit 应用如果不设置 `NSApp.mainMenu`，弹窗里的 `NSTextField`、`NSSecureTextField` 和 `NSTextView` 按 `⌘V` 粘贴会毫无反应。
- **解法**：在 [AppDelegate.swift](../Sources/TeiCore/App/AppDelegate.swift) 启动时为 `NSApp.mainMenu` 安装一个标准隐形 `Edit` 菜单（绑定 `undo:` / `redo:` / `cut:` / `copy:` / `paste:` / `selectAll:`），菜单栏上完全不可见但全局输入快捷键立刻生效。

### 3.20 `NSWindow.collectionBehavior` 同时设 `.canJoinAllSpaces` 与 `.moveToActiveSpace` 会静默抛异常导致窗口不显示
- **现象**：点击菜单项弹出的 `NSPanel` 毫无反应也不崩溃。
- **根因**：AppKit 严格禁止 `.canJoinAllSpaces` 与 `.moveToActiveSpace` 共存，初始化赋值时直接抛出 `NSInvalidArgumentException`，在 `NSMenu` action 中被 `NSApplication` 吞掉。
- **解法**：所有悬浮面板只使用 `[.canJoinAllSpaces, .fullScreenAuxiliary]`，绝不混加 `.moveToActiveSpace`。

### 3.21 圆角/圆形选区的四角手柄与命中区必须沿圆角 45° 弧中点内缩 `r * (1 - √2 / 2)`
- **现象**：调大选区圆角或正圆后，四角抓手与缩放命中点若仍停留在外接直角顶点 `(minX, maxY)`，会出现抓手悬空在暗化区、鼠标放到圆弧上却无法缩放的问题。
- **解法**：在 [SelectionHandle.swift](../Sources/TeiCore/Overlay/SelectionHandle.swift)、[SelectionRenderer.swift](../Sources/TeiCore/Overlay/SelectionRenderer.swift) 与 [SelectionInteractionEngine.swift](../Sources/TeiCore/Overlay/SelectionInteractionEngine.swift) 中统一按 `inward = r * (1 - √2/2)` 计算圆弧中点绘制贴边弯弧抓手与命中区，并在开始拖拽时记录 `grabOffset` 保证圆角缩放零跳变。

### 3.22 `NSSecureTextField` 会唤起系统密码自动填充（「密码…」气泡）与 `TextInputMenuAgent` XPC 开销
- **现象**：在 API 密钥配置弹窗中将 `NSTextField`（API Key）与 `NSSecureTextField`（Secret Key）相邻摆放，聚焦即弹出 macOS 密码自动填充气泡覆盖下方字段，并拉起 ViewBridge / `TextInputMenuAgent` 持续耗电；且置 `contentType = nil` 仍会命中 `NSSecureTextField` 类启发式，置 `.oneTimeCode` 又会触发验证码自动填充。
- **解法**：API Secret Key 类字段不继承 `NSSecureTextField`，改用普通 `NSTextField` 子类配合自定义 `MaskedSecretFieldEditor`（见 [OCRSettingsPanel.swift](../Sources/TeiCore/OCR/OCRSettingsPanel.swift)）维护真实原始值与圆点脱敏显示，并对全部密钥输入框关闭 `isAutomaticTextCompletionEnabled` 与 `allowsWritingTools`（macOS 15.2+）。

### 3.23 `NSStackView` 弹性占位视图缺少高度约束或与标签同 Hugging 优先级会导致 Auto Layout 歧义
- **现象**：横向 `NSStackView` 内的纯 `NSView` 占位 spacer 若未设置固定高度（如 `1pt`），或水平 Hugging 优先级与 `NSTextField` 标签同为默认 `.defaultLow (250)`，会触发 `hasAmbiguousLayout == true`。
- **解法**：占位 spacer 明确设 `heightAnchor == 1` 且水平 Hugging / CompressionResistance 设为 `Priority(1)`（低于文本与按钮默认 `250`），并在单测中递归断言整棵视图树零歧义。

### 3.24 `NSTextView` 默认吞掉 `Esc`（触发词补全）与主线程同步 PNG 压缩卡顿
- **现象**：聚焦 `OCRResultPanel` 的 `NSTextView` 时按 `Esc` 不会关闭弹窗（被 `NSTextView` 内部 `cancelOperation:` 拦截用于补全）；此外 5K/长截图复制时主线程同步 `NSBitmapImageRep` PNG 编码会冻结界面 200~1500ms，且废弃的 `NSApp.activate(ignoringOtherApps: true)` 易引发输入法缓存同步阻塞。
- **解法**：`OCRResultPanel` 同时覆写 `cancelOperation(_:)` 并在 `NSTextViewDelegate.textView(_:doCommandBy:)` 中拦截 `#selector(NSResponder.cancelOperation(_:))` 直接关窗；全面改用 macOS 14+ 原生 `NSApp.activate()`；剪贴板图片写入改为后台/按需 PNG 编码避免阻塞主线程。

### 3.25 原生录屏权限声明、硬件 HEVC 偶对齐与首帧时钟门控
- **现象**：未在 `Info.plist` 声明 `NSMicrophoneUsageDescription` 直接开启 `SCStream` 麦克风采集会触发 TCC SIGABRT 闪退；选区宽高为奇数时 4:2:0 硬件编码器报错；若在首帧视频到达前写入麦克风样本或允许 `AVVideoAllowFrameReorderingKey = true` 搭配变帧率 `SCStream`，会导致黑屏开场或音画漂移。
- **解法**：
  1. 在 [Info.plist](../Config/Info.plist) 与 12 份 `InfoPlist.strings` 补全 `NSMicrophoneUsageDescription`，仅在用户开启麦克风时按需调用 `AVCaptureDevice.requestAccess(for: .audio)`；
  2. 在 [RecordingModels.swift](../Sources/TeiCore/ScreenRecording/RecordingModels.swift) 强制输出像素尺寸向下取偶（`>= 16`），在 [ScreenRecordStreamService.swift](../Sources/TeiCore/ScreenRecording/ScreenRecordStreamService.swift) 采用 `420v` + `kCVImageBufferYCbCrMatrix_ITU_R_709_2` + `.SDR`（注意 Swift 中枚举名为大写 `.SDR`）直通硬件 HEVC；
  3. 在 [VideoAssetWriter.swift](../Sources/TeiCore/ScreenRecording/VideoAssetWriter.swift) 严格等待首帧 `.complete` 视频到达后再 `startSession(atSourceTime:)`，关闭帧重排（`AVVideoAllowFrameReorderingKey = false`）并统一开启 `shouldOptimizeForNetworkUse = true`（`moov` 前置）。

### 3.26 无边框录屏框被 `NSWindow.constrainFrameRect` 压在菜单栏下，且同层级控制条被压底点不到
- **现象**：准备态将 `RecordRegionFramePanel` 往屏幕最顶部拖时，框体被强行卡在菜单栏下方 `outerPadding` 处无法上移，但逻辑选区坐标继续上移，导致跟随定位的 `RecordControlBarPanel` 错位跑进框内；且两者同为 `.floating` 层级，拖动红框后红框跃居控制条之上，按钮彻底点不到。
- **根因**：AppKit 默认 `NSWindow.constrainFrameRect(_:to:)` 会把普通层级窗口顶边钳制在 `visibleFrame.maxY`（菜单栏下沿）以下；同时两个同 `level` 的 `NSPanel` 点击即重排 Z 序。
- **解法**：在 [RecordRegionFramePanel.swift](../Sources/TeiCore/ScreenRecording/RecordRegionFramePanel.swift) 与 [RecordControlBarPanel.swift](../Sources/TeiCore/ScreenRecording/RecordControlBarPanel.swift) 中覆写 `constrainFrameRect(_:to:)` 原样返回 `frameRect`，并将红框置于 `.statusBar`、控制条置于 `.statusBar + 1`，既可严丝合缝贴齐屏幕最顶端，又保证控制条永远位于红框之上可点击。

### 3.27 非翻转 `NSGraphicsContext(flipped: false)` 给文字绘制框加高余量会导致提交后整体上跳
- **现象**：行内 `NSTextView`（内部翻转坐标系、顶边对齐）编辑完文字按回车提交后，文字位图层与导出图会凭空向上跳动约 `4pt`。
- **根因**：在 `flipped: false`（Y 轴向上）的 `NSGraphicsContext` 中调用 `NSAttributedString.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])` 时，AppKit 会把首行顶边对齐到 `rect.maxY`；给 `rect.height` 多加 `+4pt` 安全余量，反而把文字顶边整体抬高了 `4pt`。
- **解法**：在 [AnnotationCompositor.swift](../Sources/TeiCore/Annotation/AnnotationCompositor.swift) 与 [AnnotationLayerController.swift](../Sources/TeiCore/Annotation/AnnotationLayerController.swift) 中统一采用 `translateBy(0, height) + scaleBy(1, -1)` 配合 `NSGraphicsContext(cgContext: ctx, flipped: true)` 从顶边向下绘制，保证编辑态、提交位图层与 Retina 导出严格 `0px` 垂直零偏移。

### 3.28 `NSStackView.distribution = .equalSpacing` 会把默认的 `spacing = 8` 当成最小间距，导致紧凑横排按钮互相叠压
- **现象**：横向 `NSStackView` 仅设 `distribution = .equalSpacing` 而未显式归零 `spacing`，当容器宽度小于 `ΣbuttonWidth + (n - 1) * 8` 时，Auto Layout 会打断末尾间距约束，使最右侧两个按钮直接叠在一起。
- **解法**：使用 `.equalSpacing` 均分固定宽度容器时务必显式设 `stack.spacing = 0`（或显式设可满足的更小正数），并在单测中对所有子按钮的转换后 `frame` 断言 `btns[i].maxX < btns[i + 1].minX`。

### 3.29 `NSTextView` 输入法 `setMarkedText` 不触发 `textDidChange`，且单层负 `.strokeWidth` 会吞噬中文细笔画主色
- **现象**：自适应宽度的 `NSTextView` 仅监听 `textDidChange` 时，输入法拼写未上屏拼音（`setMarkedText`）不会撑宽输入框，导致拼音与下划线被右边界裁掉；此外在 `typingAttributes` 直接加负值 `.strokeWidth` 画外描边时，AppKit 沿字形边缘居中描边，内侧半宽会完全覆盖中文主色（红字配白描边输入时全变白，提交后才变红）。
- **解法**：在 [AnnotationTextEditor.swift](../Sources/TeiCore/Annotation/AnnotationTextEditor.swift) 中覆写 `setMarkedText` / `unmarkText` / `insertText` 实时触发布局测宽并显式配置 `markedTextAttributes`；主文字 `typingAttributes` 保持纯填充色，在 `draw(_:)` 中先垫底绘制 `lineJoin = .round` 的外描边层、再调用 `super.draw` 在顶层绘主色与下划线，同时用 `textContainerInset` 留足描边边距并在 `commitNow()` 中补偿 `textContainerOrigin`。

### 3.30 全屏遮罩开启后 `AXUIElementCreateSystemWide()` 会命中自身遮罩，且开屏首帧探测须用 `NSEvent.mouseLocation`
- **现象**：全屏截屏遮罩（`OverlayPanel` 处于 `.screenSaver` 层级）弹出后，若用 `AXUIElementCreateSystemWide()` 探测光标下的 UI 元素，命中的永远是 Tei 自己的全屏面板；此外在 `panel.contentView = rootView` 触发 `viewDidMoveToWindow()` 时面板尚未 `orderFront`，`window.mouseLocationOutsideOfEventStream` 可能返回 `(0, 0)`。
- **解法**：先在 [WindowListProvider.swift](../Sources/TeiCore/WindowDetection/WindowListProvider.swift) 用 `CGWindowListCopyWindowInfo` 过滤自身 PID 拿到真实 Z 序顶层窗口的 `ownerPID`，再在 [AccessibilityElementProbe.swift](../Sources/TeiCore/WindowDetection/AccessibilityElementProbe.swift) 后台串行队列直接调用 `AXUIElementCreateApplication(ownerPID)` 穿透全屏遮罩直达目标应用（并设 `40ms` IPC 超时硬帽防 Electron/挂起进程阻塞）；开屏首帧统一用 `NSEvent.mouseLocation` 减 `snapshot.frame.origin` 在 `makeKeyAndOrderFront` 后立即高亮光标所在窗口。

### 3.31 `NSTextView` 访问 `textStorage` 会回退 TextKit 1，且用 `NSAttributedString.draw(with:)` 垫底描边在大字号中文下会垂直错位 5px
- **现象**：在 `NSTextView.draw(_:)` 中调用 `NSAttributedString.draw(with:options:)` 绘制外描边层时，大字号中文（如 `24px` 对应 `55pt` PingFang SC）外描边比主色文字下沉约 `5px`（顶部仅露 `1px`、底部拖出 `11px` 阴影感）；且访问 `textStorage` 后 `textLayoutManager` 自动变 `nil` 回退为 `NSLayoutManager`，导致之前读取 `textLayoutManager` 的测宽分支失效。
- **根因**：`NSLayoutManager` 对纯中文行高按 PingFang SC 排版（如 `52pt`），而 legacy `NSStringDrawing` 按 SF Pro 混排基线（`61pt`），两套引擎基线不同步；且在 `draw(_:)` 中改主 `layoutManager.addTemporaryAttributes` 又会触发 `invalidateDisplay` 重绘循环。
- **解法**：在 [AnnotationTextEditor.swift](../Sources/TeiCore/Annotation/AnnotationTextEditor.swift) 中为同一份 `NSTextStorage` 挂载第二个镜像 `outlineLayoutManager`（与主 `layoutManager` 共享完全相同的字符、字体、折行与输入法未上屏拼音），在文本/样式变化时仅给 `outlineLayoutManager` 设 `.strokeColor` / `.strokeWidth` 临时属性，在 `draw(_:)` 中先画镜像 `outlineLayoutManager.drawGlyphs` 再调 `super.draw`；实测大号中文四边外描边严格对称（`L/R/T/B = 5px/5px/5px/5px`，`0px` 偏移）且零重绘循环。

### 3.32 `NSTextView` 输入中文拼音时因 PingFang SC 与 SF Pro 基线差异导致文字上下“跳舞”
- **现象**：使用 `.systemFont` 在行内 `NSTextView` 打中文时，每次敲下拼音字母（如 `我的` → `我的 d`），整行文字向下猛跳 3–5pt，按空格上屏变回纯中文（`我的的`）后又猛跳回上方，每打一个字都在上下剧烈抖动；即便用 `NSParagraphStyle.minimumLineHeight/maximumLineHeight` 锁死行高，文字仍会因 `descender` 差异跳动 2pt。
- **根因**：纯中文仅走回退字体 PingFang SC（如 36pt 字号下 `lineHeight = 36pt, baselineFromTop = 31pt`），一旦同行出现拼音拉丁字母即混入 SF Pro（`lineHeight = 43pt, baselineFromTop = 35pt`），`NSLayoutManager` 动态重算行高与基线导致 `loc.y` 在 `31 ↔ 35` 之间反复横跳。
- **解法**：在 [AnnotationTextEditor.swift](../Sources/TeiCore/Annotation/AnnotationTextEditor.swift) 中为 `mainLM` 与 `outlineLayoutManager` 均挂载自定义 `FixedBaselineTypesetter: NSATSTypesetter`，覆写 `willSetLineFragmentRect` 与 `baselineOffset` 将每行锁定为主字体的 `defaultLineHeight(for:)` 与 `defaultBaselineOffset(for:)`；实测 14pt–54pt 全字号范围内「纯中文 ↔ 拼音混排 ↔ 提交导出位图」三者严格 `0px` 零跳动。

### 3.33 macOS 27 `CoreGlyphs` 在 `@1x` 非 Retina 屏上会将 `magnifyingglass` SF Symbol 横向压扁
- **现象**：在 `@2x` Retina 内建屏上 `NSImage(systemSymbolName: "magnifyingglass")`（及 `plus.magnifyingglass`）呈现标准正圆（`24×25px`），但在 `@1x` 外接显示器上同一图标被系统栅格化压扁为横向椭圆（`14×12px`，镜圈 `12×9px`，宽高比高达 `1.33:1`），而相邻的 `circle` / `1.circle` 仍为标准 `13×13px`（`1.00:1`）。
- **解法**：在 [LiquidGlassButton.swift](../Sources/TeiCore/UI/LiquidGlassButton.swift) 中为 `magnifyingglass` 改用纯 CoreGraphics 1:1 矢量模板图像（`NSImage(size:flipped:drawingHandler:)` + `isTemplate = true`），经 `@1x` 与 `@2x` 实测墨迹框均为严格 `1.00:1` 正圆（`13×13px` / `26×26px`），彻底免疫系统 1x 栅格化畸变。

### 3.34 macOS 120fps 录屏 `.mp4` 触发 QuickTime 自动慢动作、HEVC 固定高码率体积暴涨 9× 与 32BGRA 编码瓶颈
- **现象**：120fps 原画（`3024×1964`）写 `.mp4` 且使用 `AVVideoAverageBitRateKey = 50 Mbps` 时，23 秒录屏体积暴涨至 **139 MB**；用 QuickTime Player / 访达空格预览播放时会自动出现慢动作片段且时长不一致、画面卡顿，同时离线精修长达 16 秒。
- **根因**：
  1. macOS 15+ QuickTime / QuickLook 会将缺少 `mdta/com.apple.quicktime.full-frame-rate-playback-intent = 1` 的 `>= 100fps` 视频误判为 iPhone 慢动作素材并自动套用 0.25× 慢放时间轴；而 `AVAssetWriter(fileType: .mp4)` 会静默丢弃 `.quickTimeMetadata`（实测 `meta=[]`），仅 `.mov` 容器会完整写入该原子；
  2. 给 Apple Silicon HEVC 传入 `AVVideoAverageBitRateKey` 会关闭 VBR 恒定质量模式，把静态桌面也硬塞满 50 Mbps（且触发 HEVC High Tier `tier=1` 导致播放器卡顿）；
  3. 离线精修与实时合成使用 `32BGRA`（4B/px）会迫使 VideoToolbox 逐帧执行 RGB→YUV 转换（M5 Pro 仅 95fps，低于 120fps 实时需求）。
- **解法**：
  1. [RecordingModels.swift](../Sources/TeiCore/ScreenRecording/RecordingModels.swift)、[VideoAssetWriter.swift](../Sources/TeiCore/ScreenRecording/VideoAssetWriter.swift) 与 [RecordingPostProcessor.swift](../Sources/TeiCore/ScreenRecording/RecordingPostProcessor.swift) 对 `>= 100fps` 自动使用 `.mov` 并注入 `AVMetadataKey.quickTimeMetadataKeyFullFrameRatePlaybackIntent = 1`（`<= 60fps` 保持 `.mp4`）；
  2. HEVC 切换为纯 VBR 恒定质量 `AVVideoQualityKey`（`0.50 / 0.58 / 0.64`，离线开启 B 帧），同款 23 秒 `3024×1964@120fps` 实测从 **139 MB → ~15.5 MB（缩小 9×）**；
  3. 解码、Metal Lanczos 渲染与写入全链路改用原生 `420v` NV12（内存带宽降 2.67×，编码提速至 **175+ fps**，Metal 2× 渲染 **560 fps**），并用 `VideoAssetWriter.finalMediaDurationSeconds()` 锁相音画精确时长。

### 3.35 录屏 `Rec.709 (1-1-1)` 伽马抬升致暗黑发灰与 `SCStreamConfiguration.backgroundColor` 弱引用闪退陷阱
- **现象**：录制暗色模式桌面或单窗口时，深黑/暗灰背景在 QuickTime / 浏览器回放中明显发灰泛白（不是纯黑）；此外直接将临时 `CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)` 赋给 `SCStreamConfiguration.backgroundColor` 会触发 Swift `unowned(unsafe)` 警告并导致 `SIGSEGV (139)` 崩溃。
- **根因**：
  1. `AVVideoTransferFunction_ITU_R_709_2`（`1-1-1`）在 macOS ColorSync 下对应 `1.96` 伽马，而桌面实际为 `sRGB 2.2` 伽马，实测会把 `sRGB [0, 12, 24, 48]` 抬升发灰至 `[0, 25, 40, 66]`；且 `SCStreamConfiguration.backgroundColor` 默认为透明（`clear`），`CILanczosScaleTransform` 未 `clampedToExtent()` 时也会采样边缘透明像素；
  2. `SCStream.h` 中 `backgroundColor` 声明为 `@property(nonatomic, assign) CGColorRef`，不持有强引用。
- **解法**：
  1. 全录屏色彩管线（[ScreenRecordStreamService.swift](../Sources/TeiCore/ScreenRecording/ScreenRecordStreamService.swift)、[RecordingVideoProcessor.swift](../Sources/TeiCore/ScreenRecording/RecordingVideoProcessor.swift)、[VideoAssetWriter.swift](../Sources/TeiCore/ScreenRecording/VideoAssetWriter.swift)、[RecordingPostProcessor.swift](../Sources/TeiCore/ScreenRecording/RecordingPostProcessor.swift)）统一升级为 **`sRGB (1-13-1)`**（`kCVImageBufferTransferFunction_sRGB` + `CGColorSpace.sRGB`），实测回读 `[0, 12, 24, 48] → [0, 11, 24, 47]` 严格无灰边，并在 Lanczos 前施加 `.clampedToExtent()`；
  2. 将 `pureBlackBackgroundColor` 声明为类级 `private static let` 强持有常驻 `CGColor` 赋给 `config.backgroundColor`，确保单窗口圆角与留边恒为纯黑 `#000000` 且零悬空指针风险。

### 3.36 `SCShareableContent(onScreenWindowsOnly: false)` 会泄漏大量离屏隐藏“幽灵窗口”
- **现象**：做 Dock 悬停窗口预览时，若直接遍历 `SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)` 返回的 `layer == 0` 窗口，明明只有 1 个真实窗口的 Chrome 会冒出 3 个预览卡片（多出 2 条隐藏工具条/地址栏下拉框 `1488×178` 与 `1920×80`），微信会冒出 5 个预览卡片（多出 4 个纯黑空白预分配窗口池 `1163×881`/`1163×849`/`700×640`/`280×380`），Typora 会冒出已关闭回收的离屏窗口。
- **根因**：macOS 上很多原生/Electron/Qt 应用为了秒开或支持全屏过渡，会在 WindowServer 的 `layer == 0` 保留已 `orderOut:` 的隐藏/复用池窗口；这些窗口的 `SCWindow.isOnScreen` 为 `false`，也不在 `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements])` 列表内，但一旦传 `onScreenWindowsOnly: false` 就会全部暴露且还能被 `SCScreenshotManager` 截出空白黑图或孤立工具条。
- **解法**：在 [AppWindowInventoryService.swift](../Sources/TeiCore/DockPreview/AppWindowInventoryService.swift) 中引入 `AXWindows` + `CGWindowList(.optionOnScreenOnly)` 双源交叉校验：
  1. `AXWindows` 通道（`shouldIncludeAXWindow`）仅放行在屏窗口（`scWindow.isOnScreen || onScreenCGList`）、显式最小化窗口（`kAXMinimizedAttribute == true`）或所属应用整体被 `⌘H` 隐藏时的真实窗口；
  2. `SCWindow` 兜底通道（`shouldIncludeFallbackSCWindow`）严格要求 `isOnScreen && onScreenCGList`，并剔除无标题的细长条浮层（`height < 180 || aspect > 4.5`）及小于 `160×100` 的辅助窗，彻底消除 Chrome / 微信 / Typora 的幽灵卡片，同时保留被其他应用完全遮挡的真实窗口与最小化窗口。

### 3.37 Dock 悬停偶尔漏触发的四类竞态与边沿命中陷阱
- **现象**：悬停在右侧 Dock 图标上时偶尔完全不弹出预览浮窗，必须把鼠标挪开再重新移回并完全静止才肯出现。
- **根因**：
  1. `CGRect.contains(CGPoint)` 为半开区间 `[minX, maxX)`，鼠标推到屏幕最右物理边沿（`x == screen.maxX`）直接判为不在热区；且悬停在 32px 小图标外侧的运行小圆点/玻璃留白时，`AXUIElementCopyElementAtPosition` 命中外层 `AXList` 而非 `AXApplicationDockItem`；
  2. 每次 `mouseMoved`（哪怕 1px 手抖）都重置防抖计时器并递增 `probeGeneration`，反复饿死防抖并丢弃刚跑完的 AX 结果；
  3. 离开旧图标启动的 `hideGraceTask` 到期后会调用 `resetState()`，误杀正在探测新图标的 `hoverDebounceTask`；
  4. `discoverWindows` 异步加载期间浮窗尚未出现，微动鼠标会再次触发同一 PID 的 `onHoverApp` 并取消在途 `loadTask`。
- **解法**：在 [DockPreviewModels.swift](../Sources/TeiCore/DockPreview/DockPreviewModels.swift)、[DockHoverMonitor.swift](../Sources/TeiCore/DockPreview/DockHoverMonitor.swift) 与 [DockPreviewCoordinator.swift](../Sources/TeiCore/DockPreview/DockPreviewCoordinator.swift) 中改为闭区间边界判定 + `AXList` 子节点沿 Dock 垂轴延伸条带兜底命中、`<=10pt` 手抖免重置防抖、`hideGraceTask` 严禁打断在途探测、同 PID 正在加载时直接复用在途任务，以及全局 `mouseMoved` 零 Task 分配主线程直通与自动隐藏 Dock 滑出补探。









