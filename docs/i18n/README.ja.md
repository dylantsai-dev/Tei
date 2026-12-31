<div align="center">

# Tei

**純ネイティブ macOS スクリーンショット・注釈・120Hz スマート録画・クリップボード連続ピン留め・Dock ホバープレビューツール**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md) · **日本語** · [한국어](./README.ko.md) · [Español](./README.es.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md) · [Português (Brasil)](./README.pt-BR.md) · [Italiano](./README.it.md) · [Русский](./README.ru.md) · [Bahasa Indonesia](./README.id.md)

<br/>

**[macOS v1.0.0 をダウンロード（Apple Silicon DMG / ZIP）](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## 概要

**Tei** は、Swift 6 と Apple ネイティブフレームワークのみで構築された軽量・高品質な macOS メニューバーユーティリティです。Apple Silicon および macOS Liquid Glass に最適化され、サードパーティ依存ゼロで高精度スクリーンショット、フルスクリーン注釈、スクロールキャプチャ、120Hz スマート自動追尾録画、`F3` クリップボード履歴の連続ピン留め（画像・背景なし純テキスト・HTML レンダリング）、高精度 OCR、そして 0ms 遅延なしの Dock ホバーウィンドウプレビューを統合しています。

---

## スクリーンショット

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>デュアルゾーン拡大鏡（<code>9</code>）</b><br/>
      <sub>ソース枠スクロールで 0%–100% 角丸/正円 · レンズ枠スクロールで 1.2×–6.0× 拡大</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>自動連番ステップバッジ（<code>8</code>）</b><br/>
      <sub>クリックで自動連番、ドラッグで引出し線を追加可能</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>フローティングピン &amp; クリップボード履歴（<code>F3</code>）</b><br/>
      <sub>画像・背景なし純粋テキスト・HTML をピン留め、Liquid Glass ツールバー付き</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>ネイティブ Liquid Glass 高精度 OCR</b><br/>
      <sub>Baidu 高精度 OCR 設定・キー保護マスク・クリップボード自動コピー</sub>
    </td>
  </tr>
</table>

---

## 主な機能

- **高精度キャプチャ & 要素スナップ（`F1`）**：`ScreenCaptureKit` による遅延ゼロの Retina 撮影、マルチディスプレイ、透過角丸／正円切り抜き、ウィンドウ・UI 要素への 120Hz スプリング吸着に対応。
- **フルキャンバス・ベクトル／GPU 注釈**：選択枠の外側も含め画面全体で自由に編集可能。選択／範囲複数選択（`V`）、万年筆風ペン（`1`）、不透明度調整蛍光ペン（`2`）、矢印（`3`）、矩形（`4`）・楕円（`5` — **ダブルクリックで同色塗りつぶし／解除を切替**）、モザイク（`6`）、IME 基準線ズレゼロのインラインテキスト（`7`）、連番バッジ（`8`）、2 ゾーンホイールルーペ（`9`）、360° 回転、50 段階 Undo/Redo に対応。
- **ネイティブ・スクロールキャプチャ（`S`）**：手動スクロールおよび任意の自動スクロールに対応し、固定ヘッダー／フッターとスクロールバーを自動除外して結合。
- **120Hz スマート自動追尾録画（`F2`）**：**フルスクリーン／独立ウィンドウ／範囲**をワンクリック切替。解析スプリングによる自動ズーム追尾、クリックリップル、`24/30/60/120 fps`、`420v` NV12 + HEVC VBR ハードウェアエンコード、`sRGB (1-13-1)` 純黒再現、システム音声＋マイクのリアルタイムミキシング、シームレス一時停止／再開に対応。
- **`F3` クリップボード連続ピン留め**：`F3` を連打すると履歴を「最新 → 1 つ前 → さらに前」の順に階段状で画面にピン留めし、新しいコピーが入ると即座に最新順へリセット。画像・**枠も背景もない純透過テキスト**（コード等幅判定・`#RRGGBB` カラースウォッチ対応）・サンドボックス `WebKit` による **HTML / SVG 透過レンダリング**に対応。
- **0ms ゼロ遅延 Dock ホバーウィンドウプレビュー**：下／左／右・自動非表示 Dock に対応し、右クリック不要で独立 Liquid Glass カードを即時表示。クリックで最小化解除＆個別ウィンドウ最前面化、ホバー時の `✕` ボタンで `AXCloseButton` による個別ウィンドウ終了が可能。オフスクリーン幽霊ウィンドウを厳密に除外。
- **高精度 OCR & 12 言語ネイティブ対応**：Baidu 高精度 OCR（自動コピー／オーバーレイ表示切替）と 12 言語の即時ホット切替に対応。

---

## グローバルショートカット

| ショートカット | 動作 |
| --- | --- |
| `F1` | スクリーンショット／注釈／スクロール撮影／範囲録画／OCR |
| `F2` | 画面録画（フルスクリーン／ウィンドウ／範囲） |
| `F3` | クリップボード履歴の連続ピン留め（画像・純テキスト・HTML） |
| `⌥Z` / `⌥=` / `⌥-` | リアルタイム録画時の手動ズーム切替・倍率調整 |
| `Esc` | キャンセルまたはフォーカス中のピンを閉じる |

---

## 動作要件とビルド

- **要件**：macOS 14.0+（macOS 26/27 推奨）、Apple Silicon (`arm64`)、Swift 6.0+

```bash
make test           # 全 93 件のユニットテストを実行（16 Suites）
make run            # ビルド・Tei.app 組み立て・署名・起動
make bundle-release # リリースビルドを作成
```

---

## ☕ コーヒーをおごる

**Tei** が毎日の macOS 作業を快適にしてくれたら、ぜひコーヒー一杯で開発を応援してください！

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>WeChat Pay · ご支援ありがとうございます！</sub>
</div>

---

## ライセンス

詳細は **MIT License** — [LICENSE](../../LICENSE) をご覧ください。
