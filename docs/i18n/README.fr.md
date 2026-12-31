<div align="center">

# Tei

**Utilitaire macOS 100 % natif : capture d’écran, annotation, enregistrement intelligent 120Hz, épinglage séquentiel du presse-papiers et aperçu des fenêtres du Dock**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Español](./README.es.md) · [Deutsch](./README.de.md) · **Français** · [Português (Brasil)](./README.pt-BR.md) · [Italiano](./README.it.md) · [Русский](./README.ru.md) · [Bahasa Indonesia](./README.id.md)

<br/>

**[Télécharger Tei v1.0.0 pour macOS (Apple Silicon DMG / ZIP)](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## Présentation

**Tei** est un utilitaire léger de barre des menus pour macOS conçu en pur Swift 6 avec les frameworks natifs d’Apple. Optimisé pour Apple Silicon et macOS Liquid Glass sans aucune dépendance externe, il réunit capture d’écran avec magnétisme intelligent des éléments, annotation vectorielle plein écran, capture défilante, enregistrement 120Hz avec suivi automatique, épinglage séquentiel du presse-papiers (`F3` : images, texte flottant pur et rendu HTML), OCR haute précision et aperçu instantané (0ms) des fenêtres au survol du Dock.

---

## Captures d’écran

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>Loupe interactive double zone (<code>9</code>)</b><br/>
      <sub>Molette sur la source pour rayon 0%–100% · sur la loupe pour zoom 1.2×–6.0×</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>Compteurs automatiques avec repères (<code>8</code>)</b><br/>
      <sub>Pastilles numérotées automatiquement avec ligne de rappel déplaçable</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>Épingles flottantes &amp; presse-papiers (<code>F3</code>)</b><br/>
      <sub>Images, texte pur sans fond &amp; HTML avec barre flottante Liquid Glass</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>OCR natif Liquid Glass</b><br/>
      <sub>OCR haute précision Baidu avec identifiants masqués &amp; copie automatique</sub>
    </td>
  </tr>
</table>

---

## Fonctionnalités clés

- **Capture précise & magnétisme intelligent (`F1`)** : Capture Retina sans latence via `ScreenCaptureKit`, multi-écrans, coins arrondis ou découpe circulaire transparente, accrochage à ressort 120Hz sur les fenêtres et éléments d’interface, et redimensionnement du cadre même pendant l’annotation.
- **Annotation vectorielle & GPU plein écran** : Sélection et multisélection par cadre (`V`), stylo plume naturel (`1`), surligneur à opacité réglable (`2`), flèche (`3`), rectangle (`4`) & ellipse (`5` — **double-clic pour basculer le remplissage plein de même couleur**), mosaïque (`6`), texte intégré sans saut de ligne de base (`7`), numérotation automatique (`8`), loupe à double zone à la molette (`9`), rotation 360° et 50 niveaux d’annulation/rétablissement.
- **Capture défilante native (`S`)** : Défilement manuel ou automatique en option avec suppression des en-têtes/pieds fixes et barres de défilement, plus aperçu latéral en temps réel.
- **Enregistrement intelligent 120Hz (`F2`)** : Sélecteur unifié (**Plein écran / Fenêtre / Zone**), compte à rebours Liquid Glass 3-2-1, suivi de caméra par ressorts analytiques, ondes de clic, `24/30/60/120 ips`, encodage matériel HEVC VBR `420v` NV12, fidélité des noirs purs `sRGB (1-13-1)` et mixeur audio système + microphone.
- **Épinglage séquentiel du presse-papiers (`F3`)** : Appuyez plusieurs fois sur `F3` pour épingler l’historique en cascade du plus récent au plus ancien ; toute nouvelle copie réinitialise immédiatement l’ordre au dernier élément. Prend en charge images, **texte flottant pur sans cadre ni fond** (détection de code & pastille `#RRGGBB`) et **rendu HTML / SVG via `WebKit`** en bac à sable.
- **Aperçu instantané des fenêtres du Dock (0ms)** : Cartes Liquid Glass indépendantes sans clic droit (Dock en bas, à gauche, à droite ou masqué) ; clic pour restaurer et afficher la fenêtre exacte, bouton `✕` au survol pour fermer une fenêtre via `AXCloseButton`, sans fenêtres fantômes.
- **OCR haute précision & 12 langues intégrées** : OCR Baidu (copie automatique ou panneau interactif) et changement instantané parmi 12 langues.

---

## Raccourcis globaux

| Raccourci | Action |
| --- | --- |
| `F1` | Capture / Annotation / Défilement / Enregistrement de zone / OCR |
| `F2` | Enregistrement d’écran (Plein écran / Fenêtre / Zone) |
| `F3` | Épinglage séquentiel de l’historique du presse-papiers (Images / Texte pur / HTML) |
| `⌥Z` / `⌥=` / `⌥-` | Zoom manuel pendant l’enregistrement en temps réel |
| `Esc` | Annuler l’opération ou fermer l’épingle active |

---

## Prérequis et compilation

- **Configuration** : macOS 14.0+ (macOS 26/27 recommandé), Apple Silicon (`arm64`), Swift 6.0+

```bash
make test           # Lancer les 93 tests unitaires (16 suites)
make run            # Compiler, assembler Tei.app, signer et lancer
make bundle-release # Générer le bundle Release
```

---

## ☕ Offrez-moi un café

Si **Tei** vous fait gagner du temps sur macOS, n’hésitez pas à m’offrir un café pour soutenir le projet !

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>WeChat Pay · Merci pour votre soutien !</sub>
</div>

---

## Licence

Voir **MIT License** — [LICENSE](../../LICENSE) pour les conditions complètes.
