# Contributing to Tei

Thank you for your interest in contributing to **Tei**! Bug reports, feature ideas, localization improvements, and pull requests are all welcome.

## Core Design Principles

Before making changes, please keep Tei's core engineering rules in mind:

1. **Zero Third-Party Dependencies**: Tei is built strictly with Swift 6 and native Apple frameworks (`AppKit`, `ScreenCaptureKit`, `Metal`, `CoreImage`, `VideoToolbox`, `WebKit`, `AVFoundation`, `Carbon`, `ServiceManagement`). Please do not add external Swift packages.
2. **Native macOS Liquid Glass Polish**: UI chrome uses `LiquidGlassSurfaceView` / `NSGlassEffectView` on macOS 26/27 with clean fallback rendering on macOS 14/15. Review [`docs/PITFALLS.md`](docs/PITFALLS.md) before modifying translucent `NSPanel` windows, shadows, or `NSSecureTextField` layouts.
3. **12-Language Parity**: Any new user-facing string added to `Sources/TeiCore/Localization/L10nKey.swift` must be translated across all 12 `Strings+*.swift` tables.
4. **Zero Compiler Warnings & Passing Tests**: All PRs must compile cleanly under Swift 6 strict concurrency and pass `make test`.

## Local Development Setup

### Requirements
- macOS 14.0+ on Apple Silicon (`arm64`) — macOS 26/27 recommended for native Liquid Glass
- Swift 6.0+ / Xcode Command Line Tools

### Common Commands

```bash
# Run full unit test suite (93 tests across 16 suites)
make test

# Run tests + shell script lint
make check

# Build, assemble build/Tei.app, stamp SDK for Liquid Glass, sign, and launch
make run

# Build distributable DMG + ZIP + SHA256SUMS into build/dist/
make release-dist
```

### Keeping macOS TCC Permissions Across Local Rebuilds

By default, ad-hoc code signing changes the app's CDHash on every rebuild, causing macOS to re-prompt for Screen Recording / Accessibility permissions. To keep permissions persistent during development:

1. Open **Keychain Access** → **Certificate Assistant** → **Create a Certificate…**
2. Name it `Tei Dev`, set **Identity Type** to *Self Signed Root* and **Certificate Type** to *Code Signing*.
3. Double-click `Tei Dev` in Keychain Access → expand **Trust** → set **Code Signing** to **Always Trust**.
4. `scripts/bundle.sh` automatically detects and signs with `Tei Dev` on every `make run`.

## Submitting a Pull Request

1. Fork the repository and create a focused feature/fix branch from `main`.
2. Add or update unit tests in `Tests/TeiCoreTests/` covering your change.
3. Run `make check` and verify all tests pass with zero warnings.
4. If you encountered and solved a tricky macOS framework behavior, consider documenting it in [`docs/PITFALLS.md`](docs/PITFALLS.md).
5. Open a PR using the repository PR template with concise context (and screenshots/clips for UI changes).
