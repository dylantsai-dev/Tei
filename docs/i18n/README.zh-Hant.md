<div align="center">

# Tei

**純原生 macOS 截圖、全螢幕批註、120Hz 智慧跟拍錄影、剪貼簿順序貼圖與 Dock 懸停視窗預覽工具**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · **繁體中文** · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Español](./README.es.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md) · [Português (Brasil)](./README.pt-BR.md) · [Italiano](./README.it.md) · [Русский](./README.ru.md) · [Bahasa Indonesia](./README.id.md)

<br/>

**[下載 macOS v1.0.0 安裝包（Apple Silicon DMG / ZIP）](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## 簡介

**Tei** 是一款以純 Swift 6 與 macOS 原生框架打造的輕量級選單列效率工具，專為 Apple Silicon 與 macOS 原生液態玻璃（Liquid Glass）最佳化。零第三方依賴，整合精準截圖與元素吸附、全螢幕向量批註、原生長截圖、電影級 120Hz 智慧跟拍錄影、`F3` 剪貼簿連續順序貼圖（圖片 / 零底色純文字 / WebKit HTML 解析）、高精度 OCR 辨識與 0ms 零延遲 Dock 懸停視窗預覽。

---

## 效果與介面預覽

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>雙區滾輪放大鏡（<code>9</code>）</b><br/>
      <sub>懸停源框滾輪調 0%–100% 圓角/正圓 · 懸停放大窗滾輪調 1.2×–6.0× 倍率</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>自動遞增序號標記（<code>8</code>）</b><br/>
      <sub>點擊自動遞增編號，支援拖曳拉出錨點指向線</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>桌面懸浮貼圖與剪貼簿歷史（<code>F3</code>）</b><br/>
      <sub>支援圖片、零底色純文字與 HTML，懸停浮現液態玻璃操作欄</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>原生液態玻璃高精度 OCR</b><br/>
      <sub>百度高精度辨識，內建脫敏憑證設定與自動複製剪貼簿</sub>
    </td>
  </tr>
</table>

---

## 核心功能

- **精準截圖與自動吸附（`F1`）**：基於 `ScreenCaptureKit` 零延遲 Retina 擷取，支援多螢幕、透明圓角/正圓裁切、視窗與 UI 輔助元素 120Hz 彈簧吸附，以及批註期間隨時調整裁切框。
- **全螢幕向量與 GPU 批註**：全螢幕任意位置自由繪圖與打字；內建選取與拉框多選（`V`）、自然筆鋒鋼筆（`1`）、可調不透明度螢光筆（`2`）、箭頭（`3`）、矩形（`4`）與橢圓（`5` — **雙擊同色實心填滿 / 再次雙擊取消**）、馬賽克（`6`）、零跳動行內文字（`7`）、自動遞增序號標記（`8`）及雙區滾輪放大鏡（`9`），支援 360° 自由旋轉、等比外描邊與 50 步復原/重做。
- **原生長截圖（`S`）**：支援手動捲動與選用自動捲動拼接，自動去除固定頂/底欄與捲軸，側邊即時預覽進度。
- **電影級 120Hz 智慧跟拍錄影（`F2`）**：一鍵切換**全螢幕 / 獨立單窗 / 區域**，支援 3-2-1 液態玻璃倒數、解析彈簧自動跟拍、點擊波紋、`24/30/60/120 fps`、`420v` NV12 + HEVC VBR 硬體編碼、`sRGB (1-13-1)` 純黑還原，以及系統音訊 + 麥克風即時混音與無縫暫停/續錄。
- **`F3` 剪貼簿連續順序貼圖**：連續按 `F3` 依「最新 → 次新 → 更早」階梯貼出圖片、**無底色無邊框純懸浮文字**（支援程式碼等寬字體與 `#RRGGBB` 色票）及原生 `WebKit` 透明高清渲染的 **HTML / SVG**；剪貼簿一有新內容立即重設回最新項目。
- **0ms 零延遲 Dock 懸停液態玻璃視窗預覽**：支援下/左/右與自動隱藏 Dock，免右鍵即時浮現獨立原生液態玻璃卡片；單擊精準拉起單窗，懸停點 `✕` 透過原生 `AXCloseButton` 關閉單窗，並精準過濾離屏幽靈視窗。
- **高精度 OCR 與 12 種語言**：內建百度高精度文字辨識（自動複製或結果浮窗）與 12 語系即時熱切換。

---

## 全域快速鍵

| 快速鍵 | 功能 |
| --- | --- |
| `F1` | 截圖 / 批註 / 長截圖 / 區域錄影 / 文字辨識 |
| `F2` | 螢幕錄影（全螢幕 / 單窗 / 區域） |
| `F3` | 連續順序貼出剪貼簿歷史（圖片 / 純文字 / HTML） |
| `⌥Z` / `⌥=` / `⌥-` | 即時錄影模式手動縮放鏡頭 / 調整倍率 |
| `Esc` | 取消目前操作或關閉焦點貼圖 |

---

## 建置與測試

需求：macOS 14.0+（建議 macOS 26/27）、Apple Silicon (`arm64`)、Swift 6.0+。

```bash
make test           # 執行全部 93 項單元測試（16 Suites）
make run            # 編譯、打包 Tei.app、簽署並啟動
make bundle-release # 建置 Release 套件
```

---

## ☕ 請我喝杯咖啡

如果 **Tei** 提升了你的 macOS 日常效率，歡迎請作者喝杯咖啡，支持專案持續打磨與更新！

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>微信掃碼贊賞 · 感謝你的支持！</sub>
</div>

---

## 授權條款

完整條款見 **MIT License** — [LICENSE](../../LICENSE)。
