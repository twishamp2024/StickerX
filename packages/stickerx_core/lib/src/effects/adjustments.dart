import 'dart:math' as math;
import 'dart:typed_data';

import '../imaging/raster.dart';
import '../mask/alpha_mask.dart' show boxBlur3;
import '../model/style.dart';

/// Applies colour [Adjustments] to a raster, returning a new raster.
///
/// Colour operations are folded into a single 4×5 colour matrix (the same
/// model as CSS/SVG filters), then blur is applied in premultiplied space.
Raster applyAdjustments(Raster src, Adjustments adj) {
  if (adj.isNeutral) return src;
  final m = colorMatrixFor(adj);
  final out = src.clone();
  final p = out.pixels;
  if (!_isIdentity(m)) {
    for (var i = 0; i < p.length; i += 4) {
      if (p[i + 3] == 0) continue;
      final r = p[i].toDouble(), g = p[i + 1].toDouble(), b = p[i + 2].toDouble();
      p[i] = (m[0] * r + m[1] * g + m[2] * b + m[4]).round().clamp(0, 255);
      p[i + 1] = (m[5] * r + m[6] * g + m[7] * b + m[9]).round().clamp(0, 255);
      p[i + 2] = (m[10] * r + m[11] * g + m[12] * b + m[14]).round().clamp(0, 255);
    }
  }
  if (adj.blur > 0) return blurRaster(out, adj.blur);
  return out;
}

/// Premultiplied 3-pass box blur of all channels.
Raster blurRaster(Raster src, double radius) {
  final n = src.width * src.height;
  final ch = List.generate(4, (_) => Float32List(n));
  for (var i = 0; i < n; i++) {
    final a = src.pixels[i * 4 + 3] / 255;
    ch[0][i] = src.pixels[i * 4] * a;
    ch[1][i] = src.pixels[i * 4 + 1] * a;
    ch[2][i] = src.pixels[i * 4 + 2] * a;
    ch[3][i] = a;
  }
  for (final c in ch) {
    boxBlur3(c, src.width, src.height, radius);
  }
  final out = Raster(src.width, src.height);
  for (var i = 0; i < n; i++) {
    final a = ch[3][i];
    if (a <= 1 / 512) continue;
    out.pixels[i * 4] = (ch[0][i] / a).round().clamp(0, 255);
    out.pixels[i * 4 + 1] = (ch[1][i] / a).round().clamp(0, 255);
    out.pixels[i * 4 + 2] = (ch[2][i] / a).round().clamp(0, 255);
    out.pixels[i * 4 + 3] = (a * 255).round().clamp(0, 255);
  }
  return out;
}

/// Row-major 4×5 colour matrix (alpha row omitted from use; offsets in 0..255).
List<double> colorMatrixFor(Adjustments a) {
  var m = _identity();
  if (a.brightness != 0) {
    final o = a.brightness * 255 * 0.6;
    m = _concat(_scaleOffset(1, o), m);
  }
  if (a.contrast != 0) {
    final c = a.contrast >= 0 ? 1 + a.contrast * 1.5 : 1 + a.contrast;
    m = _concat(_scaleOffset(c, 128 * (1 - c)), m);
  }
  if (a.saturation != 0) {
    m = _concat(_saturate(1 + a.saturation), m);
  }
  if (a.hue != 0) {
    m = _concat(_hueRotate(a.hue * math.pi / 180), m);
  }
  if (a.grayscale > 0) {
    m = _concat(_saturate(1 - a.grayscale.clamp(0.0, 1.0)), m);
  }
  if (a.sepia > 0) {
    m = _concat(_lerpMatrix(_identity(), _sepia(), a.sepia.clamp(0.0, 1.0)), m);
  }
  if (a.tint != null && a.tintAmount > 0) {
    final t = a.tintAmount.clamp(0.0, 1.0);
    final tint = a.tint!;
    // Luminance-preserving colourise blended with original.
    final colorize = <double>[
      0.2126 * tint.r / 255, 0.7152 * tint.r / 255, 0.0722 * tint.r / 255, 0, 0,
      0.2126 * tint.g / 255, 0.7152 * tint.g / 255, 0.0722 * tint.g / 255, 0, 0,
      0.2126 * tint.b / 255, 0.7152 * tint.b / 255, 0.0722 * tint.b / 255, 0, 0,
      0, 0, 0, 1, 0,
    ];
    m = _concat(_lerpMatrix(_identity(), colorize, t), m);
  }
  return m;
}

List<double> _identity() => <double>[
      1, 0, 0, 0, 0, //
      0, 1, 0, 0, 0,
      0, 0, 1, 0, 0,
      0, 0, 0, 1, 0,
    ];

bool _isIdentity(List<double> m) {
  final id = _identity();
  for (var i = 0; i < 20; i++) {
    if ((m[i] - id[i]).abs() > 1e-9) return false;
  }
  return true;
}

List<double> _scaleOffset(double s, double o) => <double>[
      s, 0, 0, 0, o, //
      0, s, 0, 0, o,
      0, 0, s, 0, o,
      0, 0, 0, 1, 0,
    ];

List<double> _saturate(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  return <double>[
    lr + (1 - lr) * s, lg - lg * s, lb - lb * s, 0, 0, //
    lr - lr * s, lg + (1 - lg) * s, lb - lb * s, 0, 0,
    lr - lr * s, lg - lg * s, lb + (1 - lb) * s, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

List<double> _hueRotate(double rad) {
  final c = math.cos(rad), s = math.sin(rad);
  return <double>[
    0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0, 0, //
    0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0, 0,
    0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

List<double> _sepia() => <double>[
      0.393, 0.769, 0.189, 0, 0, //
      0.349, 0.686, 0.168, 0, 0,
      0.272, 0.534, 0.131, 0, 0,
      0, 0, 0, 1, 0,
    ];

List<double> _lerpMatrix(List<double> a, List<double> b, double t) =>
    [for (var i = 0; i < 20; i++) a[i] + (b[i] - a[i]) * t];

/// Returns `a ∘ b` (apply b first, then a).
List<double> _concat(List<double> a, List<double> b) {
  final out = List<double>.filled(20, 0);
  for (var r = 0; r < 4; r++) {
    for (var c = 0; c < 5; c++) {
      var v = c == 4 ? a[r * 5 + 4] : 0.0;
      for (var k = 0; k < 4; k++) {
        v += a[r * 5 + k] * b[k * 5 + c];
      }
      out[r * 5 + c] = v;
    }
  }
  return out;
}
