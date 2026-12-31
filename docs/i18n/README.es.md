<div align="center">

# Tei

**Utilidad nativa para macOS de capturas, anotación, grabación inteligente a 120Hz, fijado secuencial del portapapeles y vista previa de ventanas en el Dock**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · **Español** · [Deutsch](./README.de.md) · [Français](./README.fr.md) · [Português (Brasil)](./README.pt-BR.md) · [Italiano](./README.it.md) · [Русский](./README.ru.md) · [Bahasa Indonesia](./README.id.md)

<br/>

**[Descargar Tei v1.0.0 para macOS (Apple Silicon DMG / ZIP)](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## Descripción general

**Tei** es una utilidad ligera de barra de menús para macOS escrita íntegramente en Swift 6 y frameworks nativos de Apple. Diseñada para Apple Silicon y macOS Liquid Glass sin ninguna dependencia de terceros, reúne captura de pantalla precisa con ajuste automático a elementos, anotación vectorial a pantalla completa, captura con desplazamiento, grabación cinematográfica a 120Hz con seguimiento inteligente, fijado secuencial del portapapeles con `F3` (imágenes, texto flotante puro y HTML renderizado), OCR de alta precisión y vista previa instantánea (0ms) de ventanas al pasar el cursor por el Dock.

---

## Capturas de pantalla

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>Lupa interactiva de doble zona (<code>9</code>)</b><br/>
      <sub>Rueda sobre el origen para radio 0%–100% · Rueda sobre la lupa para zoom 1.2×–6.0×</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>Contadores secuenciales con guía (<code>8</code>)</b><br/>
      <sub>Insignias numeradas automáticamente con línea de llamada arrastrable</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>Fijado flotante e historial del portapapeles (<code>F3</code>)</b><br/>
      <sub>Fija imágenes, texto flotante sin fondo y HTML con controles Liquid Glass</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>OCR nativo con Liquid Glass</b><br/>
      <sub>OCR de alta precisión de Baidu con credenciales ocultas y copia automática</sub>
    </td>
  </tr>
</table>

---

## Funciones principales

- **Captura precisa y ajuste inteligente (`F1`)**: Captura Retina sin latencia con `ScreenCaptureKit`, soporte multipantalla, esquinas redondeadas o recorte circular transparente, ajuste automático a ventanas y elementos de interfaz con animación de resorte a 120Hz y redimensionado del marco incluso durante la edición.
- **Anotación vectorial y GPU en toda la pantalla**: Selección y multiselección con marco (`V`), pluma estilográfica natural (`1`), resaltador con opacidad ajustable (`2`), flecha (`3`), rectángulo (`4`) y elipse (`5` — **doble clic para alternar relleno sólido del mismo color / contorno**), mosaico (`6`), texto en línea sin saltos (`7`), numeración automática (`8`), lupa de doble zona con rueda (`9`), rotación libre 360° y 50 niveles de deshacer/rehacer.
- **Captura con desplazamiento nativa (`S`)**: Desplazamiento manual o automático opcional, eliminación de encabezados/pies fijos y barras de desplazamiento, con vista previa lateral en tiempo real.
- **Grabación inteligente a 120Hz (`F2`)**: Selector unificado (**Pantalla completa / Ventana / Región**), cuenta regresiva 3-2-1 Liquid Glass, cámara de seguimiento automático con resortes analíticos, ondas de clic, `24/30/60/120 fps`, codificación hardware HEVC VBR `420v` NV12, fidelidad de negros puros `sRGB (1-13-1)` y mezclador de audio del sistema + micrófono.
- **Fijado secuencial del portapapeles (`F3`)**: Pulsa `F3` repetidamente para fijar el historial en cascada (`más reciente → anterior → previo`); al copiar contenido nuevo, la secuencia vuelve automáticamente al elemento más reciente. Compatible con imágenes, **texto flotante transparente sin bordes ni fondo** (detección de código y muestras `#RRGGBB`) y **renderizado HTML / SVG con `WebKit`** en entorno aislado.
- **Vista previa instantánea en el Dock (0ms)**: Tarjetas independientes de Liquid Glass sin clic derecho para Dock inferior, izquierdo, derecho u ocultable; clic para restaurar y enfocar esa ventana exacta, botón `✕` al pasar el cursor para cerrarla mediante `AXCloseButton`, con filtrado estricto de ventanas fantasma.
- **OCR de alta precisión y 12 idiomas integrados**: OCR Baidu configurable (copia automática o panel interactivo) y cambio instantáneo entre 12 idiomas.

---

## Atajos globales

| Atajo | Acción |
| --- | --- |
| `F1` | Captura / Anotación / Desplazamiento / Grabación de región / OCR |
| `F2` | Grabación de pantalla (Pantalla completa / Ventana / Región) |
| `F3` | Fijar secuencialmente el historial del portapapeles (Imágenes / Texto puro / HTML) |
| `⌥Z` / `⌥=` / `⌥-` | Zoom manual durante grabación en tiempo real |
| `Esc` | Cancelar captura o cerrar la nota fijada activa |

---

## Requisitos y compilación

- **Requisitos**: macOS 14.0+ (macOS 26/27 recomendado), Apple Silicon (`arm64`), Swift 6.0+

```bash
make test           # Ejecuta los 93 tests unitarios (16 suites)
make run            # Compila, empaqueta Tei.app, firma y ejecuta
make bundle-release # Genera el paquete Release
```

---

## ☕ Invítame un café

Si **Tei** te ahorra tiempo en macOS cada día, ¡invítame un café para apoyar nuevas funciones y mejoras!

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>WeChat Pay · ¡Gracias por tu apoyo!</sub>
</div>

---

## Licencia

Consulta **MIT License** — [LICENSE](../../LICENSE) para ver los términos completos.
