import 'dart:math' as math;
import 'dart:typed_data';

import '../mask/alpha_mask.dart' show boxBlur3;
import '../mask/distance.dart';
import '../model/style.dart';
import '../render/canvas.dart';

/// Applies a [StickerStyle] (outlines, shadows, glows) to composed content.
///
/// All effects are derived from the content's alpha silhouette via exact
/// Euclidean distance transforms, so outlines hug the real shape of the
/// sticker — not its bounding box.
///
/// Paint order (bottom → top):
///   drop shadows / outer glows → outer outlines (outermost first) →
///   content → inner outlines → inner shadows / inner glows.
PremulCanvas applyStickerStyle(PremulCanvas content, StickerStyle style) {
  final w = content.width, h = content.height;
  final out = PremulCanvas(w, h)..composite(content);
  final contentAlpha = content.alpha();

  // ---- Outer outlines ----------------------------------------------------
  final outer = style.outlines
      .where((o) => o.enabled && o.placement == OutlinePlacement.outer && o.width > 0)
      .toList();
  if (outer.isNotEmpty) {
    final dist = distanceTransform(w, h, (i) => contentAlpha[i] >= 0.5);
    // Cumulative reach for each ring; paint from the innermost outward
    // *behind* existing pixels, which is equivalent to outermost-first.
    var reach = 0.0;
    for (final o in outer) {
      reach += o.width;
      final cov = _discCoverage(dist, reach, w, h, o.smoothness);
      out.fillCoverage(cov, _paint(o, w, h), opacity: o.opacity, behind: true);
    }
  }

  // Silhouette including outer outlines, for shadows/glows.
  final fullAlpha = out.alpha();

  // ---- Drop shadows / outer glows (behind everything) ---------------------
  for (final s in style.shadows.where((s) => s.enabled)) {
    if (s.kind != ShadowKind.drop && s.kind != ShadowKind.outerGlow) continue;
    final off = s.kind == ShadowKind.drop ? s.offset : null;
    final cov = _shiftedBlurred(fullAlpha, w, h,
        dx: off?.x ?? 0, dy: off?.y ?? 0, spread: s.spread, blur: s.blur);
    final argb = s.color.argb32;
    out.fillCoverage(cov, (_) => argb, opacity: s.opacity, behind: true);
  }

  // ---- Inner outlines (on top, clipped to content) -----------------------
  final inner = style.outlines
      .where((o) => o.enabled && o.placement == OutlinePlacement.inner && o.width > 0)
      .toList();
  if (inner.isNotEmpty) {
    final dIn = distanceToTransparentF(contentAlpha, w, h);
    var start = 0.0;
    for (final o in inner) {
      final end = start + o.width;
      final cov = Float32List(w * h);
      for (var i = 0; i < cov.length; i++) {
        final d = dIn[i];
        final c = (end + 0.5 - d).clamp(0.0, 1.0) *
            (d - start + 0.5).clamp(0.0, 1.0);
        cov[i] = c * contentAlpha[i];
      }
      out.fillCoverage(cov, _paint(o, w, h), opacity: o.opacity);
      start = end;
    }
  }

  // ---- Inner shadows / inner glows ----------------------------------------
  for (final s in style.shadows.where((s) => s.enabled)) {
    if (s.kind != ShadowKind.inner && s.kind != ShadowKind.innerGlow) continue;
    final inv = Float32List(w * h);
    for (var i = 0; i < inv.length; i++) {
      inv[i] = 1 - contentAlpha[i];
    }
    final off = s.kind == ShadowKind.inner ? s.offset : null;
    final cov = _shiftedBlurred(inv, w, h,
        dx: off?.x ?? 0,
        dy: off?.y ?? 0,
        spread: s.spread,
        blur: s.blur,
        outsideValue: 1);
    for (var i = 0; i < cov.length; i++) {
      cov[i] *= contentAlpha[i];
    }
    final argb = s.color.argb32;
    out.fillCoverage(cov, (_) => argb, opacity: s.opacity);
  }
  return out;
}

/// Coverage of "within [radius] of the silhouette", anti-aliased, with
/// optional corner rounding via blur + re-threshold.
Float32List _discCoverage(
    Float32List dist, double radius, int w, int h, double smoothness) {
  final cov = Float32List(w * h);
  for (var i = 0; i < cov.length; i++) {
    cov[i] = (radius + 0.5 - dist[i]).clamp(0.0, 1.0);
  }
  final s = smoothness.clamp(0.0, 1.0);
  if (s > 0.01) {
    // Blur, then re-sharpen around 0.5 with a smoothstep: concave corners
    // fill in and sharp convex corners round off.
    boxBlur3(cov, w, h, math.max(1.0, radius * s));
    for (var i = 0; i < cov.length; i++) {
      final t = ((cov[i] - 0.35) / 0.3).clamp(0.0, 1.0);
      cov[i] = t * t * (3 - 2 * t);
    }
  }
  return cov;
}

int Function(int) _paint(OutlineSpec o, int w, int h) {
  final g = o.gradient;
  if (g == null) {
    final argb = o.color.argb32;
    return (_) => argb;
  }
  final cs = math.cos(g.angle), sn = math.sin(g.angle);
  // Project canvas onto the gradient axis, normalised to 0..1.
  final half = (w.abs() * cs.abs() + h.abs() * sn.abs()) / 2;
  final lut = List<int>.generate(256, (i) => g.sample(i / 255).argb32);
  return (i) {
    final x = i % w - w / 2, y = i ~/ w - h / 2;
    final t = ((x * cs + y * sn) / (2 * half) + 0.5).clamp(0.0, 1.0);
    return lut[(t * 255).round()];
  };
}

Float32List _shiftedBlurred(Float32List alpha, int w, int h,
    {double dx = 0,
    double dy = 0,
    double spread = 0,
    double blur = 0,
    double outsideValue = 0}) {
  var a = alpha;
  if (spread != 0) {
    final dist = spread > 0
        ? distanceTransform(w, h, (i) => alpha[i] >= 0.5)
        : distanceToTransparentF(alpha, w, h);
    a = Float32List(w * h);
    for (var i = 0; i < a.length; i++) {
      a[i] = spread > 0
          ? math.max(alpha[i], (spread + 0.5 - dist[i]).clamp(0.0, 1.0))
          : math.min(alpha[i], (dist[i] + spread - 0.5).clamp(0.0, 1.0));
    }
  }
  final out = Float32List(w * h);
  final ix = dx.round(), iy = dy.round();
  for (var y = 0; y < h; y++) {
    final sy = y - iy;
    for (var x = 0; x < w; x++) {
      final sx = x - ix;
      out[y * w + x] = (sx < 0 || sy < 0 || sx >= w || sy >= h)
          ? outsideValue
          : a[sy * w + sx];
    }
  }
  if (blur > 0) boxBlur3(out, w, h, blur);
  return out;
}

/// Distance to nearest pixel with alpha < 0.5 (borders count as outside).
Float32List distanceToTransparentF(Float32List alpha, int w, int h) {
  final bytes = Uint8List(w * h);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = (alpha[i] * 255).round().clamp(0, 255);
  }
  return distanceToTransparent(bytes, w, h);
}
