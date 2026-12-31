<div align="center">

# Tei

**Utilitas macOS asli murni untuk tangkapan layar, anotasi, rekaman pintar 120Hz, sematan papan klip berurutan & pratinjau jendela Dock**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Español](./README.es.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md) · [Português (Brasil)](./README.pt-BR.md) · [Italiano](./README.it.md) · [Русский](./README.ru.md) · **Bahasa Indonesia**

<br/>

**[Unduh Tei v1.0.0 untuk macOS (Apple Silicon DMG / ZIP)](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## Ringkasan

**Tei** adalah utilitas bilah menu macOS yang ringan dan dibangun sepenuhnya dengan Swift 6 murni serta framework asli Apple tanpa dependensi pihak ketiga. Dirancang untuk Apple Silicon dan macOS Liquid Glass, Tei menggabungkan tangkapan layar presisi dengan snap elemen otomatis, anotasi vektor layar penuh, tangkapan gulir, rekaman layar pintar 120Hz, sematan papan klip berurutan `F3` (gambar, teks mengambang murni & rendering HTML), OCR akurasi tinggi, serta pratinjau jendela Dock tanpa jeda (0ms).

---

## Tangkapan Layar

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>Kaca Pembesar Gulir Zona Ganda (<code>9</code>)</b><br/>
      <sub>Gulir area sumber untuk radius 0%–100% · Gulir lensa untuk zoom 1.2×–6.0×</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>Penomoran Otomatis &amp; Garis Penunjuk (<code>8</code>)</b><br/>
      <sub>Lencana langkah berurutan dengan garis penunjuk yang dapat digeser</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>Pin Desktop &amp; Riwayat Clipboard (<code>F3</code>)</b><br/>
      <sub>Gambar, teks murni tanpa latar &amp; HTML dengan bilah Liquid Glass</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>OCR Liquid Glass Bawaan</b><br/>
      <sub>Baidu OCR akurasi tinggi dengan kredensial tersamar &amp; salin otomatis</sub>
    </td>
  </tr>
</table>

---

## Fitur Utama

- **Tangkapan Presisi & Snap Otomatis (`F1`)**: Tangkap layar Retina tanpa lag via `ScreenCaptureKit`, dukungan multi-layar, sudut membulat/lingkaran transparan, snap pegas 120Hz ke jendela & elemen UI, serta ubah ukuran area bahkan saat menganotasi.
- **Anotasi Vektor & GPU Layar Penuh**: Pilih & multi-pilih seret kotak (`V`), pena tinta alami (`1`), stabilo dengan opasitas fleksibel (`2`), panah (`3`), persegi panjang (`4`) & elips (`5` — **klik ganda untuk beralih isi solid warna sama / garis tepi**), mosaik (`6`), teks inline stabil (`7`), nomor urut otomatis (`8`), kaca pembesar dua zona dengan roda gulir (`9`), rotasi 360°, serta 50 langkah urung/ulangi.
- **Tangkapan Gulir Asli (`S`)**: Gulir manual atau otomatis opsional, penghapusan header/footer tetap dan bilah gulir otomatis, plus pratinjau langsung di samping.
- **Rekaman Layar Pintar 120Hz (`F2`)**: Pemilih terpadu (**Layar Penuh / Jendela / Area**), hitung mundur Liquid Glass 3-2-1, kamera pelacak otomatis pegas analitik, riak klik, `24/30/60/120 fps`, enkoding perangkat keras HEVC VBR `420v` NV12, akurasi warna hitam pekat `sRGB (1-13-1)`, serta mixer audio sistem + mikrofon.
- **Sematan Papan Klip Berurutan (`F3`)**: Tekan `F3` berulang kali untuk menyematkan riwayat secara berjenjang dari terbaru ke terdahulu; saat ada salinan baru, urutan langsung kembali ke item terbaru. Mendukung gambar, **teks mengambang murni tanpa bingkai maupun latar** (deteksi kode & pratinjau warna `#RRGGBB`), serta **rendering HTML / SVG via `WebKit`** terisolasi.
- **Pratinjau Jendela Dock Instan (0ms)**: Kartu Liquid Glass mandiri tanpa klik kanan untuk Dock bawah, kiri, kanan, atau sembunyi otomatis; klik untuk memulihkan & menampilkan jendela tertentu, tombol `✕` saat arahkan kursor untuk menutup jendela via `AXCloseButton`, bebas jendela hantu.
- **OCR Akurasi Tinggi & 12 Bahasa Bawaan**: OCR Baidu (salin otomatis atau panel interaktif) serta pergantian cepat 12 bahasa.

---

## Pintasan Global

| Pintasan | Aksi |
| --- | --- |
| `F1` | Tangkapan Layar / Anotasi / Tangkap Gulir / Rekam Area / OCR |
| `F2` | Rekam Layar (Layar Penuh / Jendela / Area) |
| `F3` | Sematkan Riwayat Papan Klip Berurutan (Gambar / Teks Murni / HTML) |
| `⌥Z` / `⌥=` / `⌥-` | Zoom manual saat mode rekaman waktu nyata |
| `Esc` | Batalkan atau tutup sematan yang aktif |

---

## Persyaratan & Build

- **Lingkungan**: macOS 14.0+ (disarankan macOS 26/27), Apple Silicon (`arm64`), Swift 6.0+

```bash
make test           # Jalankan semua 93 pengujian unit (16 suite)
make run            # Kompilasi, paketkan Tei.app, tanda tangani & jalankan
make bundle-release # Bangun paket Release
```

---

## ☕ Traktir Saya Kopi

Jika **Tei** membantu alur kerja macOS Anda, traktir saya secangkir kopi untuk mendukung pembaruan berikutnya!

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>WeChat Pay · Terima kasih atas dukungan Anda!</sub>
</div>

---

## Lisensi

Lihat **MIT License** — [LICENSE](../../LICENSE) untuk ketentuan lengkap.
