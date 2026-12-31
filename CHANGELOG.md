# Changelog

All notable changes to **Tei** are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-12-31

### Added
- **Precision Screenshot & Smart Snapping (`F1`)**: Multi-display Retina capture via `ScreenCaptureKit`, transparent rounded/circular crops, Z-ordered `CGWindowList` + background `AXUIElement` 120Hz spring snapping, and live crop-frame resizing during annotation.
- **Full-Canvas Vector & GPU Annotation**: Unconstrained full-screen editing with Select/Marquee (`V`), velocity-sensitive Fountain Pen (`1`), Translucent Highlighter (`2` with `10%–90%` opacity & `Shift` 360° lines), Arrow (`3`), Rectangle (`4`) & Ellipse (`5` with double-click same-color solid fill toggle), Pixel Mosaic (`6`), 0px-baseline-stable Inline IME Text (`7`), Auto-Increment Counter Callouts (`8`), Dual-Zone Scroll Magnifier (`9`), 360° rotation, proportional outer stroke outline, 50-step Undo/Redo, and persistent tool preferences.
- **Native Scrolling Capture (`S`)**: Manual and optional auto-scroll stitching with sticky header/footer stripping, scrollbar exclusion, and live side preview.
- **Cinema-Grade 120Hz Screen Recording (`F2`)**: Unified Full Screen / Hover Window / Region picker, 3-2-1 Liquid Glass countdown, analytic-spring Auto-Follow camera (`240Hz` sub-stepping), click ripples, `24/30/60/120 fps`, `420v` NV12 + HEVC VBR hardware encoding, Apple `full-frame-rate-playback-intent` `.mov` tagging, `sRGB (1-13-1)` true-black color reproduction, system audio + selectable microphone real-time mixer, pause/resume, and offline Apple Silicon hardware post-processing.
- **Sequential Clipboard Pinning (`F3`) & Floating Pins**: Reverse-chronological clipboard history pinning with automatic reset on new copies; supports images, zero-background transparent floating text (with code mono detection and `#RRGGBB` swatches), and sandboxed `WebKit` off-screen HTML/SVG rendering.
- **0ms Instant Dock Hover Window Preview**: Independent native Liquid Glass cards on bottom/left/right/auto-hidden Docks, single-click unminimize & raise, hover `✕` close button (`AXCloseButton`) with in-place panel shrink, and `AXWindows` × `CGWindowList` phantom-window filtering.
- **High-Accuracy OCR & 12 Built-in Languages**: Built-in Baidu High-Accuracy OCR settings panel with masked credentials and complete native localization across `en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`, `es`, `de`, `fr`, `pt-BR`, `it`, `ru`, and `id`.
- **Packaging & Testing**: 16 Swift Testing suites (93 unit tests) and automated Apple Silicon `.dmg` / `.zip` / `SHA256SUMS.txt` release packaging script.

[1.0.0]: https://github.com/dylantsai-dev/Tei/releases/tag/v1.0.0
