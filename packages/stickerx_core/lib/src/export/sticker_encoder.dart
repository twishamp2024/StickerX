import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../imaging/raster.dart';
import 'quantize.dart';
import 'webp_lossless.dart';

enum EncodedFormat { webp, png }

class EncodeResult {
  const EncodeResult(this.bytes, this.format, this.strategy, this.width, this.height);
  final Uint8List bytes;
  final EncodedFormat format;

  /// Human-readable description of the strategy that met the budget,
  /// e.g. "lossless" or "256 colours".
  final String strategy;
  final int width;
  final int height;
  int get length => bytes.length;
}

class EncodeBudgetException implements Exception {
  EncodeBudgetException(this.message, this.smallestBytes);
  final String message;
  final int smallestBytes;
  @override
  String toString() => message;
}

/// Encodes stickers and icons under a byte budget.
///
/// Strategy ladder (first that fits wins):
///  1. lossless, full colour (predictor + subtract-green);
///  2. near-lossless: colour channels rounded to 7, 6, then 5 significant
///     bits (alpha kept exact), which keeps gradients smooth on photos;
///  3. median-cut palettes of 256 → 128 → 64 → 32 colours (lossless palette
///     WebP keeps edges and transparency crisp).
class StickerEncoder {
  const StickerEncoder({this.webp = const WebpLosslessEncoder()});

  final WebpLosslessEncoder webp;

  static const paletteSteps = [256, 128, 64, 32];

  EncodeResult encodeWebp(Raster r, {required int maxBytes}) {
    var smallest = 1 << 62;
    final full = webp.encode(r);
    if (full.length <= maxBytes) {
      return EncodeResult(full, EncodedFormat.webp, 'lossless', r.width, r.height);
    }
    smallest = full.length;
    for (final drop in const [1, 2, 3]) {
      final bytes = webp.encode(nearLossless(r, drop));
      if (bytes.length < smallest) smallest = bytes.length;
      if (bytes.length <= maxBytes) {
        return EncodeResult(
            bytes, EncodedFormat.webp, 'near-lossless (${8 - drop}-bit)', r.width, r.height);
      }
    }
    for (final n in paletteSteps) {
      final q = quantize(r, n);
      final bytes = webp.encode(q);
      if (bytes.length < smallest) smallest = bytes.length;
      if (bytes.length <= maxBytes) {
        return EncodeResult(bytes, EncodedFormat.webp, '$n colours', r.width, r.height);
      }
    }
    throw EncodeBudgetException(
        'Sticker is too detailed to fit in ${maxBytes ~/ 1024} KB '
        '(smallest: ${(smallest / 1024).toStringAsFixed(1)} KB). '
        'Try removing more background or simplifying effects.',
        smallest);
  }

  EncodeResult encodePng(Raster r, {required int maxBytes}) {
    var bytes = img.encodePng(r.toImage(), level: 9);
    if (bytes.length <= maxBytes) {
      return EncodeResult(bytes, EncodedFormat.png, 'lossless', r.width, r.height);
    }
    var smallest = bytes.length;
    for (final n in paletteSteps) {
      final q = quantize(r, n);
      bytes = img.encodePng(q.toImage(), level: 9);
      if (bytes.length < smallest) smallest = bytes.length;
      if (bytes.length <= maxBytes) {
        return EncodeResult(bytes, EncodedFormat.png, '$n colours', r.width, r.height);
      }
    }
    throw EncodeBudgetException(
        'Image does not fit in ${maxBytes ~/ 1024} KB.', smallest);
  }
}

/// Rounds RGB channels of visible pixels to [dropBits] fewer significant
/// bits. Alpha is untouched so cut-out edges stay exact.
Raster nearLossless(Raster r, int dropBits) {
  final out = r.clone();
  final p = out.pixels;
  final step = 1 << dropBits, half = step >> 1;
  for (var i = 0; i < p.length; i += 4) {
    if (p[i + 3] == 0) continue;
    for (var c = 0; c < 3; c++) {
      final v = ((p[i + c] + half) ~/ step) * step;
      p[i + c] = v > 255 ? 256 - step : v;
    }
  }
  return out;
}
