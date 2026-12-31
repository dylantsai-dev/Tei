<div align="center">

# Tei

**Rein natives macOS-Dienstprogramm für Screenshots, Annotationen, 120Hz Smart-Aufnahmen, sequenzielles Zwischenablage-Pinnen & Dock-Fenstervorschau**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Español](./README.es.md) · **Deutsch** · [Français](./README.fr.md) · [Português (Brasil)](./README.pt-BR.md) · [Italiano](./README.it.md) · [Русский](./README.ru.md) · [Bahasa Indonesia](./README.id.md)

<br/>

**[Tei v1.0.0 für macOS herunterladen (Apple Silicon DMG / ZIP)](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## Überblick

**Tei** ist ein leichtgewichtiges macOS-Menüleistenprogramm, vollständig in reinem Swift 6 und nativen Apple-Frameworks entwickelt. Optimiert für Apple Silicon und macOS Liquid Glass vereint es präzise Screenshots mit automatischem Element-Snapping, Vollbild-Vektorannotationen, Scroll-Aufnahmen, 120Hz Smart-Follow-Bildschirmaufnahmen, sequenzielles `F3`-Anheften der Zwischenablage (Bilder, reiner schwebender Text & HTML-Rendering), hochpräzises OCR und verzögerungsfreie (0ms) Dock-Hover-Fenstervorschauen.

---

## Screenshots

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>Zwei-Zonen-Scroll-Lupe (<code>9</code>)</b><br/>
      <sub>Scrollen über Quellrahmen für 0%–100% Radius · über Lupe für 1.2×–6.0× Zoom</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>Automatische Schrittzähler (<code>8</code>)</b><br/>
      <sub>Fortlaufende Nummern-Badges mit ziehbarer Hinweislinie</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>Schwebende Desktop-Pins &amp; Zwischenablage (<code>F3</code>)</b><br/>
      <sub>Bilder, reiner Text ohne Hintergrund &amp; HTML mit Liquid-Glass-Leiste</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>Natives Liquid-Glass-OCR</b><br/>
      <sub>Baidu High-Accuracy OCR mit maskierten Zugangsdaten &amp; Auto-Copy</sub>
    </td>
  </tr>
</table>

---

## Hauptfunktionen

- **Präzise Screenshots & Element-Snapping (`F1`)**: Verzögerungsfreie Retina-Erfassung über `ScreenCaptureKit`, Multi-Display-Unterstützung, echte transparente abgerundete Ecken/Kreise, 120Hz-Feder-Einrasten an Fenstern & UI-Elementen sowie nachträgliche Rahmenanpassung während des Annotierens.
- **Vollbild-Vektor- & GPU-Annotationen**: Auswahl & Rahmen-Mehrfachauswahl (`V`), Füllfederhalter-Pinsel (`1`), Textmarker mit regelbarer Deckkraft (`2`), Pfeil (`3`), Rechteck (`4`) & Ellipse (`5` — **Doppelklick schaltet farbgleiche Vollfüllung um**), Mosaik (`6`), Inline-Text ohne Grundlinien-Springen (`7`), fortlaufende Nummerierung (`8`), Zwei-Zonen-Lupe per Mausrad (`9`), 360°-Drehung und 50-stufiges Rückgängig/Wiederholen.
- **Natives Scroll-Capture (`S`)**: Manuelles oder optional automatisches Scrollen mit Entfernung fixer Kopf-/Fußzeilen und Scrollbalken sowie seitlicher Live-Vorschau.
- **120Hz Smart-Follow-Bildschirmaufnahme (`F2`)**: Einheitliche Auswahl (**Vollbild / Einzelfenster / Bereich**), 3-2-1-Liquid-Glass-Countdown, analytische Feder-Kameraführung, Klick-Wellen, `24/30/60/120 fps`, `420v`-NV12- + HEVC-VBR-Hardware-Encoding, präzise `sRGB (1-13-1)`-Schwarzdarstellung sowie Systemaudio- + Mikrofon-Mischer.
- **Sequenzielles Zwischenablage-Anheften (`F3`)**: Wiederholtes Drücken von `F3` heftet Einträge kaskadiert in umgekehrter Reihenfolge an; jeder neue Kopiervorgang setzt die Reihenfolge sofort auf den neuesten Eintrag zurück. Unterstützt Bilder, **rahmen- und hintergrundlosen reinen Schwebetext** (inkl. Code-Erkennung & `#RRGGBB`-Farbfeld) sowie isoliertes **`WebKit`-HTML/SVG-Rendering**.
- **Sofortige Dock-Hover-Fenstervorschau (0ms)**: Eigenständige Liquid-Glass-Karten ohne Rechtsklick für Dock unten/links/rechts oder automatisch ausgeblendet; Klick holt exakt das gewählte Fenster nach vorn, `✕` schließt einzelne Fenster nativ per `AXCloseButton`, ohne Geisterfenster.
- **Hochpräzises OCR & 12 integrierte Sprachen**: Integriertes Baidu-OCR (Auto-Kopie oder interaktives Overlay) und sofortiger Sprachwechsel zwischen 12 Sprachen.

---

## Globale Tastenkürzel

| Tastenkürzel | Aktion |
| --- | --- |
| `F1` | Screenshot / Annotation / Scroll-Capture / Bereichsaufnahme / OCR |
| `F2` | Bildschirmaufnahme (Vollbild / Fenster / Bereich) |
| `F3` | Zwischenablage-Verlauf sequenziell anheften (Bilder / Reintext / HTML) |
| `⌥Z` / `⌥=` / `⌥-` | Manueller Zoom während der Echtzeitaufnahme |
| `Esc` | Vorgang abbrechen oder fokussierten Pin schließen |

---

## Voraussetzungen & Build

- **System**: macOS 14.0+ (macOS 26/27 empfohlen), Apple Silicon (`arm64`), Swift 6.0+

```bash
make test           # Alle 93 Unit-Tests ausführen (16 Suites)
make run            # Kompilieren, Tei.app bündeln, signieren & starten
make bundle-release # Release-Bundle erstellen
```

---

## ☕ Spendier mir einen Kaffee

Wenn **Tei** deinen macOS-Alltag schneller macht, spendier mir gerne einen Kaffee für die Weiterentwicklung!

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>WeChat Pay · Vielen Dank für deine Unterstützung!</sub>
</div>

---

## Lizenz

Vollständige Bedingungen siehe **MIT License** — [LICENSE](../../LICENSE).
