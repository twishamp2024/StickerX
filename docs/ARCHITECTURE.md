# StickerX architecture

StickerX is three products built from one codebase:

| Product | Path | Platforms | UI |
|---|---|---|---|
| **StickerX Core** | `packages/stickerx_core` | any Dart VM (no Flutter) | — |
| StickerX shared UI | `packages/stickerx_ui` | Flutter | theme, canvas, panels, controllers |
| **StickerX Desktop** | `apps/desktop` | macOS, Windows | multi-panel workspace, menus, shortcuts |
| **StickerX Mobile** | `apps/mobile` | Android, iOS | touch UI, bottom toolbars and sheets |

The root `pubspec.yaml` is a Dart pub **workspace**; every member uses
`resolution: workspace`, so all four share one lock file.

See the ADRs for the reasoning: [0001 stack](adr/0001-technology-stack.md),
[0002 background removal](adr/0002-offline-background-removal.md),
[0003 WebP export](adr/0003-webp-export.md).

## Layers

```
 apps/desktop            apps/mobile
  workspace.dart          screens/{home,editor,preview,pack_editor,settings}.dart
  pack_view.dart          services/{app_services,platform_channels}.dart
        │                        │            │
        │                        │     Kotlin: StickerContentProvider, MainActivity
        │                        │     Swift:  WhatsAppStickersPlugin (AppDelegate.swift)
        └──────────┬─────────────┘
          packages/stickerx_ui
            state/   EditorController (one sticker) · LibraryController (library, packs, export)
            render/  RenderWorker (isolate) · VectorLayerRasterizer (dart:ui text/shapes)
            widgets/ StickerCanvas · panels (Style, Cutout, Layer, Layers) · controls
            theme/   SxColors tokens, buildSxTheme(light|dark, compact)
                   │
          packages/stickerx_core   (pure Dart, unit-tested, no Flutter, no network)
            model/    StickerDocument, Layer (image/text/shape/drawing), StickerPack, StylePreset
            imaging/  Raster, ImageDecoder (safe import)
            mask/     AlphaMask, EDT, brush, magic wand, colour key, plain-bg removal,
                      scribble segmentation, optional SegmentationEngine interface
            effects/  outlines / shadows / glows on the silhouette, colour adjustments
            render/   PremulCanvas, StickerRenderer, StickerOps (crop, variations, collage)
            export/   VP8L WebP encoder, quantizer, StickerEncoder (size ladder)
            pack/     WhatsAppRules, validation, WhatsAppExporter (bundle builder)
            storage/  LibraryStore (files, dedup, projects, backup/restore, GC)
            history/  History<T> (undo/redo with coalescing)
```

The **internal model knows nothing about WhatsApp.** `StickerDocument` and
`StickerPack` describe stickers in general; `pack/whatsapp.dart` maps them to
WhatsApp's limits and file formats. A Telegram or Signal exporter would be a
sibling of `WhatsAppExporter`.

## Non-destructive editing

A sticker is a `StickerDocument` (JSON): ordered layers + sticker-wide style.

* **Image layers** reference an imported *asset* (working copy ≤ 2048 px),
  an optional *mask* id, a crop rectangle/shape and colour adjustments.
  The original file is stored byte-for-byte in `originals/` and never
  modified.
* **Masks** are 8-bit alpha images stored by id. Every edit that changes a
  mask writes a *new* id; the document just points at it. Undo is therefore
  a pointer swap, and old masks are reclaimed by `collectGarbage()`.
* **Text, shape and drawing layers** are vectors stored as parameters.
  They are rasterized by Flutter's text engine (`VectorLayerRasterizer`,
  2× pixel ratio) because only it shapes complex scripts and colour emoji
  correctly; the core receives them as `VectorRaster`s.
* **Style** (outlines, shadows, glows) is applied to the composited
  silhouette at render time — nothing is baked in.

`History<StickerDocument>` stores immutable snapshots. Slider drags pass a
`coalesce` key so one drag is one undo step.

## Rendering pipeline

1. `EditorController.apply(doc)` pushes history and calls `refresh()`.
2. `refresh()` coalesces: at most one render in flight; the newest document
   wins. Visible vector layers are rasterized on the UI isolate (cached by
   layer content, transform excluded) and sent to the worker.
3. `RenderWorker` (a long-lived isolate holding assets/masks/vectors by id)
   runs `StickerRenderer.render`: per layer → crop → mask → adjustments →
   affine draw into a premultiplied float canvas → sticker style via exact
   Euclidean distance transforms → straight-alpha RGBA.
4. The result becomes a `ui.Image` shown by `StickerCanvas`.

Rasters cross isolates as `TransferableTypedData` (no copies on the hot path).

## Export pipeline

`LibraryController.buildWhatsAppBundle` rasterizes vectors on the UI
isolate, then in a background isolate: loads assets/masks → renders each
sticker at 512 → `StickerEncoder.encodeWebp` with the size ladder (lossless →
near-lossless → palettes) → verifies every file (`validateStickerFile`:
RIFF/WEBP header, 512×512, size) → builds the 96×96 tray PNG (≤ 50 KB) →
`WhatsAppPackBundle` (Android `contents.json` + files, iOS pasteboard JSON).
Folder writes are atomic (`<dir>.partial` then rename).

## Storage layout

```
<app support>/library/
  library.json                 format marker + version
  originals/<sha256>.<ext>     imported bytes, never modified (dedup by hash)
  assets/<id>.png + .json      working copies + metadata
  masks/<id>.png               alpha masks
  stickers/<id>/document.json  sticker documents
  stickers/<id>/render.png     cached 512 px render (rebuildable)
  stickers/<id>/thumb.png      cached 192 px thumb (rebuildable)
  packs/<id>.json              packs
  presets/<id>.json            user style presets
  fonts/*.ttf|otf              user fonts (registered at runtime)
  .tmp/                        atomic-write staging
```

JSON writes go to `.tmp` and are renamed into place, so a crash never leaves
a half-written document. `.stickerx` project files are zips of documents,
assets, masks and packs; on import every id is remapped and any path with
`..` or an absolute path is rejected.

## Platform integration

| Concern | Android | iOS | macOS / Windows |
|---|---|---|---|
| Add to WhatsApp | ContentProvider + `ENABLE_STICKER_PACK` intent | pasteboard + `whatsapp://stickerPack` | **not available** (no public API) — export folder / `.stickerx` |
| Import | gallery/camera (`image_picker`), share-in intent | gallery/camera | drag & drop, file/folder picker, clipboard |
| Share out | share sheet (`share_plus`) | share sheet | save dialogs, copy image to clipboard |

Details: [WHATSAPP_INTEGRATION.md](WHATSAPP_INTEGRATION.md).

## Privacy

No network code exists in the apps or packages: no analytics, crash
reporting, accounts, or remote models. The macOS build is sandboxed with
only `files.user-selected.read-write` (no network entitlement). The
optional AI segmentation interface (`SegmentationEngine`) is designed for a
locally imported ONNX model; no engine ships in this version.
