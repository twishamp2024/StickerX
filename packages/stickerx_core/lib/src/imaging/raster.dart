import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../geometry/affine.dart';

/// An 8-bit RGBA raster with straight (non-premultiplied) alpha, stored
/// row-major in a single [Uint8List] so it can be moved between isolates
/// cheaply.
class Raster {
  Raster(this.width, this.height, [Uint8List? pixels])
      : pixels = pixels ?? Uint8List(width * height * 4) {
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Raster size must be positive: ${width}x$height');
    }
    if (this.pixels.length != width * height * 4) {
      throw ArgumentError('Pixel buffer size mismatch');
    }
  }

  final int width;
  final int height;
  final Uint8List pixels;

  factory Raster.filled(int w, int h, int r, int g, int b, int a) {
    final out = Raster(w, h);
    final p = out.pixels;
    for (var i = 0; i < p.length; i += 4) {
      p[i] = r;
      p[i + 1] = g;
      p[i + 2] = b;
      p[i + 3] = a;
    }
    return out;
  }

  /// Converts any `package:image` image to straight RGBA8.
  factory Raster.fromImage(img.Image image) {
    final src = image.numChannels == 4 &&
            image.format == img.Format.uint8 &&
            !image.hasPalette
        ? image
        : image.convert(format: img.Format.uint8, numChannels: 4);
    final bytes = src.getBytes(order: img.ChannelOrder.rgba);
    return Raster(src.width, src.height, Uint8List.fromList(bytes));
  }

  img.Image toImage() => img.Image.fromBytes(
        width: width,
        height: height,
        bytes: pixels.buffer,
        bytesOffset: pixels.offsetInBytes,
        numChannels: 4,
        order: img.ChannelOrder.rgba,
      );

  Raster clone() => Raster(width, height, Uint8List.fromList(pixels));

  int alphaAt(int x, int y) => pixels[(y * width + x) * 4 + 3];

  /// 0xAARRGGBB.
  int argbAt(int x, int y) {
    final i = (y * width + x) * 4;
    return (pixels[i + 3] << 24) |
        (pixels[i] << 16) |
        (pixels[i + 1] << 8) |
        pixels[i + 2];
  }

  bool get hasTransparency {
    for (var i = 3; i < pixels.length; i += 4) {
      if (pixels[i] != 255) return true;
    }
    return false;
  }

  /// Bounding box of pixels with alpha > [threshold], or null if empty.
  ({int left, int top, int right, int bottom})? opaqueBounds(
      {int threshold = 0}) {
    var l = width, t = height, r = -1, b = -1;
    for (var y = 0; y < height; y++) {
      final row = y * width * 4;
      for (var x = 0; x < width; x++) {
        if (pixels[row + x * 4 + 3] > threshold) {
          if (x < l) l = x;
          if (x > r) r = x;
          if (y < t) t = y;
          if (y > b) b = y;
        }
      }
    }
    if (r < 0) return null;
    return (left: l, top: t, right: r, bottom: b);
  }

  Raster crop(int x, int y, int w, int h) {
    final x0 = x.clamp(0, width - 1), y0 = y.clamp(0, height - 1);
    final cw = math.min(w, width - x0), ch = math.min(h, height - y0);
    final out = Raster(math.max(1, cw), math.max(1, ch));
    for (var row = 0; row < out.height; row++) {
      final s = ((y0 + row) * width + x0) * 4;
      out.pixels.setRange(row * out.width * 4, (row + 1) * out.width * 4,
          pixels, s);
    }
    return out;
  }

  Raster flipHorizontal() {
    final out = Raster(width, height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final s = (y * width + x) * 4, d = (y * width + (width - 1 - x)) * 4;
        out.pixels.setRange(d, d + 4, pixels, s);
      }
    }
    return out;
  }

  Raster flipVertical() {
    final out = Raster(width, height);
    final stride = width * 4;
    for (var y = 0; y < height; y++) {
      out.pixels.setRange(
          (height - 1 - y) * stride, (height - y) * stride, pixels, y * stride);
    }
    return out;
  }

  /// Rotates by a multiple of 90° clockwise.
  Raster rotate90(int quarterTurns) {
    final q = quarterTurns % 4;
    if (q == 0) return clone();
    final ow = q.isOdd ? height : width, oh = q.isOdd ? width : height;
    final out = Raster(ow, oh);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final (nx, ny) = switch (q) {
          1 => (height - 1 - y, x),
          2 => (width - 1 - x, height - 1 - y),
          _ => (y, width - 1 - x),
        };
        final s = (y * width + x) * 4, d = (ny * ow + nx) * 4;
        out.pixels.setRange(d, d + 4, pixels, s);
      }
    }
    return out;
  }

  /// High-quality resize. Downscaling uses premultiplied area averaging
  /// (no halos around transparent edges); upscaling uses bilinear.
  Raster resize(int newWidth, int newHeight) {
    if (newWidth == width && newHeight == height) return clone();
    if (newWidth <= width && newHeight <= height) {
      return _areaDownscale(newWidth, newHeight);
    }
    final out = Raster(newWidth, newHeight);
    final sx = width / newWidth, sy = height / newHeight;
    final tmp = Float64List(4);
    for (var y = 0; y < newHeight; y++) {
      for (var x = 0; x < newWidth; x++) {
        sampleBilinear((x + 0.5) * sx - 0.5, (y + 0.5) * sy - 0.5, tmp);
        _storePremul(out.pixels, (y * newWidth + x) * 4, tmp);
      }
    }
    return out;
  }

  /// Scales to fit inside [maxEdge] keeping aspect; returns self if already
  /// small enough.
  Raster fitWithin(int maxEdge) {
    final edge = math.max(width, height);
    if (edge <= maxEdge) return this;
    final s = maxEdge / edge;
    return resize(math.max(1, (width * s).round()),
        math.max(1, (height * s).round()));
  }

  Raster _areaDownscale(int nw, int nh) {
    final out = Raster(nw, nh);
    final sx = width / nw, sy = height / nh;
    for (var oy = 0; oy < nh; oy++) {
      final y0 = oy * sy, y1 = y0 + sy;
      for (var ox = 0; ox < nw; ox++) {
        final x0 = ox * sx, x1 = x0 + sx;
        double r = 0, g = 0, b = 0, a = 0, wsum = 0;
        for (var y = y0.floor(); y < y1.ceil() && y < height; y++) {
          final wy = math.min(y + 1.0, y1) - math.max(y.toDouble(), y0);
          for (var x = x0.floor(); x < x1.ceil() && x < width; x++) {
            final wx = math.min(x + 1.0, x1) - math.max(x.toDouble(), x0);
            final w = wx * wy;
            final i = (y * width + x) * 4;
            final al = pixels[i + 3] * w;
            r += pixels[i] * al;
            g += pixels[i + 1] * al;
            b += pixels[i + 2] * al;
            a += al;
            wsum += w;
          }
        }
        final d = (oy * nw + ox) * 4;
        if (a > 0) {
          out.pixels[d] = (r / a).round().clamp(0, 255);
          out.pixels[d + 1] = (g / a).round().clamp(0, 255);
          out.pixels[d + 2] = (b / a).round().clamp(0, 255);
        }
        out.pixels[d + 3] = (a / wsum).round().clamp(0, 255);
      }
    }
    return out;
  }

  /// Bilinear sample in premultiplied space; writes premultiplied
  /// [r,g,b,a] (0..255 floats) into [out]. Outside pixels are transparent.
  void sampleBilinear(double fx, double fy, Float64List out) {
    final x0 = fx.floor(), y0 = fy.floor();
    final tx = fx - x0, ty = fy - y0;
    out[0] = out[1] = out[2] = out[3] = 0;
    for (var j = 0; j < 2; j++) {
      final y = y0 + j;
      if (y < 0 || y >= height) continue;
      final wy = j == 0 ? 1 - ty : ty;
      for (var i = 0; i < 2; i++) {
        final x = x0 + i;
        if (x < 0 || x >= width) continue;
        final w = (i == 0 ? 1 - tx : tx) * wy;
        if (w == 0) continue;
        final p = (y * width + x) * 4;
        final a = pixels[p + 3] * w;
        out[0] += pixels[p] * a / 255;
        out[1] += pixels[p + 1] * a / 255;
        out[2] += pixels[p + 2] * a / 255;
        out[3] += a;
      }
    }
  }

  /// Copies the pixel region of [crop] (in this raster's pixels) into a new
  /// raster; fractional edges are snapped outward.
  Raster cropRect(Rect2 crop) {
    final l = crop.left.floor().clamp(0, width - 1);
    final t = crop.top.floor().clamp(0, height - 1);
    final r = crop.right.ceil().clamp(l + 1, width);
    final b = crop.bottom.ceil().clamp(t + 1, height);
    return this.crop(l, t, r - l, b - t);
  }
}

void _storePremul(Uint8List dst, int i, Float64List p) {
  final a = p[3];
  if (a <= 0.0001) {
    dst[i] = dst[i + 1] = dst[i + 2] = dst[i + 3] = 0;
    return;
  }
  final inv = 255 / a;
  dst[i] = (p[0] * inv).round().clamp(0, 255);
  dst[i + 1] = (p[1] * inv).round().clamp(0, 255);
  dst[i + 2] = (p[2] * inv).round().clamp(0, 255);
  dst[i + 3] = a.round().clamp(0, 255);
}

/// Writes a premultiplied float sample as straight RGBA.
void storePremultiplied(Uint8List dst, int i, Float64List p) =>
    _storePremul(dst, i, p);
