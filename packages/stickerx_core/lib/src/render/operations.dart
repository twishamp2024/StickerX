import 'dart:math' as math;

import '../geometry/affine.dart';
import '../imaging/raster.dart';
import '../mask/alpha_mask.dart';
import '../model/document.dart';
import '../model/layers.dart';
import '../model/preset.dart';
import '../model/style.dart';
import 'compositor.dart';

/// High-level sticker operations shared by desktop and mobile.
abstract final class StickerOps {
  /// New sticker from an imported asset: one image layer, fitted inside the
  /// safe area with room for the outline.
  static StickerDocument fromAsset({
    required String assetId,
    required int width,
    required int height,
    String name = 'Sticker',
    StickerStyle style = StickerStyle.classic,
  }) {
    var doc = StickerDocument.create(name: name).copyWith(style: style);
    final layer = ImageLayer(
      id: Ids.next(),
      name: 'Photo',
      assetId: assetId,
      sourceWidth: width,
      sourceHeight: height,
    );
    doc = doc.addLayer(layer.copyWith(
        transform: fitTransform(doc, width.toDouble(), height.toDouble())));
    return doc;
  }

  /// Auto-crop / whitespace removal: crops an image layer to the bounds of
  /// its visible (masked) pixels plus [padding], then re-fits it.
  static StickerDocument autoCrop(
      StickerDocument doc, String layerId, Raster source, AlphaMask? mask,
      {int padding = 2, int alphaThreshold = 10}) {
    final layer = doc.layerById(layerId);
    if (layer is! ImageLayer) return doc;
    final visible = mask == null ? source : mask.applyTo(source);
    final b = visible.opaqueBounds(threshold: alphaThreshold);
    if (b == null) return doc;
    final l = math.max(0, b.left - padding), t = math.max(0, b.top - padding);
    final r = math.min(source.width, b.right + 1 + padding);
    final btm = math.min(source.height, b.bottom + 1 + padding);
    final crop = Rect2(l.toDouble(), t.toDouble(), (r - l).toDouble(), (btm - t).toDouble());
    final fitted = fitTransform(doc, crop.width, crop.height);
    return doc.replaceLayer(layer.copyWith(
      crop: crop,
      transform: fitted.copyWith(
          rotation: layer.transform.rotation,
          flipX: layer.transform.flipX,
          flipY: layer.transform.flipY),
    ));
  }

  /// Centres a layer on the canvas.
  static StickerDocument centerLayer(StickerDocument doc, String layerId) {
    final l = doc.layerById(layerId);
    if (l == null) return doc;
    final c = doc.canvasSize / 2;
    return doc.replaceLayer(
        l.copyBase(transform: l.transform.copyWith(position: Vec2(c, c))));
  }

  /// Square / circle / aspect crop of an image layer around its centre.
  static StickerDocument aspectCrop(StickerDocument doc, String layerId,
      {required double aspect, CropShape shape = CropShape.rectangle}) {
    final l = doc.layerById(layerId);
    if (l is! ImageLayer) return doc;
    final cur = l.effectiveCrop;
    var w = cur.width, h = cur.height;
    if (w / h > aspect) {
      w = h * aspect;
    } else {
      h = w / aspect;
    }
    final crop = Rect2(cur.center.x - w / 2, cur.center.y - h / 2, w, h);
    return doc.replaceLayer(l.copyWith(crop: crop, cropShape: shape));
  }

  /// One variation per preset, e.g. "Classic", "Neon", "Retro".
  static List<StickerDocument> variations(
      StickerDocument doc, List<StylePreset> presets) {
    return [
      for (final p in presets)
        p.applyTo(doc).copyWith(
            id: Ids.next(),
            name: '${doc.name} · ${p.name}',
            createdAt: DateTime.now().toUtc())
    ];
  }

  /// Duplicates a sticker document with new ids.
  static StickerDocument duplicate(StickerDocument doc) {
    final now = DateTime.now().toUtc();
    return doc.copyWith(
      id: Ids.next(),
      name: '${doc.name} copy',
      createdAt: now,
      updatedAt: now,
      favorite: false,
      layers: [for (final l in doc.layers) l.copyBase(id: Ids.next())],
    );
  }

  /// Collage: arranges several image assets on one sticker in a grid.
  static StickerDocument collage(
      List<({String assetId, int width, int height})> images,
      {String name = 'Collage',
      StickerStyle style = StickerStyle.classic}) {
    var doc = StickerDocument.create(name: name).copyWith(style: style);
    if (images.isEmpty) return doc;
    final cols = math.sqrt(images.length).ceil();
    final rows = (images.length / cols).ceil();
    final margin = doc.safeMargin + style.outerReach;
    final cellW = (doc.canvasSize - 2 * margin) / cols;
    final cellH = (doc.canvasSize - 2 * margin) / rows;
    for (final (i, im) in images.indexed) {
      final cx = margin + cellW * (i % cols + 0.5);
      final cy = margin + cellH * (i ~/ cols + 0.5);
      final s = math.min(cellW * 0.92 / im.width, cellH * 0.92 / im.height);
      doc = doc.addLayer(ImageLayer(
        id: Ids.next(),
        name: 'Photo ${i + 1}',
        assetId: im.assetId,
        sourceWidth: im.width,
        sourceHeight: im.height,
        transform: LayerTransform(position: Vec2(cx, cy), scale: s),
      ));
    }
    return doc;
  }
}
