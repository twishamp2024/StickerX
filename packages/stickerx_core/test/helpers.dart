import 'dart:math' as math;
import 'dart:typed_data';

import 'package:stickerx_core/stickerx_core.dart';

/// Opaque disc of [color] on a transparent canvas.
Raster disc(int size, double radius, {int argb = 0xFFE5484D}) {
  final r = Raster(size, size);
  final c = size / 2;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final d = math.sqrt(math.pow(x + 0.5 - c, 2) + math.pow(y + 0.5 - c, 2));
      final cov = (radius - d + 0.5).clamp(0.0, 1.0);
      if (cov <= 0) continue;
      final i = (y * size + x) * 4;
      r.pixels[i] = (argb >> 16) & 0xff;
      r.pixels[i + 1] = (argb >> 8) & 0xff;
      r.pixels[i + 2] = argb & 0xff;
      r.pixels[i + 3] = (cov * 255).round();
    }
  }
  return r;
}

/// Pseudo-photo: smooth gradients plus deterministic noise.
Raster noisyPhoto(int w, int h, {int seed = 7, int noise = 40}) {
  final rnd = math.Random(seed);
  final r = Raster(w, h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 4;
      r.pixels[i] = (x * 255 ~/ w + rnd.nextInt(noise)).clamp(0, 255);
      r.pixels[i + 1] = (y * 255 ~/ h + rnd.nextInt(noise)).clamp(0, 255);
      r.pixels[i + 2] = ((x + y) * 128 ~/ (w + h) + rnd.nextInt(noise)).clamp(0, 255);
      r.pixels[i + 3] = 255;
    }
  }
  return r;
}

/// Subject (filled square) on a uniform backdrop.
Raster subjectOnBackdrop(int size, {int bg = 0xFF2EA043, int fg = 0xFF1F1F1F}) {
  final r = Raster.filled(size, size, (bg >> 16) & 0xff, (bg >> 8) & 0xff, bg & 0xff, 255);
  final q = size ~/ 4;
  for (var y = q; y < size - q; y++) {
    for (var x = q; x < size - q; x++) {
      final i = (y * size + x) * 4;
      r.pixels[i] = (fg >> 16) & 0xff;
      r.pixels[i + 1] = (fg >> 8) & 0xff;
      r.pixels[i + 2] = fg & 0xff;
    }
  }
  return r;
}

bool sameRgba(Raster a, Raster b, {bool ignoreInvisibleRgb = true}) {
  if (a.width != b.width || a.height != b.height) return false;
  for (var i = 0; i < a.pixels.length; i += 4) {
    if (a.pixels[i + 3] != b.pixels[i + 3]) return false;
    if (ignoreInvisibleRgb && a.pixels[i + 3] == 0) continue;
    for (var c = 0; c < 3; c++) {
      if (a.pixels[i + c] != b.pixels[i + c]) return false;
    }
  }
  return true;
}

Uint8List bytes(List<int> l) => Uint8List.fromList(l);
