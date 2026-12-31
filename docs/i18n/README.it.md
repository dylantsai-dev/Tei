<div align="center">

# Tei

**Utility macOS 100% nativa per screenshot, annotazioni, registrazione smart a 120Hz, fissaggio sequenziale degli appunti e anteprima finestre nel Dock**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Español](./README.es.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md) · [Português (Brasil)](./README.pt-BR.md) · **Italiano** · [Русский](./README.ru.md) · [Bahasa Indonesia](./README.id.md)

<br/>

**[Scarica Tei v1.0.0 per macOS (Apple Silicon DMG / ZIP)](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## Panoramica

**Tei** è un’utility leggera per la barra dei menu di macOS scritta interamente in Swift 6 puro e framework nativi Apple. Ottimizzata per Apple Silicon e macOS Liquid Glass senza dipendenze esterne, integra cattura schermo con aggancio automatico agli elementi UI, annotazione vettoriale a schermo intero, cattura a scorrimento, registrazione smart a 120Hz, fissaggio sequenziale degli appunti con `F3` (immagini, testo fluttuante puro e rendering HTML), OCR ad alta precisione e anteprima istantanea (0ms) delle finestre al passaggio sul Dock.

---

## Screenshot

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>Lente d’ingrandimento a doppia zona (<code>9</code>)</b><br/>
      <sub>Rotella sulla sorgente per raggio 0%–100% · sulla lente per zoom 1.2×–6.0×</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>Contatori progressivi con linea guida (<code>8</code>)</b><br/>
      <sub>Badge numerati in sequenza con linea di richiamo trascinabile</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>Pin fluttuanti e cronologia appunti (<code>F3</code>)</b><br/>
      <sub>Immagini, testo puro senza sfondo e HTML con barra Liquid Glass</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>OCR nativo Liquid Glass</b><br/>
      <sub>Baidu OCR ad alta precisione con chiavi mascherate e copia automatica</sub>
    </td>
  </tr>
</table>

---

## Funzionalità principali

- **Cattura precisa e aggancio automatico (`F1`)**: Acquisizione Retina senza latenza via `ScreenCaptureKit`, supporto multi-monitor, angoli arrotondati o ritaglio circolare trasparente, aggancio elastico a 120Hz su finestre ed elementi UI e ridimensionamento del riquadro anche durante l’annotazione.
- **Annotazione vettoriale e GPU a schermo intero**: Selezione e multiselezione a riquadro (`V`), penna stilografica naturale (`1`), evidenziatore con opacità regolabile (`2`), freccia (`3`), rettangolo (`4`) ed ellisse (`5` — **doppio clic per alternare riempimento pieno dello stesso colore / contorno**), mosaico (`6`), testo inline stabile (`7`), badge numerati automatici (`8`), lente a doppia zona con rotellina (`9`), rotazione a 360° e 50 livelli di annulla/ripeti.
- **Cattura a scorrimento nativa (`S`)**: Scorrimento manuale o automatico opzionale con rimozione di barre fisse e scrollbar, più anteprima laterale in tempo reale.
- **Registrazione smart a 120Hz (`F2`)**: Selettore unificato (**Schermo intero / Finestra / Area**), conto alla rovescia Liquid Glass 3-2-1, inseguimento automatico con molle analitiche, onde di clic, `24/30/60/120 fps`, codifica hardware HEVC VBR `420v` NV12, neri puri `sRGB (1-13-1)` e mixer audio di sistema + microfono.
- **Fissaggio sequenziale degli appunti (`F3`)**: Premi `F3` più volte per fissare la cronologia a cascata dal più recente al più vecchio; ogni nuova copia ripristina subito l’ordine dal contenuto più recente. Supporta immagini, **testo fluttuante trasparente senza bordi né sfondo** (rilevamento codice e campione `#RRGGBB`) e **rendering HTML / SVG via `WebKit`** in sandbox.
- **Anteprima istantanea finestre nel Dock (0ms)**: Schede Liquid Glass indipendenti senza clic destro per Dock in basso, sinistra, destra o a scomparsa; clic per ripristinare e portare in primo piano la finestra esatta, pulsante `✕` al passaggio per chiudere singole finestre via `AXCloseButton`, senza finestre fantasma.
- **OCR ad alta precisione e 12 lingue native**: OCR Baidu (copia automatica o pannello interattivo) e cambio immediato tra 12 lingue.

---

## Scorciatoie globali

| Scorciatoia | Azione |
| --- | --- |
| `F1` | Cattura / Annotazione / Scorrimento / Registrazione area / OCR |
| `F2` | Registrazione schermo (Schermo intero / Finestra / Area) |
| `F3` | Fissa sequenzialmente la cronologia degli appunti (Immagini / Testo puro / HTML) |
| `⌥Z` / `⌥=` / `⌥-` | Zoom manuale durante la registrazione in tempo reale |
| `Esc` | Annulla operazione o chiudi l’elemento fissato attivo |

---

## Requisiti e compilazione

- **Requisiti**: macOS 14.0+ (macOS 26/27 consigliato), Apple Silicon (`arm64`), Swift 6.0+

```bash
make test           # Esegue tutti i 93 test unitari (16 suite)
make run            # Compila, crea Tei.app, firma e avvia
make bundle-release # Genera il bundle Release
```

---

## ☕ Offrimi un caffè

Se **Tei** rende più fluido il tuo lavoro su macOS, offrimi un caffè per sostenere il progetto!

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>WeChat Pay · Grazie per il supporto!</sub>
</div>

---

## Licenza

Vedi **MIT License** — [LICENSE](../../LICENSE) per i termini completi.
