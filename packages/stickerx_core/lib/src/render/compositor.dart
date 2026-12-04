import 'dart:math' as math;
import 'dart:typed_data';

import '../effects/adjustments.dart';
import '../effects/silhouette_effects.dart';
import '../geometry/affine.dart';
import '../imaging/raster.dart';
import '../mask/alpha_mask.dart';
import '../model/document.dart';
import '../model/layers.dart';
import '../model/style.dart';
import 'canvas.dart';

/// Supplies the pixel data a document references.
///
/// Image layers resolve their working raster and mask by id. Vector layers
/// (text, shapes, drawings) are rasterized by the host UI toolkit — which
/// owns font shaping — and passed in already rendered at layer-local size
/// (see [VectorRaster]).
abstract interface class RenderInputs {
  Raster? assetRaster(String assetId);
  AlphaMask? mask(String maskId);
  VectorRaster? vectorRaster(String layerId);
}

/// A rasterized vector layer. [pixelRatio] is how many raster pixels map to
/// one layer-local unit (so hi-res rasterization stays sharp).
class VectorRaster {
  VectorRaster(this.raster, {this.pixelRatio = 1, this.originX = 0, this.originY = 0});
  final Raster raster;
  final double pixelRatio;

  /// Layer-local coordinate of the raster's top-left (content may extend
  /// beyond the nominal box, e.g. text outlines and shadows).
  final double originX;
  final double originY;
}

/// Simple in-memory [RenderInputs].
class MapRenderInputs implements RenderInputs {
  MapRenderInputs({
    Map<String, Raster>? assets,
    Map<String, AlphaMask>? masks,
    Map<String, VectorRaster>? vectors,
  })  : assets = assets ?? {},
        masks = masks ?? {},
        vectors = vectors ?? {};

  final Map<String, Raster> assets;
  final Map<String, AlphaMask> masks;
  final Map<String, VectorRaster> vectors;

  @override
  Raster? assetRaster(String id) => assets[id];
  @override
  AlphaMask? mask(String id) => masks[id];
  @override
  VectorRaster? vectorRaster(String id) => vectors[id];
}

class RenderOptions {
  const RenderOptions({this.size, this.applyStyle = true, this.includeBackground = true});

  /// Output edge in pixels; defaults to the document canvas size.
  final int? size;
  final bool applyStyle;
  final bool includeBackground;
}

/// Renders a [StickerDocument] to a raster. Pure, deterministic, isolate-safe.
///
/// This is the single source of truth for what a sticker looks like: the
/// editor preview, thumbnails and every export target use it.
class StickerRenderer {
  const StickerRenderer();

  Raster render(StickerDocument doc, RenderInputs inputs,
      [RenderOptions options = const RenderOptions()]) {
    final size = options.size ?? doc.canvasSize;
    final k = size / doc.canvasSize;
    final content = PremulCanvas(size, size);
    final toOutput = Affine.scale(k);

    for (final layer in doc.layers) {
      if (!layer.visible || layer.opacity <= 0) continue;
      switch (layer) {
        case ImageLayer():
          final r = prepareImageLayer(layer, inputs);
          if (r == null) continue;
          final m = toOutput.multiply(
              layer.transform.matrixFor(r.width.toDouble(), r.height.toDouble()));
          content.drawRaster(r, m, opacity: layer.opacity);
        case TextLayer() || ShapeLayer() || DrawingLayer():
          final v = inputs.vectorRaster(layer.id);
          if (v == null) continue;
          final (w, h) = vectorBoxSize(layer);
          final m = toOutput
              .multiply(layer.transform.matrixFor(w, h))
              .multiply(Affine.translation(v.originX, v.originY))
              .multiply(Affine.scale(1 / v.pixelRatio));
          content.drawRaster(v.raster, m, opacity: layer.opacity);
      }
    }

    var styled = content;
    if (options.applyStyle) {
      styled = applyStickerStyle(content, _scaledStyle(doc, k));
    }
    if (options.includeBackground && doc.background.kind != BackgroundKind.transparent) {
      final bg = _background(doc, size, k);
      bg.composite(styled);
      styled = bg;
    }
    return styled.toRaster();
  }

  /// Nominal layer-local box of a vector layer (its transform pivots on the
  /// box centre).
  static (double, double) vectorBoxSize(Layer l) => switch (l) {
        ShapeLayer() => (l.width, l.height),
        DrawingLayer() => (l.width, l.height),
        TextLayer() => (l.style.fontSize * 4, l.style.fontSize * 1.5),
        ImageLayer() => (l.sourceWidth.toDouble(), l.sourceHeight.toDouble()),
      };

  /// Crop + crop shape + mask + adjustments → layer raster in local px.
  Raster? prepareImageLayer(ImageLayer layer, RenderInputs inputs) {
    final src = inputs.assetRaster(layer.assetId);
    if (src == null) return null;
    var r = src;
    if (layer.maskId != null) {
      final m = inputs.mask(layer.maskId!);
      if (m != null && m.width == r.width && m.height == r.height) {
        r = m.applyTo(r);
      }
    }
    if (layer.crop != null) r = r.cropRect(layer.crop!);
    if (layer.cropShape != CropShape.rectangle) {
      r = _shapeClip(r, layer.cropShape, layer.cornerRadius);
    }
    return applyAdjustments(r, layer.adjustments);
  }

  Raster _shapeClip(Raster r, CropShape shape, double radius) {
    final out = r.clone();
    final w = r.width, h = r.height;
    final cx = w / 2, cy = h / 2;
    final rad = shape == CropShape.circle
        ? math.min(w, h) / 2
        : radius.clamp(0, math.min(w, h) / 2).toDouble();
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        double cov;
        final px = x + 0.5, py = y + 0.5;
        if (shape == CropShape.circle) {
          final d = math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy));
          cov = (rad - d + 0.5).clamp(0.0, 1.0);
        } else {
          // Rounded rectangle signed distance.
          final qx = (px - cx).abs() - (w / 2 - rad);
          final qy = (py - cy).abs() - (h / 2 - rad);
          final ox = math.max(qx, 0.0), oy = math.max(qy, 0.0);
          final d = math.sqrt(ox * ox + oy * oy) + math.min(math.max(qx, qy), 0.0) - rad;
          cov = (0.5 - d).clamp(0.0, 1.0);
        }
        if (cov >= 1) continue;
        final i = (y * w + x) * 4 + 3;
        out.pixels[i] = (out.pixels[i] * cov).round();
      }
    }
    return out;
  }

  StickerStyle _scaledStyle(StickerDocument doc, double k) {
    if (k == 1) return doc.style;
    return doc.style.copyWith(
      outlines: [for (final o in doc.style.outlines) o.copyWith(width: o.width * k)],
      shadows: [
        for (final s in doc.style.shadows)
          s.copyWith(blur: s.blur * k, spread: s.spread * k, offset: s.offset * k)
      ],
    );
  }

  PremulCanvas _background(StickerDocument doc, int size, double k) {
    final bg = doc.background;
    final cov = Float32List(size * size);
    final rad = bg.cornerRadius * k;
    final half = size / 2;
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        final qx = (x + 0.5 - half).abs() - (half - rad);
        final qy = (y + 0.5 - half).abs() - (half - rad);
        final ox = math.max(qx, 0.0), oy = math.max(qy, 0.0);
        final d = math.sqrt(ox * ox + oy * oy) + math.min(math.max(qx, qy), 0.0) - rad;
        cov[y * size + x] = (0.5 - d).clamp(0.0, 1.0);
      }
    }
    final c = PremulCanvas(size, size);
    final g = bg.gradient;
    if (bg.kind == BackgroundKind.gradient && g != null) {
      final cs = math.cos(g.angle), sn = math.sin(g.angle);
      c.fillCoverage(cov, (i) {
        final x = i % size - half, y = i ~/ size - half;
        return g.sample((x * cs + y * sn) / size + 0.5).argb32;
      });
    } else {
      final argb = bg.color.argb32;
      c.fillCoverage(cov, (_) => argb);
    }
    return c;
  }
}

/// Auto-fit helper: computes a transform that centres [contentW]×[contentH]
/// inside the canvas, leaving [margin] plus room for outlines.
LayerTransform fitTransform(StickerDocument doc, double contentW, double contentH,
    {double? margin}) {
  final m = (margin ?? doc.safeMargin) + doc.style.outerReach;
  final avail = doc.canvasSize - 2 * m;
  final s = math.min(avail / contentW, avail / contentH);
  final c = doc.canvasSize / 2;
  return LayerTransform(position: Vec2(c, c), scale: s);
}
