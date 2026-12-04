# ADR 0002 — Offline background removal

- Status: Accepted
- Date: 2026-12-04

## Decision

Background removal is a family of tools, all producing an **alpha mask**
stored as a non-destructive layer mask (the original pixels are never
modified):

| Tool | Needs model | Where | Notes |
|---|---|---|---|
| Manual eraser / restore brush | No | Core (`MaskBrush`) | size, hardness, opacity, feather |
| Color-based removal | No | Core (`ColorKey`) | global key colour + tolerance, optional despill |
| Magic wand | No | Core (`MagicWand`) | scanline flood fill, contiguous or global, tolerance |
| Border flood ("auto remove plain background") | No | Core (`removeUniformBackground`) | seeds from the image border; good for screenshots/product photos |
| Edge refinement / feather | No | Core (`MaskOps`) | erode/dilate, box/gaussian feather, threshold |
| Foreground/background scribbles | No | Core (`ScribbleSegmenter`) | seeded region growing with colour-distance costs |
| Automatic subject segmentation | **Optional model** | `SegmentationEngine` interface | ONNX runtime, CPU fallback, GPU/NNAPI/CoreML when available |

## Model choice for the optional engine

Candidates (all permissively licensed, runnable through ONNX Runtime):

- **U²-Netp** (~4.7 MB, Apache-2.0) — tiny, decent salient-object masks; default.
- **IS-Net general-use** (~44 MB fp16, Apache-2.0) — better edges.
- **MODNet** (~25 MB, Apache-2.0) — portraits only.

Models are never bundled into the base install and never fetched
automatically. Users **import** a `.onnx` file (or, in a later phase,
explicitly trigger a download with a size/licence disclosure). A manifest
(`models/<id>/model.json`) records input size, normalisation, licence and
SHA-256 so imported files are verified before use.

When no model is present the UI shows "Automatic removal needs an optional
model" with an Import button; every other tool continues to work.

## Consequences

- Core stays pure Dart and test-covered for all non-AI tools.
- `SegmentationEngine` is implemented per app with `onnxruntime` platform
  bindings in Phase 6; the interface and the mask pipeline exist from Phase 3.
