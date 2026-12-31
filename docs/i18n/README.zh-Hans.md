<div align="center">

# Tei

**纯原生 macOS 截屏、全屏批注、120Hz 智能跟拍录屏、剪贴板顺序贴图与 0ms Dock 悬停预览**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · **简体中文** · [繁體中文](./README.zh-Hant.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Español](./README.es.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md) · [Português (Brasil)](./README.pt-BR.md) · [Italiano](./README.it.md) · [Русский](./README.ru.md) · [Bahasa Indonesia](./README.id.md)

<br/>

**[下载 macOS v1.0.0 安装包（Apple Silicon DMG / ZIP）](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## 简介

**Tei** 是一款采用**纯 Swift 6** 与 macOS 原生系统框架（**AppKit · ScreenCaptureKit · Metal / CoreImage · VideoToolbox · WebKit · 原生 Liquid Glass**）从零打造的轻量级菜单栏效率工具，**零第三方依赖**。

面向 Apple Silicon 与 macOS 原生液态玻璃深度打磨，将六大高频桌面工作流融合于一体：
- **精准截屏与智能窗口/元素吸附（`F1`）**：突破选框限制的全屏矢量/GPU 批注
- **原生长截屏（`S`）**：自动剥离吸顶/吸底栏与滚动条
- **电影级 120Hz 智能跟拍录屏（`F2`）**：解析弹簧云台、纯黑 sRGB 还原与硬件 HEVC 编码
- **`F3` 剪贴板连续顺序贴图**：支持图片、零底色纯悬浮文字与沙箱 WebKit HTML/SVG 渲染
- **0ms 零延迟 Dock 悬停窗口预览**：独立液态玻璃卡片、单窗直达与 `✕` 一键关窗
- **高精度 OCR 识字与内置 12 种语言**：支持随时热切换

---

## 效果与界面预览

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei 双区滚轮放大镜批注效果" height="240" /><br/>
      <b>双区滚轮放大镜（<code>9</code>）</b><br/>
      <sub>悬停源框滚轮调 0%–100% 圆角/正圆 · 悬停放大窗滚轮调 1.2×–6.0× 倍率</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei 自动递增序号标号与引线效果" height="240" /><br/>
      <b>自动递增序号标号（<code>8</code>）</b><br/>
      <sub>点击递增编号，支持拖拽引出锚点指向线</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei 桌面悬浮贴图与液态玻璃控制栏" height="275" /><br/>
      <b>桌面悬浮贴图与剪贴板历史（<code>F3</code>）</b><br/>
      <sub>支持图片、零底色纯文字与 HTML，悬停浮现液态玻璃操作胶囊</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei 原生液态玻璃百度文字识别设置面板" height="275" /><br/>
      <b>原生液态玻璃高精度 OCR</b><br/>
      <sub>百度高精度识字，内置脱敏凭证设置与自动复制剪贴板</sub>
    </td>
  </tr>
</table>

---

## 核心特性

### 1. 精准截屏与智能窗口/元素吸附（`F1`）
- **零延迟 Retina 截屏**：基于 `ScreenCaptureKit`，支持多显示器、实时圆角与正圆透明裁剪。
- **窗口与 UI 元素自动吸附**：结合 `CGWindowList` Z 序窗口识别与后台辅助功能（`AXUIElement`）元素探测，配合 120Hz 弹簧高亮动画。
- **丝滑选区操控**：支持自由拖移、八向缩放、`Shift` 1:1 正方形锁定、方向键微调、滚轮等比缩放、实时圆角旋钮，以及在批注编辑期间随时调整最终裁剪框。

### 2. 全屏幕矢量与 GPU 批注
- **突破选框的全屏自由编辑**：在屏幕任意位置书写、绘图、标注，白色选框仅作为所见即所得的最终裁剪取景器。
- **完备工具链**：
  - 选择与拉框多选（`V`）
  - 自然笔锋钢笔（`1`），基于运笔速度动态收锋
  - 可调不透明度荧光笔（`2`，`10%–90%` + `Shift` 360° 任意角度直线）
  - 箭头（`3`）、矩形（`4`）与椭圆（`5` — **双击同色实心填充 / 再次双击取消填充**）
  - 像素马赛克（`6`）
  - 行内文字（`7`，双 `NSLayoutManager` 零偏移外描边 + 中文拼音输入 0px 不跳动）
  - 自动递增序号标号（`8`，支持拖出指向引线）
  - 可选区域双区滚轮放大镜（`9`，源框滚轮调圆角 `0%–100%` 正圆，放大窗滚轮调 `1.2×–6.0×` 倍率）
- **二次编辑与多选编组**：支持选中平移、缩放、**360° 自由旋转**（拖拽手柄或悬停滚轮）、框选/Shift 多选/`⌘A` 全选、滚轮无级粗细与颜色切换、等比外描边、50 步撤销重做（`⌘Z` / `⇧⌘Z`）以及自动记忆上次编辑配置。

### 3. 原生长截屏（`S`）
- 默认零权限手动滚动拼接，可选按需开启自动滚动；自动剥离固定顶栏/底栏与浮动滚动条，侧边液态玻璃实时预览长图进度。

### 4. 电影级 120Hz 智能跟拍录屏（`F2`）
- **Cap 风格统一录前入口**：一键切换**全屏 / 悬停独立单窗 / 区域**，支持圆形液态玻璃 3-2-1 倒计时与可任意拖拽的控制条。
- **智能电影跟拍引擎**：闭式解析弹簧云台（240Hz 子步进）、时间加权操作聚类、提前预推镜、退全景零横漂、点击波纹与 Apple Silicon 硬件离线 10× 精修。
- **真 120fps 与纯黑 sRGB 还原**：支持 `24 / 30 / 60 / 120 fps`，全链路 `420v` NV12 + HEVC VBR 硬件编码，120fps 自动写 `.mov` 与 Apple 原速元数据杜绝 QuickTime 误判慢动作，全链路 `sRGB (1-13-1)` 还原纯黑不发灰。
- **音频与实况控制**：支持系统声音内录 + 可选麦克风设备实时软限幅混音、无缝暂停/继续、一键重录及录完自动复制视频文件到剪贴板。

### 5. `F3` 剪贴板连续顺序贴图与桌面贴图
- **历史顺序队列**：连续按 `F3` 按「最新 → 次新 → 更早 → 循环」依次阶梯贴出剪贴板历史；一旦剪贴板写入新内容，立即自动恢复从最新条目开始。
- **图片、纯文字与 HTML 全支持**：
  - **图片与图片文件**：支持弹簧拖拽、`0.2×–5.0×` 滚轮缩放、半透明/边框/点击穿透切换与 `⌘C` 复制。
  - **零底色纯悬浮文字**：无外部框、无背景、无底色，透明高分纯文字（暗描边轻投影深浅背景通读），自动识别代码切等宽字体、识别 `#RRGGBB` 附色块预览，`⌘C` 无损回拷原文本。
  - **原生 WebKit HTML / SVG 解析**：内置沙箱 `WKWebView` 离屏透明高清渲染复制的 HTML5/CSS3/表格/SVG 源码及富排版剪贴板内容，紧贴实际内容边界无多余白底。

### 6. 0ms 零延迟 Dock 悬停液态玻璃窗口预览
- **即时弹出**：支持底部 / 左侧 / 右侧及自动隐藏 Dock，鼠标触碰运行中应用图标即刻以独立原生液态玻璃卡片展示所有真实窗口（免右键）。
- **单窗直达与一键关闭**：单击卡片精准解除最小化并拉起目标单窗；悬停卡片右上角淡出圆形 `✕` 按钮，通过原生 `AXCloseButton` 安全关闭单窗并原地平滑收缩。
- **精准剔除幽灵窗**：交叉校验 `AXWindows` 与 `CGWindowList(.optionOnScreenOnly)`，彻底屏蔽 Chrome 隐藏工具条、微信/Typora 离屏空白缓存窗，同时保留被遮挡窗、最小化窗与 `⌘H` 隐藏应用窗口。

### 7. 高精度 OCR 识字与内置 12 种语言
- 接入百度高精度文字识别（含位置版 / 基础版），内置液态玻璃凭证设置与脱敏密钥框，支持自动静默复制到剪贴板或弹出交互式结果浮窗。
- 完整原生本地化支持 **12 种语言**，支持跟随系统或菜单栏随时热切换。

---

## 全局快捷键

| 快捷键 | 功能 |
| --- | --- |
| `F1` | 截屏 / 批注 / 长截屏 / 区域录屏 / 文字识别 |
| `F2` | 屏幕录制（全屏 / 悬停单窗 / 区域） |
| `F3` | 连续顺序贴出剪贴板历史（图片 / 纯文字 / HTML） |
| `⌥Z` / `⌥=` / `⌥-` | 实时录屏模式手动推拉镜头 / 调节倍率 |
| `Esc` | 取消当前操作或关闭当前贴图 |

---

## 下载安装与源码构建

### 直接下载发行版
前往 **[Releases](https://github.com/dylantsai-dev/Tei/releases/latest)** 下载最新 Apple Silicon 安装包：
- **`Tei-1.0.0-arm64.dmg`** — 双击打开后将 `Tei.app` 拖入「应用程序」
- **`Tei-1.0.0-arm64.zip`** — 解压后直接运行

> **首次打开提示**：未经 Apple 公证的本地构建在其他 Mac 首次运行时，请右键 `Tei.app` → **打开**，或在终端执行一次：
> ```bash
> xattr -dr com.apple.quarantine /Applications/Tei.app
> ```

### 从源码构建
- **系统**：macOS 14.0+（推荐 macOS 26/27 以获得完整原生 `NSGlassEffectView` 液态玻璃体验）
- **芯片**：Apple Silicon（`arm64`）
- **工具链**：Swift 6.0+ / Xcode Command Line Tools（零第三方包依赖）

```bash
# 运行全部单元测试（16 个测试套件，93 项测试）
make test

# 编译、打包 Tei.app、写入 Liquid Glass SDK 标记、签名并启动
make run

# 生成可分发 DMG + ZIP + SHA256SUMS 至 build/dist/
make release-dist
```

### 所需系统权限
- **屏幕录制权限** *（必需）*：截屏、长截屏、屏幕录制与 Dock 窗口缩略图。
- **辅助功能权限** *（按需开启）*：窗口/控件智能吸附、自动长截屏与 Dock 悬停窗口预览/切窗。
- **麦克风权限** *（按需开启）*：录屏时录制人声音轨。

> **开发提示**：在钥匙串访问中创建并信任名为 `Tei Dev` 的本地代码签名证书，可让本地重编后持续保留 macOS TCC 权限。

---

## ☕ 请我喝杯咖啡

如果 **Tei** 帮你提升了日常 macOS 效率、用着顺手，欢迎请作者喝杯咖啡，支持项目持续打磨与迭代！

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="微信赞赏 · 请我喝杯咖啡" width="220" /><br/>
  <sub>微信扫码赞赏 · 感谢每一份支持！</sub>
</div>

---

## 社区与许可协议

- **讨论交流**：[GitHub Discussions](https://github.com/dylantsai-dev/Tei/discussions) · **更新日志**：[CHANGELOG.md](../../CHANGELOG.md) · **贡献指南**：[CONTRIBUTING.md](../../CONTRIBUTING.md) · **安全与隐私**：[SECURITY.md](../../SECURITY.md)
- **开源协议**：**MIT License** — 完整条款见 [LICENSE](../../LICENSE)。
