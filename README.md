<p align="center"><img src="branding/generated/mark_512.png" width="96" alt="StickerX mark"></p>

# StickerX

[![CI](https://github.com/twishamp2024/StickerX/actions/workflows/ci.yml/badge.svg)](https://github.com/twishamp2024/StickerX/actions/workflows/ci.yml)

**Create. Customize. Stick.**

StickerX is an offline-first, privacy-first sticker studio. Turn photos into
die-cut stickers with outlines, shadows, text and shapes, organise them into
packs, and add them to WhatsApp — all on your device. No account, no cloud,
no tracking.

| | |
|---|---|
| **StickerX Desktop** | macOS · Windows — multi-panel workspace with menus, shortcuts, drag & drop |
| **StickerX Mobile** | Android · iOS — touch editor, gallery/camera import, *Add to WhatsApp* |
| **StickerX Core** | Shared pure-Dart engine: masks, effects, rendering, WebP encoder, packs, storage |

## Highlights

* **Background removal without AI**: plain-background removal, magic wand,
  colour removal, keep/remove marks (seeded segmentation), eraser/restore
  brushes, edge refinement. An interface for an optional local ONNX model
  exists; no model ships in this version.
* **Silhouette effects**: multiple inner/outer outlines with gradients,
  drop/inner shadows and glows, all non-destructive.
* **Text & decorations**: fonts (including your own `.ttf`/`.otf`), stroke,
  curved text, pill/box/speech-bubble backgrounds, emoji, 11 shape types,
  freehand drawing, layers with undo/redo.
* **Pack manager** with live WhatsApp validation (size, count, tray icon,
  emoji, identifiers).
* **Own WebP encoder** (pure Dart, lossless VP8L with near-lossless and
  palette fallbacks) so every sticker fits WhatsApp's 100 KB limit on every
  platform.
* **Your data stays yours**: plain files on disk, `.stickerx` project files,
  one-file backup/restore, clean-up of unused files.

## Repository

```
packages/stickerx_core   engine (no Flutter) + tests + tools
packages/stickerx_ui     shared Flutter theme, canvas, panels, controllers + tests
apps/desktop             StickerX Desktop (macOS, Windows)
apps/mobile              StickerX Mobile (Android, iOS)
branding/                logo, icons, brand guide
docs/                    architecture, ADRs, WhatsApp integration, release guide
DEVELOPMENT_STATUS.md    what is done, what is verified, what is not
```

## Quick start

```bash
flutter pub get
cd apps/mobile && flutter run        # Android device/emulator
cd apps/desktop && flutter run -d macos   # needs Xcode
```

See [docs/RELEASE.md](docs/RELEASE.md) for tests, builds and signing,
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it fits together, and
[DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md) for the honest state of each
platform.

---

StickerX is an independent project and is not affiliated with, endorsed by
or sponsored by WhatsApp or Meta.
