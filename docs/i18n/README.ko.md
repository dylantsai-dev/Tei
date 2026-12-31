<div align="center">

# Tei

**순수 네이티브 macOS 스크린샷·주석·120Hz 스마트 녹화·클립보드 순차 고정·Dock 호버 창 미리보기 유틸리티**

[![CI](https://img.shields.io/github/actions/workflow/status/dylantsai-dev/Tei/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/dylantsai-dev/Tei/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dylantsai-dev/Tei?style=flat-square&color=007AFF&label=Release)](https://github.com/dylantsai-dev/Tei/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14.0%2B%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-333333?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square)
![Languages](https://img.shields.io/badge/Languages-12-5856D6?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](../../LICENSE)

[English](../../README.md) · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md) · [日本語](./README.ja.md) · **한국어** · [Español](./README.es.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md) · [Português (Brasil)](./README.pt-BR.md) · [Italiano](./README.it.md) · [Русский](./README.ru.md) · [Bahasa Indonesia](./README.id.md)

<br/>

**[macOS v1.0.0 다운로드 (Apple Silicon DMG / ZIP)](https://github.com/dylantsai-dev/Tei/releases/latest)**

<br/>

<img src="../assets/hero.png" alt="Tei macOS Liquid Glass Screenshot, Annotation & 12-Language Menu Bar Preview" width="100%" />

</div>

---

## 개요

**Tei**는 서드파티 라이브러리 없이 순수 Swift 6와 Apple 네이티브 프레임워크만으로 제작된 초경량 macOS 메뉴 막대 유틸리티입니다. Apple Silicon과 macOS Liquid Glass에 최적화되어 있으며 정밀 스크린샷 및 요소 스냅, 전체 화면 벡터 주석, 스크롤 캡처, 120Hz 스마트 자동 추적 화면 녹화, `F3` 클립보드 순차 고정(이미지·배경 없는 순수 텍스트·HTML 렌더링), 고정밀 OCR, 0ms 지연 없는 Dock 호버 창 미리보기를 하나의 앱에 담았습니다.

---

## 스크린샷

<table align="center">
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/magnifier.jpg" alt="Tei Magnifier" height="240" /><br/>
      <b>듀얼 존 스크롤 돋보기 (<code>9</code>)</b><br/>
      <sub>원본 프레임 스크롤로 0%–100% 둥글기/원형 · 확대창 스크롤로 1.2×–6.0× 배율 조절</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/counter.jpg" alt="Tei Counter Callouts" height="240" /><br/>
      <b>자동 증가 번호 콜아웃 (<code>8</code>)</b><br/>
      <sub>클릭으로 순차 번호 생성, 드래그하여 지시선 연결</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="bottom">
      <img src="../assets/pins.jpg" alt="Tei Floating Desktop Pins" height="275" /><br/>
      <b>데스크톱 플로팅 핀 &amp; 클립보드 기록 (<code>F3</code>)</b><br/>
      <sub>이미지·배경 없는 순수 텍스트·HTML 고정 및 Liquid Glass 툴바</sub>
    </td>
    <td align="center" valign="bottom">
      <img src="../assets/ocr-settings.jpg" alt="Tei Liquid Glass OCR Settings" height="275" /><br/>
      <b>네이티브 Liquid Glass 고정밀 OCR</b><br/>
      <sub>Baidu 고정밀 OCR 설정, 키 마스킹 및 자동 복사 지원</sub>
    </td>
  </tr>
</table>

---

## 주요 기능

- **정밀 캡처 및 자동 스냅 (`F1`)**: `ScreenCaptureKit` 기반 무지연 Retina 캡처, 멀티 디스플레이, 투명 둥근 모서리/원형 크롭, 창 및 UI 요소 120Hz 스프링 스냅, 주석 편집 중 영역 실시간 크기 조절 지원.
- **전체 캔버스 벡터·GPU 주석**: 선택 영역 밖에서도 자유롭게 편집 가능. 선택/드래그 다중 선택(`V`), 만년필 브러시(`1`), 투명도 조절 형광펜(`2`), 화살표(`3`), 사각형(`4`) 및 타원(`5` — **더블클릭으로 동일 색상 채우기/해제 전환**), 모자이크(`6`), 흔들림 없는 인라인 텍스트(`7`), 자동 증가 번호 배지(`8`), 듀얼 휠 돋보기(`9`), 360° 자유 회전, 50단계 실행 취소/다시 실행 지원.
- **네이티브 스크롤 캡처 (`S`)**: 수동/자동 스크롤 지원, 고정 상·하단 바 및 스크롤바 자동 제외, 실시간 사이드 미리보기 제공.
- **120Hz 스마트 자동 추적 녹화 (`F2`)**: **전체 화면 / 독립 창 / 영역** 원클릭 전환, 3-2-1 Liquid Glass 카운트다운, 해석적 스프링 카메라 자동 추적, 클릭 리플, `24/30/60/120 fps`, `420v` NV12 + HEVC VBR 하드웨어 인코딩, `sRGB (1-13-1)` 순수 블랙 색 재현, 시스템 오디오 + 마이크 실시간 믹싱 지원.
- **`F3` 클립보드 순차 고정**: `F3`를 연속으로 누르면 클립보드 기록을 최신순으로 계단식 고정하며, 새 항목이 복사되면 즉시 최신순으로 자동 초기화됩니다. 이미지, **테두리·배경 없는 순수 투명 텍스트**(코드 고정폭 감지·`#RRGGBB` 색상 칩 지원), 샌드박스 `WebKit` 기반 **HTML / SVG 투명 렌더링** 지원.
- **0ms 즉각 반응 Dock 호버 창 미리보기**: 하단/좌측/우측 및 자동 숨김 Dock 지원. 우클릭 없이 독립 Liquid Glass 카드로 실제 창을 즉시 표시하며, 클릭으로 최소화 해제 및 개별 창 활성화, 호버 `✕` 버튼으로 `AXCloseButton` 개별 창 닫기, 오프스크린 유령 창 완벽 필터링 지원.
- **고정밀 OCR 및 12개 언어 기본 내장**: Baidu 고정밀 OCR(자동 복사 또는 오버레이 선택) 및 12개 언어 즉시 전환 지원.

---

## 전역 단축키

| 단축키 | 동작 |
| --- | --- |
| `F1` | 스크린샷 / 주석 / 스크롤 캡처 / 영역 녹화 / OCR |
| `F2` | 화면 녹화 (전체 화면 / 창 / 영역) |
| `F3` | 클립보드 기록 순차 고정 (이미지 / 순수 텍스트 / HTML) |
| `⌥Z` / `⌥=` / `⌥-` | 실시간 녹화 중 수동 줌 전환 및 배율 조절 |
| `Esc` | 작업 취소 또는 활성 고정 창 닫기 |

---

## 요구 사항 및 빌드

- **환경**: macOS 14.0+ (macOS 26/27 권장), Apple Silicon (`arm64`), Swift 6.0+

```bash
make test           # 전체 93개 단위 테스트 실행 (16 Suites)
make run            # 빌드, Tei.app 번들링, 코드 서명 및 실행
make bundle-release # 릴리스 번들 생성
```

---

## ☕ 커피 한 잔 사주기

**Tei**가 macOS 작업 효율을 높여주었다면, 커피 한 잔으로 지속적인 개발을 응원해 주세요!

<div align="center">
  <img src="../assets/sponsor-wechat.jpg" alt="WeChat Pay — Buy Me a Coffee" width="220" /><br/>
  <sub>WeChat Pay · 응원해 주셔서 감사합니다!</sub>
</div>

---

## 라이선스

전체 약관은 **MIT License** — [LICENSE](../../LICENSE)를 참고하세요.
