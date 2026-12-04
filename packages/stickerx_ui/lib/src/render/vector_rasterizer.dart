import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:stickerx_core/stickerx_core.dart';

/// Rasterizes vector layers (text, shapes, drawings) with Flutter's text and
/// path engine, producing [VectorRaster]s for StickerX Core's compositor.
///
/// Text is shaped by the platform engine (HarfBuzz/SkParagraph), so complex
/// scripts, RTL and colour emoji render correctly and identically wherever
/// the same fonts are present.
class VectorLayerRasterizer {
  VectorLayerRasterizer({this.pixelRatio = 2});

  /// Supersampling factor: rasterize at 2× the 512 canvas for sharp edges.
  final double pixelRatio;

  final _cache = <String, VectorRaster>{};

  /// Cache key: any change to the layer's visual JSON invalidates it.
  /// Transform/opacity are excluded (applied by the compositor).
  static String keyFor(Layer l) {
    final j = Map<String, Object?>.from(l.toJson())
      ..remove('transform')
      ..remove('opacity')
      ..remove('visible')
      ..remove('locked')
      ..remove('name');
    return jsonEncode(j);
  }

  Future<VectorRaster?> rasterize(Layer layer) async {
    if (!layer.isVector) return null;
    final key = keyFor(layer);
    final hit = _cache[key];
    if (hit != null) return hit;
    final r = switch (layer) {
      TextLayer() => await _text(layer),
      ShapeLayer() => await _shape(layer),
      DrawingLayer() => await _drawing(layer),
      ImageLayer() => null,
    };
    if (r != null) {
      if (_cache.length > 64) _cache.remove(_cache.keys.first);
      _cache[key] = r;
    }
    return r;
  }

  Future<Raster> _toRaster(ui.Picture pic, int w, int h) async {
    final img = await pic.toImage(math.max(1, w), math.max(1, h));
    final data = await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    img.dispose();
    pic.dispose();
    return Raster(math.max(1, w), math.max(1, h), data!.buffer.asUint8List());
  }

  // ------------------------------------------------------------------ text

  Future<VectorRaster> _text(TextLayer l) async {
    final s = l.style;
    final pad = s.strokeWidth + (s.shadow?.blur ?? 0) * 2 +
        (s.shadow?.offset.length ?? 0) + s.backgroundPadding + 4;
    final layout = _TextLayout(l.text.isEmpty ? ' ' : l.text, s);
    final contentW = layout.width, contentH = layout.height;
    final w = (contentW + pad * 2), h = (contentH + pad * 2);
    final (boxW, boxH) = StickerRenderer.vectorBoxSize(l);

    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec)..scale(pixelRatio);
    canvas.translate(pad, pad);
    if (s.backgroundKind != TextBackgroundKind.none) {
      final bgRect = Rect.fromLTWH(-s.backgroundPadding, -s.backgroundPadding * 0.6,
          contentW + s.backgroundPadding * 2, contentH + s.backgroundPadding * 1.2);
      canvas.drawPath(textBackgroundPath(s.backgroundKind, bgRect),
          Paint()..color = _c(s.backgroundColor));
    }
    layout.paint(canvas);
    final r = await _toRaster(rec.endRecording(),
        (w * pixelRatio).ceil(), (h * pixelRatio).ceil());
    // Centre the text on the nominal layer box.
    return VectorRaster(r,
        pixelRatio: pixelRatio,
        originX: boxW / 2 - w / 2,
        originY: boxH / 2 - h / 2);
  }

  // ---------------------------------------------------------------- shapes

  Future<VectorRaster> _shape(ShapeLayer l) async {
    final pad = l.strokeWidth + 2;
    final w = l.width + pad * 2, h = l.height + pad * 2;
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec)..scale(pixelRatio)..translate(pad, pad);
    final rect = Rect.fromLTWH(0, 0, l.width, l.height);
    final path = shapePath(l.shape, rect, cornerRadius: l.cornerRadius, points: l.points);
    final fill = Paint()..isAntiAlias = true;
    if (l.fillGradient != null) {
      final g = l.fillGradient!;
      fill.shader = ui.Gradient.linear(
        rect.center - Offset(math.cos(g.angle), math.sin(g.angle)) * rect.width / 2,
        rect.center + Offset(math.cos(g.angle), math.sin(g.angle)) * rect.width / 2,
        [for (final c in g.colors) _c(c)],
        [for (var i = 0; i < g.colors.length; i++) i / (g.colors.length - 1)],
      );
    } else {
      fill.color = _c(l.fill);
    }
    if (l.strokeWidth > 0) {
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = l.strokeWidth * 2
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..color = _c(l.strokeColor));
    }
    if (l.shape == ShapeKind.line) {
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(2, l.height * 0.25)
            ..strokeCap = StrokeCap.round
            ..color = _c(l.fill));
    } else {
      canvas.drawPath(path, fill);
    }
    final r = await _toRaster(rec.endRecording(), (w * pixelRatio).ceil(), (h * pixelRatio).ceil());
    return VectorRaster(r, pixelRatio: pixelRatio, originX: -pad, originY: -pad);
  }

  // --------------------------------------------------------------- drawing

  Future<VectorRaster> _drawing(DrawingLayer l) async {
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec)..scale(pixelRatio);
    for (final s in l.strokes) {
      final paint = Paint()
        ..color = _c(s.color)
        ..style = PaintingStyle.stroke
        ..strokeWidth = s.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(smoothStrokePath(s.points), paint);
    }
    final r = await _toRaster(rec.endRecording(),
        (l.width * pixelRatio).ceil(), (l.height * pixelRatio).ceil());
    return VectorRaster(r, pixelRatio: pixelRatio);
  }
}

Color _c(Rgba c) => Color.fromARGB(c.a, c.r, c.g, c.b);

/// Builds a Flutter [Path] for a decorative shape inside [r].
Path shapePath(ShapeKind kind, Rect r, {double cornerRadius = 16, int points = 5}) {
  final c = r.center;
  switch (kind) {
    case ShapeKind.rectangle:
      return Path()..addRect(r);
    case ShapeKind.roundedRectangle:
      return Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(cornerRadius)));
    case ShapeKind.ellipse:
      return Path()..addOval(r);
    case ShapeKind.star:
    case ShapeKind.burst:
    case ShapeKind.sparkle:
      final n = kind == ShapeKind.burst ? math.max(8, points * 2) : (kind == ShapeKind.sparkle ? 4 : points);
      final inner = kind == ShapeKind.burst ? 0.78 : (kind == ShapeKind.sparkle ? 0.22 : 0.45);
      final p = Path();
      for (var i = 0; i < n * 2; i++) {
        final ang = -math.pi / 2 + i * math.pi / n;
        final rad = i.isEven ? 1.0 : inner;
        final pt = Offset(c.dx + math.cos(ang) * r.width / 2 * rad,
            c.dy + math.sin(ang) * r.height / 2 * rad);
        if (i == 0) {
          p.moveTo(pt.dx, pt.dy);
        } else if (kind == ShapeKind.sparkle) {
          p.quadraticBezierTo(c.dx, c.dy, pt.dx, pt.dy);
        } else {
          p.lineTo(pt.dx, pt.dy);
        }
      }
      if (kind == ShapeKind.sparkle) p.quadraticBezierTo(c.dx, c.dy, c.dx, r.top);
      return p..close();
    case ShapeKind.heart:
      final w = r.width, h = r.height;
      return Path()
        ..moveTo(r.left + w / 2, r.top + h * 0.95)
        ..cubicTo(r.left - w * 0.15, r.top + h * 0.45, r.left + w * 0.1, r.top - h * 0.12,
            r.left + w / 2, r.top + h * 0.25)
        ..cubicTo(r.left + w * 0.9, r.top - h * 0.12, r.left + w * 1.15, r.top + h * 0.45,
            r.left + w / 2, r.top + h * 0.95)
        ..close();
    case ShapeKind.arrow:
      final w = r.width, h = r.height;
      return Path()
        ..moveTo(r.left, r.top + h * 0.35)
        ..lineTo(r.left + w * 0.6, r.top + h * 0.35)
        ..lineTo(r.left + w * 0.6, r.top)
        ..lineTo(r.right, r.top + h / 2)
        ..lineTo(r.left + w * 0.6, r.bottom)
        ..lineTo(r.left + w * 0.6, r.top + h * 0.65)
        ..lineTo(r.left, r.top + h * 0.65)
        ..close();
    case ShapeKind.speechBubble:
      return textBackgroundPath(TextBackgroundKind.speechBubble,
          Rect.fromLTRB(r.left, r.top, r.right, r.bottom - r.height * 0.18));
    case ShapeKind.thoughtBubble:
      final body = Rect.fromLTRB(r.left, r.top, r.right, r.bottom - r.height * 0.25);
      return Path()
        ..addOval(body)
        ..addOval(Rect.fromCircle(
            center: Offset(r.left + r.width * 0.28, r.bottom - r.height * 0.17), radius: r.height * 0.07))
        ..addOval(Rect.fromCircle(
            center: Offset(r.left + r.width * 0.18, r.bottom - r.height * 0.05), radius: r.height * 0.045));
    case ShapeKind.line:
      return Path()
        ..moveTo(r.left, c.dy)
        ..lineTo(r.right, c.dy);
  }
}

/// Background shapes for text (box, rounded, pill, speech bubble).
Path textBackgroundPath(TextBackgroundKind kind, Rect r) {
  switch (kind) {
    case TextBackgroundKind.none:
      return Path();
    case TextBackgroundKind.box:
      return Path()..addRect(r);
    case TextBackgroundKind.rounded:
      return Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(r.shortestSide * 0.25)));
    case TextBackgroundKind.pill:
      return Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(r.shortestSide / 2)));
    case TextBackgroundKind.speechBubble:
      final rr = RRect.fromRectAndRadius(r, Radius.circular(r.shortestSide * 0.35));
      final tail = Path()
        ..moveTo(r.left + r.width * 0.22, r.bottom - 2)
        ..lineTo(r.left + r.width * 0.14, r.bottom + r.height * 0.32)
        ..lineTo(r.left + r.width * 0.38, r.bottom - 2)
        ..close();
      return Path.combine(PathOperation.union, Path()..addRRect(rr), tail);
  }
}

/// Catmull-Rom-ish smoothing via quadratic midpoints.
Path smoothStrokePath(List<Vec2> pts) {
  final p = Path();
  if (pts.isEmpty) return p;
  p.moveTo(pts.first.x, pts.first.y);
  if (pts.length == 1) {
    p.lineTo(pts.first.x + 0.01, pts.first.y);
    return p;
  }
  for (var i = 1; i < pts.length - 1; i++) {
    final mid = Offset((pts[i].x + pts[i + 1].x) / 2, (pts[i].y + pts[i + 1].y) / 2);
    p.quadraticBezierTo(pts[i].x, pts[i].y, mid.dx, mid.dy);
  }
  p.lineTo(pts.last.x, pts.last.y);
  return p;
}

/// Lays out straight or arc-curved text with stroke, fill and shadow.
class _TextLayout {
  _TextLayout(this.text, this.s) {
    _fill = _painter(_style(fill: true));
    _stroke = s.strokeWidth > 0 ? _painter(_style(fill: false)) : null;
    if (s.curve.abs() >= 1) _layoutCurve();
  }

  final String text;
  final TextStyleSpec s;
  late final TextPainter _fill;
  TextPainter? _stroke;
  List<({TextPainter fill, TextPainter? stroke, Offset pos, double angle})>? _glyphs;
  double _curvedW = 0, _curvedH = 0;

  TextStyle _style({required bool fill}) => TextStyle(
        fontFamily: s.fontFamily,
        fontSize: s.fontSize,
        fontWeight: s.bold ? FontWeight.w800 : FontWeight.w400,
        fontStyle: s.italic ? FontStyle.italic : FontStyle.normal,
        decoration: s.underline ? TextDecoration.underline : null,
        decorationColor: _c(s.color),
        letterSpacing: s.letterSpacing,
        height: s.lineHeight,
        shadows: fill && s.shadow != null && s.strokeWidth <= 0
            ? [_shadow(s.shadow!)]
            : null,
        foreground: fill
            ? (Paint()..color = _c(s.color))
            : (Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = s.strokeWidth * 2
              ..strokeJoin = StrokeJoin.round
              ..color = _c(s.strokeColor)),
      );

  Shadow _shadow(ShadowSpec sh) => Shadow(
        color: _c(sh.color).withValues(alpha: sh.opacity),
        offset: Offset(sh.offset.x, sh.offset.y),
        blurRadius: sh.blur,
      );

  TextPainter _painter(TextStyle style, [String? t]) => TextPainter(
        text: TextSpan(text: t ?? text, style: style),
        textAlign: switch (s.align) {
          TextAlign2.left => TextAlign.left,
          TextAlign2.center => TextAlign.center,
          TextAlign2.right => TextAlign.right,
        },
        textDirection: TextDirection.ltr,
      )..layout();

  double get width => _glyphs == null ? _fill.width : _curvedW;
  double get height => _glyphs == null ? _fill.height : _curvedH;

  /// Places each grapheme along a circular arc whose angle is [s.curve].
  void _layoutCurve() {
    final chars = text.characters.toList();
    final fills = [for (final ch in chars) _painter(_style(fill: true), ch)];
    final strokes = s.strokeWidth > 0
        ? [for (final ch in chars) _painter(_style(fill: false), ch)]
        : null;
    final total = fills.fold(0.0, (a, p) => a + p.width);
    final angle = s.curve.clamp(-359.0, 359.0) * math.pi / 180;
    final radius = total / angle.abs();
    final sign = angle > 0 ? 1 : -1;
    final lineH = fills.isEmpty ? s.fontSize : fills.first.height;
    var pos = -total / 2;
    final glyphs = <({TextPainter fill, TextPainter? stroke, Offset pos, double angle})>[];
    double minX = 1e9, minY = 1e9, maxX = -1e9, maxY = -1e9;
    for (var i = 0; i < fills.length; i++) {
      final mid = pos + fills[i].width / 2;
      final a = mid / radius; // angle from the top of the circle
      // Circle centre below (smile) or above (frown) the baseline.
      final x = math.sin(a) * radius;
      // Smile (sign > 0): ends rise and glyphs tilt counter-clockwise.
      final y = -sign * (radius - math.cos(a) * radius);
      glyphs.add((fill: fills[i], stroke: strokes?[i], pos: Offset(x, y), angle: -a * sign));
      minX = math.min(minX, x - lineH);
      maxX = math.max(maxX, x + lineH);
      minY = math.min(minY, y - lineH);
      maxY = math.max(maxY, y + lineH);
      pos += fills[i].width;
    }
    _curvedW = maxX - minX;
    _curvedH = maxY - minY;
    _glyphs = [
      for (final g in glyphs)
        (fill: g.fill, stroke: g.stroke, pos: g.pos - Offset(minX, minY), angle: g.angle)
    ];
  }

  void paint(Canvas canvas) {
    if (_glyphs == null) {
      if (s.shadow != null && s.strokeWidth > 0) {
        final sh = s.shadow!;
        canvas.saveLayer(null, Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sh.blur / 2, sigmaY: sh.blur / 2));
        canvas.translate(sh.offset.x, sh.offset.y);
        _painter(_style(fill: false).copyWith(foreground: Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s.strokeWidth * 2
          ..strokeJoin = StrokeJoin.round
          ..color = _c(sh.color).withValues(alpha: sh.opacity))).paint(canvas, Offset.zero);
        canvas.restore();
      }
      _stroke?.paint(canvas, Offset.zero);
      _fill.paint(canvas, Offset.zero);
      return;
    }
    for (final pass in [true, false]) {
      for (final g in _glyphs!) {
        final p = pass ? g.stroke : g.fill;
        if (p == null) continue;
        canvas.save();
        canvas.translate(g.pos.dx, g.pos.dy);
        canvas.rotate(g.angle);
        p.paint(canvas, Offset(-p.width / 2, -p.height / 2));
        canvas.restore();
      }
    }
  }
}

/// Helper so apps can pre-rasterize all vector layers of a document.
Future<Map<String, VectorRaster>> rasterizeVectorLayers(
    VectorLayerRasterizer r, StickerDocument doc) async {
  final out = <String, VectorRaster>{};
  for (final l in doc.layers) {
    if (!l.isVector || !l.visible) continue;
    final v = await r.rasterize(l);
    if (v != null) out[l.id] = v;
  }
  return out;
}
