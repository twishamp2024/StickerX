# ADR 0003 — WebP export without native dependencies

- Status: Accepted
- Date: 2026-12-04

## Context

WhatsApp requires 512×512 WebP stickers ≤ 100 KB (static) and a 96×96 tray
icon ≤ 50 KB (PNG on iOS). `package:image` decodes WebP but cannot encode it.
Platform encoders exist on Android/iOS but not uniformly on macOS/Windows.

## Decision

StickerX Core implements a **pure-Dart lossless WebP (VP8L) encoder**:

- RIFF/WEBP container with `VP8L` chunk (alpha included).
- Subtract-green transform plus a **predictor transform** (16×16 tiles,
  best of the 14 VP8L prediction modes per tile by residual entropy).
- Canonical, length-limited Huffman coding of the green/red/blue/alpha/
  distance alphabets, LZ77 backward references (hash-chain matcher) and a
  colour cache.
- Optional **colour-indexing transform**: when an image has ≤ 256 colours
  (after optional quantisation) pixels are bundled into packed palette
  indices — this produces very small files for sticker art.

To fit the size budget the exporter tries, in order:
1. lossless, full colour;
2. **near-lossless**: RGB rounded to 7, 6, then 5 significant bits (alpha
   untouched), still encoded losslessly — keeps photo gradients smooth;
3. median-cut quantisation to 256 → 128 → 64 → 32 colours (alpha
   preserved), lossless palette encoding;
4. fail with `EncodeBudgetException` describing the final size.

Every encoder output is round-trip tested by decoding with `package:image`,
and `tool/verify_with_sips.dart` decodes the same files with Apple ImageIO
(bit-exact on all cases).

## Consequences

- Identical, deterministic output on all four platforms; fully offline.
- Lossy VP8 is not implemented. Thanks to the predictor transform and the
  near-lossless step, typical photo stickers land at 70–96 KB without
  visible banding; very noisy photos can still fall through to palettes. A native `libwebp` encoder can be plugged in behind
  `StickerEncoder` later without changing callers.
