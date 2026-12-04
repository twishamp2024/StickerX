import 'dart:typed_data';

import '../imaging/raster.dart';

/// Median-cut colour quantisation in RGBA space.
///
/// Fully transparent pixels collapse to one entry; remaining colours are
/// split along their widest channel (weighted by pixel count) until
/// [maxColors] boxes exist, then every pixel is mapped to its nearest box
/// average. Alpha is treated as a fourth dimension, so soft anti-aliased
/// edges keep graded transparency.
Raster quantize(Raster src, int maxColors) {
  // Histogram of distinct colours (5-6 bits per channel pre-quantisation
  // bounds memory while staying visually lossless for 512 px stickers).
  final counts = <int, int>{};
  final p = src.pixels;
  for (var i = 0; i < p.length; i += 4) {
    final a = p[i + 3];
    if (a == 0) continue;
    final key = _pack(p[i], p[i + 1], p[i + 2], a);
    counts[key] = (counts[key] ?? 0) + 1;
  }
  final out = src.clone();
  if (counts.isEmpty) return out;

  final colors = counts.keys.toList();
  final weights = [for (final c in colors) counts[c]!];
  final idx = List<int>.generate(colors.length, (i) => i);
  final boxes = <_Box>[_Box(0, colors.length)..analyze(colors, weights, idx)];

  final target = maxColors - 1; // reserve one entry for transparent
  while (boxes.length < target) {
    // Split the box with the largest weighted range.
    _Box? best;
    var bestScore = -1.0;
    for (final b in boxes) {
      if (b.end - b.start < 2) continue;
      final s = b.range * b.weight.toDouble();
      if (s > bestScore) {
        bestScore = s;
        best = b;
      }
    }
    if (best == null) break;
    final ch = best.widestChannel;
    final sub = idx.sublist(best.start, best.end)
      ..sort((a, b) => _ch(colors[a], ch).compareTo(_ch(colors[b], ch)));
    idx.setRange(best.start, best.end, sub);
    // Weighted median.
    final half = best.weight / 2;
    var acc = 0, cut = best.start + 1;
    for (var k = best.start; k < best.end - 1; k++) {
      acc += weights[idx[k]];
      if (acc >= half) {
        cut = k + 1;
        break;
      }
    }
    boxes.remove(best);
    boxes
      ..add(_Box(best.start, cut)..analyze(colors, weights, idx))
      ..add(_Box(cut, best.end)..analyze(colors, weights, idx));
  }

  final palette = <List<int>>[];
  for (final b in boxes) {
    double r = 0, g = 0, bl = 0, a = 0, w = 0;
    for (var k = b.start; k < b.end; k++) {
      final c = colors[idx[k]], cw = weights[idx[k]];
      r += _ch(c, 0) * cw;
      g += _ch(c, 1) * cw;
      bl += _ch(c, 2) * cw;
      a += _ch(c, 3) * cw;
      w += cw;
    }
    palette.add([
      (r / w).round(),
      (g / w).round(),
      (bl / w).round(),
      (a / w).round().clamp(1, 255)
    ]);
  }

  final mapCache = <int, int>{};
  for (var i = 0; i < p.length; i += 4) {
    final a = p[i + 3];
    if (a == 0) {
      out.pixels[i] = out.pixels[i + 1] = out.pixels[i + 2] = 0;
      continue;
    }
    final key = _pack(p[i], p[i + 1], p[i + 2], a);
    final pi = mapCache[key] ??= _nearest(palette, p[i], p[i + 1], p[i + 2], a);
    final c = palette[pi];
    out.pixels[i] = c[0];
    out.pixels[i + 1] = c[1];
    out.pixels[i + 2] = c[2];
    out.pixels[i + 3] = c[3];
  }
  return out;
}

int _pack(int r, int g, int b, int a) => (a << 24) | (r << 16) | (g << 8) | b;

int _ch(int c, int ch) => switch (ch) {
      0 => (c >> 16) & 0xff,
      1 => (c >> 8) & 0xff,
      2 => c & 0xff,
      _ => (c >> 24) & 0xff,
    };

int _nearest(List<List<int>> pal, int r, int g, int b, int a) {
  var best = 0, bestD = 1 << 62;
  for (var k = 0; k < pal.length; k++) {
    final c = pal[k];
    final dr = c[0] - r, dg = c[1] - g, db = c[2] - b, da = c[3] - a;
    // Colour error matters less where pixels are mostly transparent.
    final d = (dr * dr * 2 + dg * dg * 4 + db * db * 3) * a ~/ 255 + da * da * 3;
    if (d < bestD) {
      bestD = d;
      best = k;
    }
  }
  return best;
}

class _Box {
  _Box(this.start, this.end);
  final int start, end;
  int weight = 0;
  int range = 0;
  int widestChannel = 0;

  void analyze(List<int> colors, List<int> weights, List<int> idx) {
    final lo = Int32List(4)..fillRange(0, 4, 255);
    final hi = Int32List(4);
    weight = 0;
    for (var k = start; k < end; k++) {
      final c = colors[idx[k]];
      weight += weights[idx[k]];
      for (var ch = 0; ch < 4; ch++) {
        final v = _ch(c, ch);
        if (v < lo[ch]) lo[ch] = v;
        if (v > hi[ch]) hi[ch] = v;
      }
    }
    range = -1;
    for (var ch = 0; ch < 4; ch++) {
      final r = hi[ch] - lo[ch];
      if (r > range) {
        range = r;
        widestChannel = ch;
      }
    }
  }
}
