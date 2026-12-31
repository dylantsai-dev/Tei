<div align="center">

# Tei

**Нативная утилита для macOS: скриншоты, аннотации, умная запись экрана 120 Гц, последовательное закрепление буфера обмена и предпросмотр окон в Dock**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Español](./README.es.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md) · [Português (Brasil)](./README.pt-BR.md) · [Italiano](./README.it.md) · **Русский** · [Bahasa Indonesia](./README.id.md)

<br/>

**[Скачать Tei v1.0.0 для macOS (Apple Silicon DMG / ZIP)](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## Обзор

**Tei** — лёгкая нативная утилита в строке меню macOS, полностью написанная на Swift 6 и системных фреймворках Apple без сторонних зависимостей. Оптимизирована под Apple Silicon и macOS Liquid Glass: объединяет точные скриншоты с привязкой к элементам интерфейса, полноэкранные векторные аннотации, длинные скриншоты с прокруткой, кинематографическую запись экрана 120 Гц с автослежением, последовательное закрепление буфера обмена по `F3` (изображения, чистый текст без фона и рендеринг HTML), высокоточное OCR и мгновенный (0 мс) предпросмотр окон при наведении на Dock.

---

## Скриншоты

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>Двухзонная лупа с прокруткой (<code>9</code>)</b><br/>
      <sub>Колесо над источником: скругление 0%–100% · над линзой: масштаб 1.2×–6.0×</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>Автонумерация с выносками (<code>8</code>)</b><br/>
      <sub>Последовательные маркеры шагов с перетаскиваемой линией-указателем</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>Закреплённые окна и история буфера (<code>F3</code>)</b><br/>
      <sub>Картинки, чистый текст без фона и HTML с полупрозрачной панелью</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>Нативный Liquid Glass OCR</b><br/>
      <sub>Точное распознавание Baidu OCR со скрытыми ключами и автокопированием</sub>
    </td>
  </tr>
</table>

---

## Основные возможности

- **Точные скриншоты и автопривязка (`F1`)**: Мгновенный Retina-захват через `ScreenCaptureKit`, мультимониторность, прозрачное скругление и круглая обрезка, пружинная 120 Гц привязка к окнам и UI-элементам, изменение области прямо во время аннотирования.
- **Полноэкранные векторные и GPU-аннотации**: Выделение и рамочный мультивыбор (`V`), перьевая кисть (`1`), маркер с регулируемой прозрачностью (`2`), стрелка (`3`), прямоугольник (`4`) и эллипс (`5` — **двойной клик переключает сплошную заливку тем же цветом / контур**), мозаика (`6`), встроенный текст без скачков базовой линии (`7`), автонумерация (`8`), двухзонная лупа с прокруткой (`9`), вращение на 360° и 50 шагов отмены/повтора.
- **Нативные длинные скриншоты (`S`)**: Ручная или автоматическая прокрутка, автоматическое исключение фиксированных шапок/подвалов и полос прокрутки, живой боковой предпросмотр.
- **Умная запись экрана 120 Гц (`F2`)**: Единый выбор (**Весь экран / Окно / Область**), обратный отсчёт 3-2-1 Liquid Glass, аналитическая пружинная камера с автослежением, круги кликов, `24/30/60/120 fps`, аппаратное кодирование HEVC VBR `420v` NV12, точный чёрный цвет `sRGB (1-13-1)` и микшер системного звука + микрофона.
- **Последовательное закрепление буфера обмена (`F3`)**: Повторное нажатие `F3` каскадом закрепляет записи истории от новой к старым; при копировании нового элемента порядок мгновенно сбрасывается к самой свежей записи. Поддерживаются изображения, **чистый прозрачный текст без рамки и фона** (автовыбор моноширинного шрифта для кода и образец `#RRGGBB`) и изолированный **рендеринг HTML / SVG через `WebKit`**.
- **Мгновенный предпросмотр окон в Dock (0 мс)**: Отдельные карточки Liquid Glass без правого клика (для Dock снизу, слева, справа и со скрытием); клик разворачивает и поднимает нужное окно, кнопка `✕` при наведении закрывает конкретное окно через `AXCloseButton`, с фильтрацией скрытых окон-призраков.
- **Высокоточное OCR и 12 языков**: Встроенное распознавание текста Baidu (автокопирование или интерактивная панель) и мгновенное переключение между 12 языками.

---

## Глобальные горячие клавиши

| Клавиша | Действие |
| --- | --- |
| `F1` | Скриншот / Аннотация / Длинный скриншот / Запись области / OCR |
| `F2` | Запись экрана (Весь экран / Окно / Область) |
| `F3` | Последовательное закрепление истории буфера (Изображения / Чистый текст / HTML) |
| `⌥Z` / `⌥=` / `⌥-` | Ручное приближение в режиме записи в реальном времени |
| `Esc` | Отмена или закрытие активного закреплённого окна |

---

## Требования и сборка

- **Среда**: macOS 14.0+ (рекомендуется macOS 26/27), Apple Silicon (`arm64`), Swift 6.0+

```bash
make test           # Запуск всех 93 модульных тестов (16 наборов)
make run            # Сборка, упаковка Tei.app, подпись и запуск
make bundle-release # Сборка Release-пакета
```

---

## ☕ Угостить автора кофе

Если **Tei** экономит ваше время на macOS, вы можете угостить автора чашкой кофе и поддержать развитие проекта!

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>WeChat Pay · Спасибо за поддержку!</sub>
</div>

---

## Лицензия

Полные условия см. в **MIT License** — [LICENSE](../../LICENSE).
