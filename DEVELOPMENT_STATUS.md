# StickerX — development status

Last updated: 2026-12-05. This file distinguishes **implemented**,
**verified** (actually executed on the development machine) and
**not verified**. Nothing below is claimed beyond what was run.

CI: `.github/workflows/ci.yml` runs all tests and builds Android, iOS, macOS and Windows on every push (run 47414315909: all green).

Development machine: macOS (Apple silicon), Flutter 3.50.1 / Dart 3.14.0,
Android SDK 36, JDK 17. **Xcode is not installed** and the machine cannot
build Windows apps.

## Build & test verification

| Target | Result |
|---|---|
| `stickerx_core` — `dart analyze` | ✅ no issues |
| `stickerx_core` — `dart test` | ✅ 67/67 pass |
| WebP output decoded by Apple ImageIO (`tool/verify_with_sips.dart`) | ✅ 6/6 bit-exact |
| Sample pack build (`tool/sample_pack.dart`) | ✅ 3 stickers 70–96 KB, tray < 50 KB, ~2 s |
| `stickerx_ui` — `flutter analyze` | ✅ only the Flutter 3.47 `material.dart` deprecation notice |
| `stickerx_ui` — `flutter test` | ✅ 6/6 pass |
| `apps/mobile` — smoke tests (home at phone + tablet size, editor panels, pack editor) | ✅ 4/4 pass |
| `apps/desktop` — smoke test (workspace, editor tabs, pack manager) | ✅ 1/1 pass |
| `apps/mobile` — `flutter analyze` | ✅ only the `material.dart` deprecation notice |
| `apps/desktop` — `flutter analyze` | ✅ only the `material.dart` deprecation notice |
| Android debug APK — `flutter build apk --debug` | ✅ built (`app-debug.apk`, 152 MB debug, compileSdk/targetSdk 36); packaged manifest checked with `aapt2`: provider `…stickercontentprovider` with `readPermission=com.whatsapp.sticker.READ`, SEND/SEND_MULTIPLE image filters, `<queries>` for com.whatsapp + w4b |
| Android emulator (API 35, Pixel-class 1080×2400, no WhatsApp) — manual run of the debug APK | ✅ launch; gallery import through the system photo picker (no storage permission) with automatic plain-background removal; editor cut-out/style presets/caption with undo; save; preview with a real 512×512 WebP (89.6 KB of 100 KB); create pack; WhatsApp check lists missing author, < 3 stickers and missing emoji, and keeps *Add to WhatsApp* disabled; failed share-in is reported. Three bugs found and fixed (stale gallery thumbnails after an edit, photo-picker media ids used as sticker names, no save confirmation) |
| Android *Add to WhatsApp* with WhatsApp installed | ❌ not run (WhatsApp is not on the emulator) |
| iOS build — GitHub Actions `macos-latest`, `flutter build ios --debug --no-codesign` | ✅ `Runner.app` built (Swift WhatsApp plugin compiles); not run on a device |
| macOS build — GitHub Actions `macos-latest`, `flutter build macos --release` | ✅ `StickerX.app` built (49.8 MB, unsigned); not launched |
| Windows build — GitHub Actions `windows-latest`, `flutter build windows --release` | ✅ built (unsigned); not launched |

## Phases

| Phase | Scope | Status |
|---|---|---|
| 1 Architecture | ADRs 0001–0003, ARCHITECTURE.md, workspace | ✅ done |
| 2 Core engine | model, masks, effects, renderer, encoder, storage, history | ✅ done, tested |
| 3 Branding | mark, icons for all platforms, BRAND.md, themes | ✅ done (icons visually reviewed) |
| 4 Shared UI | theme tokens, canvas, panels, controllers, render isolate | ✅ done, widget-tested |
| 5 Apps | desktop workspace; mobile screens | ✅ implemented; all four platforms build in CI; none run on real hardware yet |
| 6 Integrations | Android provider/intent (built, not run with WhatsApp) · iOS pasteboard (compiles, not run) · optional ONNX ❌ not implemented | partial |
| 7 Release | docs/RELEASE.md, icons, entitlements | ✅ docs; no signed release builds |

## Feature checklist

Legend: ✅ implemented · ⚠️ implemented, limited or unverified · ❌ not implemented

### Import
- ✅ PNG, JPEG (EXIF orientation), WebP, BMP, GIF (first frame); size/dimension limits; clear errors
- ✅ Batch import with per-file failure report, duplicate detection (SHA-256)
- ✅ Originals stored byte-for-byte and never modified
- ✅ Desktop: drag & drop, file picker, folder import, clipboard paste
- ✅ Mobile: gallery (multi-select), camera
- ⚠️ Android share-in (SEND / SEND_MULTIPLE) — built, not run on a device
- ❌ iOS share-in (needs a Share Extension)

### Background removal
- ✅ Plain-background removal (auto on import when the background is even)
- ✅ Eraser / restore brushes with size + hardness
- ✅ Magic wand (contiguous / global, tolerance), colour removal
- ✅ Keep / remove marks → seeded geodesic segmentation
- ✅ Refine: smooth, grow/shrink, feather, invert, reset; hold-to-compare
- ❌ Optional on-device AI (ONNX) — interface only; the UI states that no model is included

### Editing
- ✅ Crop (free, square, circle, rounded, 4:3, 16:9), trim empty space, rotate, flip, scale, centre
- ✅ Multiple outlines (inner/outer, gradient, opacity, smoothness); drop/inner shadows; outer/inner glows
- ✅ Brightness, contrast, saturation, hue, grayscale, sepia, blur, tint
- ✅ Text: fonts (system + imported), size, bold/italic/underline, alignment, stroke, spacing, curve, shadow, box/rounded/pill/speech-bubble background, emoji
- ✅ Shapes (11 kinds), freehand drawing
- ✅ Layers: reorder, show/hide, lock, rename, duplicate, delete, opacity
- ✅ Undo/redo with slider coalescing
- ✅ Style presets (7 built-in + save your own), batch apply, style variations, duplicate
- ✅ Canvas: checkerboard / light chat / dark chat backdrops, zoom & pan, safe area, chat preview

### Packs & WhatsApp
- ✅ Pack CRUD, reorder, tray icon choice, duplicate, validation with readable issues
- ✅ WebP ≤ 100 KB guaranteed by the size ladder, files re-verified after encoding
- ⚠️ Android *Add to WhatsApp* (provider + intent + whitelist check) — built, **not yet tested with WhatsApp on a device**
- ⚠️ iOS *Add to WhatsApp* (pasteboard + URL scheme) — compiles in CI, **not run on a device**
- ✅ Desktop: WhatsApp-ready folder export, `.stickerx` export, WebP/PNG save, copy image (no fake WhatsApp Desktop integration)

### Storage & privacy
- ✅ Local file library with atomic writes, `.stickerx` projects (id remapping, path-traversal protection)
- ✅ Backup / restore, storage usage, clean-up of unused files
- ✅ No network code, no analytics; macOS sandbox without network entitlement

### Platform UI
- ✅ Desktop: native menu bar (macOS) / in-window menu bar (Windows), toolbar, library & packs panel, canvas, properties & layers panels, thumbnail strip, keyboard shortcuts (⌘/Ctrl N O S E Z V D, tools V E R W B, brush [ ])
- ✅ Mobile: home (stickers, packs, settings), create sheet, editor with 6 tool panels, preview with light/dark chat, pack editor, settings (theme, backup, fonts, published packs)
- ⚠️ Light/dark themes implemented; not screenshot-reviewed on real devices

## Known gaps / next steps
1. Install the debug APK on a device with WhatsApp and complete the add-pack flow end to end (everything up to the WhatsApp hand-off has been exercised on an emulator).
2. Run the iOS build on an iPhone with WhatsApp (needs Xcode + signing) and launch the macOS and Windows builds from the CI artifacts.
3. Code-sign/notarize desktop builds for distribution.
4. Optional ONNX segmentation engine (e.g. U²-Netp) behind `SegmentationEngine`, with user-imported models.
5. iOS Share Extension for share-in.
6. Animated stickers (≤ 500 KB) — the rules exist, the encoder/editor do not support animation.
7. Migrate from `package:flutter/material.dart` to `material_ui` when the ecosystem settles (deprecation notice only).
