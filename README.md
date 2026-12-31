<div align="center">

# Tei

**Pure Native macOS Screenshot, Full-Canvas Annotation, 120Hz Smart Recording, Clipboard Pin & 0ms Dock Preview**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](LICENSE)

**English** · [简体中文](docs/i18n/README.zh-Hans.md) · [繁體中文](docs/i18n/README.zh-Hant.md) · [日本語](docs/i18n/README.ja.md) · [한국어](docs/i18n/README.ko.md) · [Español](docs/i18n/README.es.md) · [Deutsch](docs/i18n/README.de.md) · [Français](docs/i18n/README.fr.md) · [Português (Brasil)](docs/i18n/README.pt-BR.md) · [Italiano](docs/i18n/README.it.md) · [Русский](docs/i18n/README.ru.md) · [Bahasa Indonesia](docs/i18n/README.id.md)

<br/>

**[Download v1.0.0 for macOS (Apple Silicon DMG / ZIP)](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="docs/assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## Overview

**Tei** is a lightweight, high-craft macOS menu-bar utility engineered from scratch in **pure Swift 6** and native Apple frameworks (**AppKit · ScreenCaptureKit · Metal / CoreImage · VideoToolbox · WebKit · Native Liquid Glass**) with **zero third-party dependencies**.

Designed for Apple Silicon and macOS Liquid Glass, Tei unifies six everyday workflows into one fast, cohesive tool:
- **Precision Screenshot & Smart Element Snapping (`F1`)** with unconstrained full-screen vector/GPU annotation
- **Native Scrolling Capture (`S`)** with sticky header/footer stripping
- **Cinema-Grade 120Hz Smart Auto-Follow Screen Recording (`F2`)** with analytic spring camera & hardware HEVC
- **Sequential Clipboard Pinning (`F3`)** supporting images, zero-background pure floating text & sandboxed WebKit HTML/SVG
- **0ms Instant Dock Hover Window Preview** with independent Liquid Glass cards & single-window close
- **High-Accuracy OCR & 12 Built-in Languages** with instant hot-switching

---

## Screenshots

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="docs/assets/magnifier.jpg" alt="Tei Dual-Zone Scroll Magnifier Callout" height="240" /><br/>
      <b>Dual-Zone Scroll Magnifier (<code>9</code>)</b><br/>
      <sub>Scroll source frame for 0%–100% circle radius · Scroll lens for 1.2×–6.0× zoom</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="docs/assets/counter.jpg" alt="Tei Auto-Increment Counter Callouts" height="240" /><br/>
      <b>Auto-Increment Counter Callouts (<code>8</code>)</b><br/>
      <sub>Sequential step badges with draggable anchor-dot leaders</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="docs/assets/pins.jpg" alt="Tei Floating Desktop Pins & Liquid Glass Hover Toolbar" height="275" /><br/>
      <b>Floating Desktop Pins &amp; Clipboard History (<code>F3</code>)</b><br/>
      <sub>Pin images, zero-background pure text &amp; HTML with floating glass controls</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="docs/assets/ocr-settings.jpg" alt="Tei Native Liquid Glass Baidu OCR Settings" height="275" /><br/>
      <b>Native Liquid Glass OCR</b><br/>
      <sub>Baidu High-Accuracy OCR with masked credentials &amp; auto-copy</sub>
    </td>
  </tr>
</table>

---

## Key Features

### 1. Precision Screenshot & Smart Element Snapping (`F1`)
- **Zero-lag Retina capture** via `ScreenCaptureKit` with multi-display support and true transparent rounded corners / circular crops.
- **Automatic Window & UI Element Snapping**: Combines Z-ordered `CGWindowList` window bounds with background-threaded Accessibility (`AXUIElement`) element probing and 120Hz spring preview animation.
- **Fluid Region Control**: Drag, resize, `Shift` 1:1 square lock, arrow-key nudging, scroll-wheel proportional zoom, live corner-radius dial, and live resizing of the crop frame even while annotating.

### 2. Full-Canvas Vector & GPU Annotation
- **Unconstrained Full-Screen Editing**: Draw, type, and place callouts anywhere on screen—the selection frame acts purely as a live WYSIWYG export viewfinder.
- **Complete Toolset**:
  - Select / Marquee Multi-Select (`V`)
  - Natural Fountain-Pen Brush (`1`) with velocity-sensitive stroke tapering
  - Translucent Highlighter (`2`) with `10%–90%` opacity & `Shift` 360° straight lines
  - Arrow (`3`), Rectangle (`4`) & Ellipse (`5` — **double-click to toggle same-color solid fill / hollow**)
  - Pixel Mosaic (`6`)
  - Inline Text (`7`) with dual-`NSLayoutManager` crisp outline and 0px IME baseline stability
  - Auto-Increment Counter Badge (`8`) with draggable callout leader
  - Dual-Zone Magnifier (`9`) — scroll over source frame for corner radius `0%–100%` circle, scroll over lens for `1.2×–6.0×` zoom
- **Rich Post-Edit Control**: Select, drag, resize, **360° rotate** (drag handle or hover scroll-wheel), group multi-select (`Shift` / `⌘A` / marquee), scroll-wheel brush width & color switching, proportional outer stroke outline, 50-step Undo/Redo (`⌘Z` / `⇧⌘Z`), and persistent tool preferences.

### 3. Native Scrolling Capture (`S`)
- Supports both zero-permission manual scrolling and optional auto-scroll with automatic sticky header/footer stripping, scrollbar exclusion, live side preview strip, and chunked long-image stitching.

### 4. Cinema-Grade 120Hz Screen Recording (`F2`)
- **Unified Pre-Record Picker**: One-click switch between **Full Screen**, **Hover Window** (`SCContentFilter(desktopIndependentWindow:)`), and draggable **Region**, with optional Liquid Glass 3-2-1 countdown.
- **Cap-Grade Smart Auto-Follow**: Analytic spring camera engine (`240Hz` sub-stepping), time-weighted cursor clustering, anticipation zoom-in, zero-drift zoom-out, click ripples, and offline Apple Silicon hardware post-processing.
- **True 120fps & Pure Black Fidelity**: Supports `24 / 30 / 60 / 120 fps`, full-pipeline `420v` NV12 + HEVC VBR hardware encoding, Apple `full-frame-rate-playback-intent` `.mov` tagging for 120fps (zero QuickTime slow-mo misdetection), and exact `sRGB (1-13-1)` color reproduction.
- **Audio & Live HUD**: System audio + selectable microphone track with real-time soft-limited mixer, pause/resume with seamless PTS shifting, one-click restart, draggable live control bar, and optional auto-copy file to clipboard.

### 5. Sequential Clipboard Pinning (`F3`) & Floating Pins
- **Sequential History Stack**: Press `F3` repeatedly to pin clipboard items in reverse chronological order (`newest → previous → earlier`) with automatic cascade spacing; copying any new content immediately resets the sequence back to the newest item.
- **Images, Pure Floating Text & Live HTML**:
  - **Images & Image Files**: Pinned cleanly with spring drag, `0.2×–5.0×` scroll zoom, opacity/border/click-through toggles, and `⌘C` copy.
  - **Pure Floating Text**: Zero box, zero background, zero border—crisp transparent Retina text with subtle outline for universal dark/light legibility, code mono detection, `#RRGGBB` color swatch preview, and lossless `⌘C` plain-text copy.
  - **HTML / SVG Parsing**: Native sandboxed `WebKit` (`WKWebView`) off-screen rendering for HTML5/CSS3/tables/SVG snippets and rich clipboard HTML, with tight content bounding and transparent edges.

### 6. Instant Dock Hover Window Preview
- **0ms Zero-Delay Response**: Hover any running app icon on a bottom, left, right, or auto-hidden Dock to instantly view independent native Liquid Glass window preview cards—no right-click required.
- **Precision Window Control**: Single-click a card to unminimize and raise that exact window; hover a card to reveal the circular `✕` button to natively close that single window via `AXCloseButton` with in-place panel shrink.
- **Zero Phantom Windows**: Cross-checks `AXWindows` and `CGWindowList(.optionOnScreenOnly)` to eliminate hidden off-screen pool/toolbar windows while keeping buried, minimized, and `⌘H`-hidden real windows.

### 7. High-Accuracy OCR & 12 Built-in Languages
- Built-in Baidu High-Accuracy OCR (`accurate` / `accurate_basic`) with in-app Liquid Glass credential setup, masked secret field, configurable auto-copy to clipboard or interactive selectable result overlay.
- Complete native localization in **12 languages** (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`, `es`, `de`, `fr`, `pt-BR`, `it`, `ru`, `id`) with instant hot-switching.

---

## Global Shortcuts

| Shortcut | Action |
| --- | --- |
| `F1` | Start Screenshot / Annotation / Scroll Capture / Region Record / OCR |
| `F2` | Start Screen Recording (Full Screen / Hover Window / Region) |
| `F3` | Sequentially Pin Clipboard History (Images, Pure Text, HTML) |
| `⌥Z` / `⌥=` / `⌥-` | Manual Zoom Toggle / Zoom Step (Real-Time Recording Mode) |
| `Esc` | Cancel Capture or Close Focused Pin |

---

## Installation & Build

### Download Prebuilt Release
Grab the latest Apple Silicon installer from **[Releases](https://github.com/dylantsai-dev/Tei/releases/latest)**:
- **`Tei-1.0.0-arm64.dmg`** — Drag `Tei.app` into `Applications`
- **`Tei-1.0.0-arm64.zip`** — Unzip and run directly

> **First Launch Tip**: For locally signed builds without Apple Developer ID notarization, right-click `Tei.app` → **Open**, or run:
> ```bash
> xattr -dr com.apple.quarantine /Applications/Tei.app
> ```

### Build from Source
- **OS**: macOS 14.0+ (macOS 26/27 recommended for native `NSGlassEffectView` Liquid Glass)
- **Architecture**: Apple Silicon (`arm64`)
- **Toolchain**: Swift 6.0+ / Xcode Command Line Tools (zero third-party packages)

```bash
# Run full unit test suite (93 tests across 16 suites)
make test

# Build, assemble Tei.app, stamp SDK for Liquid Glass, code sign, and launch
make run

# Package distributable DMG + ZIP + SHA256SUMS into build/dist/
make release-dist
```

### macOS Permissions
- **Screen Recording** *(Required)*: Needed for screenshots, scrolling capture, screen recording, and Dock window thumbnails.
- **Accessibility** *(Optional, on-demand)*: Enables UI element snapping, auto-scroll capture, and Dock hover window preview/switching.
- **Microphone** *(Optional, on-demand)*: Enables voice track recording.

> **Developer Tip**: Create and trust a local Code Signing certificate named `Tei Dev` in Keychain Access so macOS TCC permissions persist across local rebuilds.

---

## Project Structure

```text
Sources/
├── Tei/                    # App entry point
└── TeiCore/
    ├── Annotation/         # Vector/GPU annotations, inline IME text, magnifier, compositor
    ├── App/                # AppCoordinator, AppConfiguration, AppDelegate
    ├── Capture/            # ScreenCaptureKit display capture & permissions
    ├── Config/             # Versioned JSON ConfigStore & TeiSettings
    ├── DockPreview/        # Dock hover monitor, window inventory, Liquid Glass cards
    ├── Localization/       # 12-language localization tables
    ├── MenuBar/            # StatusBarController & StatusMenuBuilder
    ├── OCR/                # Baidu OCR service, token manager & Liquid Glass UI
    ├── Overlay/            # Selection engine, canvas, spring motion, toolbar
    ├── Pin/                # Floating pins, F3 clipboard history, text & WebKit HTML renderers
    ├── ScreenRecording/    # 120Hz SCStream, AutoDirector, Metal/CI processor, HEVC writer
    ├── ScrollCapture/      # Pixel stitcher, chunked canvas builder, live preview
    ├── System/             # Carbon hotkeys, lazy PNG pasteboard, file saver, launch at login
    ├── UI/                 # LiquidGlassSurfaceView, GlassPanelContainerView, toasts
    └── WindowDetection/    # CGWindowList Z-order & Accessibility element probe
Tests/TeiCoreTests/         # 16 Swift Testing suites (93 tests)
docs/PITFALLS.md            # Engineering notes & macOS pitfall log
```

---

## ☕ Buy Me a Coffee

If **Tei** saves you time and makes your macOS workflow feel smoother, consider buying me a coffee to support continued polish and new features!

<div align="center">
  <img src="docs/assets/sponsor-wechat.jpg" alt="Sponsor Tei via WeChat Pay" width="220" /><br/>
  <sub>WeChat Pay · Thank you for your support!</sub>
</div>

---

## Community & License

- **Discussions**: [GitHub Discussions](https://github.com/dylantsai-dev/Tei/discussions) · **Changelog**: [CHANGELOG.md](CHANGELOG.md) · **Contributing**: [CONTRIBUTING.md](CONTRIBUTING.md) · **Security**: [SECURITY.md](SECURITY.md)
- **License**: **MIT License** — see [LICENSE](LICENSE) for full terms.
