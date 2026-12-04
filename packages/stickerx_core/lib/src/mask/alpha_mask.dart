import 'dart:math' as math;
import 'dart:typed_data';

import '../imaging/raster.dart';
import 'distance.dart';

/// An 8-bit coverage mask (255 = keep, 0 = removed), same size as the
/// working raster of an image layer. Masks are how every background-removal
/// tool works non-destructively: the source pixels are never changed.
class AlphaMask {
  AlphaMask(this.width, this.height, [Uint8List? data])
      : data = data ?? (Uint8List(width * height)..fillRange(0, width * height, 255));

  factory AlphaMask.empty(int w, int h) => AlphaMask(w, h, Uint8List(w * h));

  /// Mask taken from a raster's alpha channel.
  factory AlphaMask.fromAlpha(Raster r) {
    final m = AlphaMask.empty(r.width, r.height);
    for (var i = 0; i < m.data.length; i++) {
      m.data[i] = r.pixels[i * 4 + 3];
    }
    return m;
  }

  final int width;
  final int height;
  final Uint8List data;

  AlphaMask clone() => AlphaMask(width, height, Uint8List.fromList(data));

  int at(int x, int y) => data[y * width + x];

  void invert() {
    for (var i = 0; i < data.length; i++) {
      data[i] = 255 - data[i];
    }
  }

  /// `this = min(this, other)` — intersect.
  void intersect(AlphaMask o) {
    _checkSize(o);
    for (var i = 0; i < data.length; i++) {
      if (o.data[i] < data[i]) data[i] = o.data[i];
    }
  }

  /// `this = max(this, other)` — union.
  void union(AlphaMask o) {
    _checkSize(o);
    for (var i = 0; i < data.length; i++) {
      if (o.data[i] > data[i]) data[i] = o.data[i];
    }
  }

  /// Removes everything selected in [selection] (selection 255 → mask 0).
  void subtract(AlphaMask selection) {
    _checkSize(selection);
    for (var i = 0; i < data.length; i++) {
      final keep = 255 - selection.data[i];
      if (keep < data[i]) data[i] = keep;
    }
  }

  /// Multiplies [raster]'s alpha by this mask and returns a new raster.
  Raster applyTo(Raster raster) {
    if (raster.width != width || raster.height != height) {
      throw ArgumentError('Mask/raster size mismatch');
    }
    final out = raster.clone();
    for (var i = 0; i < data.length; i++) {
      final a = out.pixels[i * 4 + 3];
      out.pixels[i * 4 + 3] = (a * data[i] + 127) ~/ 255;
    }
    return out;
  }

  /// Grows (positive) or shrinks (negative) the kept region by [radius]
  /// pixels with an exact Euclidean distance transform. Anti-aliased.
  AlphaMask grow(double radius) {
    if (radius == 0) return clone();
    final out = AlphaMask.empty(width, height);
    if (radius > 0) {
      final dist = distanceToOpaque(data, width, height);
      for (var i = 0; i < data.length; i++) {
        // A kept pixel spans ±0.5 px, so the grown edge lies radius + 0.5
        // beyond its centre; coverage is measured at pixel centres.
        final cov = (radius + 1 - dist[i]).clamp(0.0, 1.0);
        out.data[i] = math.max(data[i], (cov * 255).round());
      }
    } else {
      final r = -radius;
      final dist = distanceToTransparent(data, width, height);
      for (var i = 0; i < data.length; i++) {
        // The current edge lies 0.5 px before the nearest removed pixel.
        final cov = (dist[i] - r).clamp(0.0, 1.0);
        out.data[i] = math.min(data[i], (cov * 255).round());
      }
    }
    return out;
  }

  /// Softens edges with a separable 3-pass box blur (≈ gaussian, σ≈radius/√3·…).
  AlphaMask feather(double radius) {
    if (radius <= 0) return clone();
    final f = Float32List(data.length);
    for (var i = 0; i < data.length; i++) {
      f[i] = data[i].toDouble();
    }
    boxBlur3(f, width, height, radius);
    final out = AlphaMask.empty(width, height);
    for (var i = 0; i < f.length; i++) {
      out.data[i] = f[i].round().clamp(0, 255);
    }
    return out;
  }

  /// Hard threshold, useful before outlining a soft mask.
  AlphaMask threshold(int t) {
    final out = AlphaMask.empty(width, height);
    for (var i = 0; i < data.length; i++) {
      out.data[i] = data[i] >= t ? 255 : 0;
    }
    return out;
  }

  /// Edge refinement: removes isolated specks smaller than [minArea] pixels
  /// and fills holes smaller than [minArea], then feathers by [feather].
  AlphaMask refine({int minArea = 24, double feather = 0.8}) {
    final hard = threshold(128);
    _removeSmallComponents(hard.data, width, height, minArea, 255);
    _removeSmallComponents(hard.data, width, height, minArea, 0);
    return hard.feather(feather);
  }

  void _checkSize(AlphaMask o) {
    if (o.width != width || o.height != height) {
      throw ArgumentError('Mask size mismatch');
    }
  }

  /// Encodes as an 8-bit grayscale raster (for storage as PNG).
  Raster toRaster() {
    final r = Raster(width, height);
    for (var i = 0; i < data.length; i++) {
      final v = data[i];
      r.pixels[i * 4] = v;
      r.pixels[i * 4 + 1] = v;
      r.pixels[i * 4 + 2] = v;
      r.pixels[i * 4 + 3] = 255;
    }
    return r;
  }

  factory AlphaMask.fromGrayRaster(Raster r) {
    final m = AlphaMask.empty(r.width, r.height);
    for (var i = 0; i < m.data.length; i++) {
      m.data[i] = r.pixels[i * 4];
    }
    return m;
  }
}

/// Flood-fills connected components of value [target] (4-connected) and
/// flips those smaller than [minArea] to the opposite value.
void _removeSmallComponents(
    Uint8List d, int w, int h, int minArea, int target) {
  final seen = Uint8List(d.length);
  final stack = <int>[];
  final comp = <int>[];
  for (var s = 0; s < d.length; s++) {
    if (seen[s] == 1 || d[s] != target) continue;
    comp.clear();
    stack
      ..clear()
      ..add(s);
    seen[s] = 1;
    var touchesBorder = false;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      comp.add(i);
      final x = i % w, y = i ~/ w;
      if (x == 0 || y == 0 || x == w - 1 || y == h - 1) touchesBorder = true;
      void visit(int j) {
        if (seen[j] == 0 && d[j] == target) {
          seen[j] = 1;
          stack.add(j);
        }
      }

      if (x > 0) visit(i - 1);
      if (x < w - 1) visit(i + 1);
      if (y > 0) visit(i - w);
      if (y < h - 1) visit(i + w);
    }
    // Background regions touching the border are real background, not holes.
    if (target == 0 && touchesBorder) continue;
    if (comp.length < minArea) {
      for (final i in comp) {
        d[i] = 255 - target;
      }
    }
  }
}

/// In-place separable blur approximating a gaussian with three box passes.
void boxBlur3(Float32List f, int w, int h, double radius) {
  if (radius <= 0) return;
  // Box sizes for 3 passes approximating gaussian sigma = radius / 2.
  final sigma = radius / 2;
  final boxes = _boxesForGauss(sigma, 3);
  final tmp = Float32List(f.length);
  for (final b in boxes) {
    final r = (b - 1) ~/ 2;
    if (r <= 0) continue;
    _boxH(f, tmp, w, h, r);
    _boxV(tmp, f, w, h, r);
  }
}

List<int> _boxesForGauss(double sigma, int n) {
  final wIdeal = math.sqrt((12 * sigma * sigma / n) + 1);
  var wl = wIdeal.floor();
  if (wl.isEven) wl--;
  final wu = wl + 2;
  final mIdeal =
      (12 * sigma * sigma - n * wl * wl - 4 * n * wl - 3 * n) / (-4 * wl - 4);
  final m = mIdeal.round();
  return [for (var i = 0; i < n; i++) i < m ? wl : wu];
}

void _boxH(Float32List src, Float32List dst, int w, int h, int r) {
  final norm = 1 / (2 * r + 1);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    double acc = 0;
    for (var x = -r - 1; x < r; x++) {
      acc += src[row + x.clamp(0, w - 1)];
    }
    for (var x = 0; x < w; x++) {
      acc += src[row + (x + r).clamp(0, w - 1)] -
          src[row + (x - r - 1).clamp(0, w - 1)];
      dst[row + x] = acc * norm;
    }
  }
}

void _boxV(Float32List src, Float32List dst, int w, int h, int r) {
  final norm = 1 / (2 * r + 1);
  for (var x = 0; x < w; x++) {
    double acc = 0;
    for (var y = -r - 1; y < r; y++) {
      acc += src[y.clamp(0, h - 1) * w + x];
    }
    for (var y = 0; y < h; y++) {
      acc += src[(y + r).clamp(0, h - 1) * w + x] -
          src[(y - r - 1).clamp(0, h - 1) * w + x];
      dst[y * w + x] = acc * norm;
    }
  }
}
