<div align="center">

# Tei

**Utilitário nativo para macOS de captura de tela, anotação, gravação inteligente 120Hz, fixação sequencial da área de transferência e prévia de janelas no Dock**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Español](./README.es.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md) · **Português (Brasil)** · [Italiano](./README.it.md) · [Русский](./README.ru.md) · [Bahasa Indonesia](./README.id.md)

<br/>

**[Baixar Tei v1.0.0 para macOS (Apple Silicon DMG / ZIP)](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## Visão geral

**Tei** é um utilitário leve de barra de menus para macOS desenvolvido integralmente em Swift 6 puro e frameworks nativos da Apple. Otimizado para Apple Silicon e macOS Liquid Glass sem dependências de terceiros, reúne captura de tela com encaixe inteligente de elementos, anotação vetorial em tela cheia, captura com rolagem, gravação cinematográfica 120Hz com acompanhamento automático, fixação sequencial com `F3` (imagens, texto flutuante puro e renderização HTML), OCR de alta precisão e prévia instantânea (0ms) de janelas ao passar o cursor no Dock.

---

## Capturas de tela

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>Lupa com rolagem em zona dupla (<code>9</code>)</b><br/>
      <sub>Role na origem para raio 0%–100% · Role na lente para zoom 1.2×–6.0×</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>Contadores automáticos com chamada (<code>8</code>)</b><br/>
      <sub>Etiquetas numeradas sequenciais com linha indicadora arrastável</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>Fixação flutuante e histórico da área de transferência (<code>F3</code>)</b><br/>
      <sub>Imagens, texto puro sem fundo e HTML com barra flutuante Liquid Glass</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>OCR nativo em Liquid Glass</b><br/>
      <sub>OCR Baidu de alta precisão com credenciais mascaradas e cópia automática</sub>
    </td>
  </tr>
</table>

---

## Principais recursos

- **Captura precisa e encaixe automático (`F1`)**: Captura Retina sem atraso via `ScreenCaptureKit`, suporte a múltiplos monitores, cantos arredondados ou recorte circular transparente, encaixe com mola 120Hz em janelas e elementos de UI e redimensionamento do recorte durante a anotação.
- **Anotação vetorial e GPU em tela cheia**: Seleção e multisseleção por arrasto (`V`), caneta tinteiro natural (`1`), marca-texto com opacidade ajustável (`2`), seta (`3`), retângulo (`4`) e elipse (`5` — **clique duplo alterna preenchimento sólido na mesma cor / contorno**), mosaico (`6`), texto inline sem salto de linha base (`7`), marcadores numerados (`8`), lupa de zona dupla no scroll (`9`), rotação 360° e 50 níveis de desfazer/refazer.
- **Captura com rolagem nativa (`S`)**: Rolagem manual ou automática opcional, remoção de cabeçalhos/rodapés fixos e barras de rolagem, com prévia lateral ao vivo.
- **Gravação inteligente 120Hz (`F2`)**: Seletor unificado (**Tela cheia / Janela / Região**), contagem regressiva 3-2-1 Liquid Glass, câmera com molas analíticas, ondulações de clique, `24/30/60/120 fps`, codificação por hardware HEVC VBR `420v` NV12, fidelidade de preto puro `sRGB (1-13-1)` e mixer de áudio do sistema + microfone.
- **Fixação sequencial da área de transferência (`F3`)**: Pressione `F3` repetidamente para fixar o histórico em cascata (do mais recente ao mais antigo); ao copiar algo novo, a sequência volta imediatamente ao item mais recente. Suporta imagens, **texto flutuante puro sem borda nem fundo** (detecção de código e amostra `#RRGGBB`) e **renderização HTML / SVG via `WebKit`** em sandbox.
- **Prévia instantânea de janelas no Dock (0ms)**: Cartões independentes de Liquid Glass sem clique direito para Dock inferior, esquerdo, direito ou oculto automaticamente; clique para restaurar e focar a janela exata, botão `✕` ao passar o mouse para fechar via `AXCloseButton`, eliminando janelas fantasma.
- **OCR de alta precisão e 12 idiomas nativos**: OCR Baidu configurável (cópia automática ou sobreposição interativa) e troca instantânea entre 12 idiomas.

---

## Atalhos globais

| Atalho | Ação |
| --- | --- |
| `F1` | Captura / Anotação / Rolagem / Gravação de região / OCR |
| `F2` | Gravação de tela (Tela cheia / Janela / Região) |
| `F3` | Fixar sequencialmente o histórico da área de transferência (Imagens / Texto puro / HTML) |
| `⌥Z` / `⌥=` / `⌥-` | Zoom manual durante a gravação em tempo real |
| `Esc` | Cancelar operação ou fechar a fixação em foco |

---

## Requisitos e compilação

- **Ambiente**: macOS 14.0+ (macOS 26/27 recomendado), Apple Silicon (`arm64`), Swift 6.0+

```bash
make test           # Executar todos os 93 testes unitários (16 suites)
make run            # Compilar, empacotar Tei.app, assinar e abrir
make bundle-release # Gerar pacote Release
```

---

## ☕ Pague-me um café

Se o **Tei** agiliza seu dia a dia no macOS, considere me pagar um café para apoiar novas melhorias!

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>WeChat Pay · Obrigado pelo seu apoio!</sub>
</div>

---

## Licença

Consulte **MIT License** — [LICENSE](../../LICENSE) para os termos completos.
