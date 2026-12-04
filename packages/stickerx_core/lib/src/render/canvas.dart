import 'dart:math' as math;
import 'dart:typed_data';

import '../geometry/affine.dart';
import '../imaging/raster.dart';

/// A floating-point, premultiplied RGBA canvas used for compositing.
///
/// Premultiplied floats keep repeated source-over blending, resampling and
/// blurring free of dark fringes and 8-bit banding.
class PremulCanvas {
  PremulCanvas(this.width, this.height) : data = Float32List(width * height * 4);

  final int width;
  final int height;

  /// r, g, b, a in 0..1, premultiplied.
  final Float32List data;

  /// Alpha channel as 0..1 floats (copy).
  Float32List alpha() {
    final a = Float32List(width * height);
    for (var i = 0; i < a.length; i++) {
      a[i] = data[i * 4 + 3];
    }
    return a;
  }

  /// Source-over draws [src] transformed by [m] (raster px → canvas px),
  /// with bilinear filtering (or area-averaged when strongly minified).
  void drawRaster(Raster src, Affine m, {double opacity = 1}) {
    if (opacity <= 0) return;
    final inv = m.invert();
    if (inv == null) return;
    // Pre-shrink heavily minified sources to avoid aliasing.
    final scale = math.sqrt(m.determinant.abs());
    var source = src;
    var mm = m;
    if (scale < 0.5) {
      final f = (1 / scale).floor().clamp(1, 64);
      final nw = math.max(1, src.width ~/ f), nh = math.max(1, src.height ~/ f);
      source = src.resize(nw, nh);
      mm = m.multiply(Affine.scale(src.width / nw, src.height / nh));
    }
    final mi = mm.invert()!;
    // Destination bounding box.
    final corners = [
      mm.apply(const Vec2(0, 0)),
      mm.apply(Vec2(source.width.toDouble(), 0)),
      mm.apply(Vec2(0, source.height.toDouble())),
      mm.apply(Vec2(source.width.toDouble(), source.height.toDouble())),
    ];
    final x0 = corners.map((c) => c.x).reduce(math.min).floor().clamp(0, width);
    final x1 = corners.map((c) => c.x).reduce(math.max).ceil().clamp(0, width);
    final y0 = corners.map((c) => c.y).reduce(math.min).floor().clamp(0, height);
    final y1 = corners.map((c) => c.y).reduce(math.max).ceil().clamp(0, height);
    final s = Float64List(4);
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        final p = mi.apply(Vec2(x + 0.5, y + 0.5));
        source.sampleBilinear(p.x - 0.5, p.y - 0.5, s);
        final sa = s[3] / 255 * opacity;
        if (sa <= 0) continue;
        final d = (y * width + x) * 4;
        final k = 1 - sa;
        data[d] = s[0] / 255 * opacity + data[d] * k;
        data[d + 1] = s[1] / 255 * opacity + data[d + 1] * k;
        data[d + 2] = s[2] / 255 * opacity + data[d + 2] * k;
        data[d + 3] = sa + data[d + 3] * k;
      }
    }
  }

  /// Source-over fills colour where [coverage] (0..1 per pixel) is set.
  /// [colorAt] returns straight 0xAARRGGBB per pixel index.
  void fillCoverage(Float32List coverage, int Function(int index) colorAt,
      {double opacity = 1, bool behind = false}) {
    for (var i = 0; i < coverage.length; i++) {
      final c = coverage[i];
      if (c <= 0) continue;
      final argb = colorAt(i);
      final sa = c * ((argb >> 24) & 0xff) / 255 * opacity;
      if (sa <= 0) continue;
      final sr = ((argb >> 16) & 0xff) / 255 * sa;
      final sg = ((argb >> 8) & 0xff) / 255 * sa;
      final sb = (argb & 0xff) / 255 * sa;
      final d = i * 4;
      if (behind) {
        // Destination-over: paint underneath existing content.
        final k = 1 - data[d + 3];
        data[d] += sr * k;
        data[d + 1] += sg * k;
        data[d + 2] += sb * k;
        data[d + 3] += sa * k;
      } else {
        final k = 1 - sa;
        data[d] = sr + data[d] * k;
        data[d + 1] = sg + data[d + 1] * k;
        data[d + 2] = sb + data[d + 2] * k;
        data[d + 3] = sa + data[d + 3] * k;
      }
    }
  }

  /// Draws another canvas underneath (destination-over) or on top.
  void composite(PremulCanvas other, {bool behind = false}) {
    for (var d = 0; d < data.length; d += 4) {
      final sa = other.data[d + 3];
      if (sa <= 0) continue;
      if (behind) {
        final k = 1 - data[d + 3];
        for (var c = 0; c < 4; c++) {
          data[d + c] += other.data[d + c] * k;
        }
      } else {
        final k = 1 - sa;
        for (var c = 0; c < 4; c++) {
          data[d + c] = other.data[d + c] + data[d + c] * k;
        }
      }
    }
  }

  Raster toRaster() {
    final out = Raster(width, height);
    final p = out.pixels;
    for (var i = 0; i < width * height; i++) {
      final d = i * 4;
      final a = data[d + 3].clamp(0.0, 1.0);
      if (a <= 1 / 512) continue;
      p[d] = (data[d] / a * 255).round().clamp(0, 255);
      p[d + 1] = (data[d + 1] / a * 255).round().clamp(0, 255);
      p[d + 2] = (data[d + 2] / a * 255).round().clamp(0, 255);
      p[d + 3] = (a * 255).round();
    }
    return out;
  }

  static PremulCanvas fromRaster(Raster r) {
    final c = PremulCanvas(r.width, r.height);
    for (var i = 0; i < r.width * r.height; i++) {
      final d = i * 4;
      final a = r.pixels[d + 3] / 255;
      c.data[d] = r.pixels[d] / 255 * a;
      c.data[d + 1] = r.pixels[d + 1] / 255 * a;
      c.data[d + 2] = r.pixels[d + 2] / 255 * a;
      c.data[d + 3] = a;
    }
    return c;
  }
}
