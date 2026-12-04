import 'package:meta/meta.dart';

import '../geometry/affine.dart';
import 'color.dart';
import 'style.dart';

/// Base class of every layer in a sticker document.
///
/// Layers are immutable; edits produce new instances via `copyWith` so the
/// document history can hold cheap structural snapshots.
@immutable
sealed class Layer {
  const Layer({
    required this.id,
    required this.name,
    this.visible = true,
    this.locked = false,
    this.opacity = 1,
    this.transform = const LayerTransform(),
  });

  final String id;
  final String name;
  final bool visible;
  final bool locked;

  /// 0..1
  final double opacity;
  final LayerTransform transform;

  String get kind;

  /// Whether this layer is rendered by the host's vector rasterizer
  /// (text, shapes, drawings) rather than by the core image pipeline.
  bool get isVector;

  Layer copyBase({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    LayerTransform? transform,
  });

  Map<String, Object?> baseJson() => {
        'kind': kind,
        'id': id,
        'name': name,
        'visible': visible,
        'locked': locked,
        'opacity': opacity,
        'transform': transform.toJson(),
      };

  Map<String, Object?> toJson();

  static Layer fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    return switch (m['kind']) {
      ImageLayer.kindId => ImageLayer.fromJson(m),
      TextLayer.kindId => TextLayer.fromJson(m),
      ShapeLayer.kindId => ShapeLayer.fromJson(m),
      DrawingLayer.kindId => DrawingLayer.fromJson(m),
      final k => throw FormatException('Unknown layer kind: $k'),
    };
  }
}

typedef _Base = ({
  String id,
  String name,
  bool visible,
  bool locked,
  double opacity,
  LayerTransform transform,
});

_Base _readBase(Map<String, Object?> m) => (
      id: m['id'] as String,
      name: m['name'] as String,
      visible: m['visible'] as bool? ?? true,
      locked: m['locked'] as bool? ?? false,
      opacity: (m['opacity'] as num?)?.toDouble() ?? 1,
      transform: m['transform'] == null
          ? const LayerTransform()
          : LayerTransform.fromJson(m['transform']),
    );

enum CropShape { rectangle, roundedRectangle, circle }

/// A raster layer backed by an imported source asset.
///
/// The asset is never modified. Cropping, the background-removal [maskId],
/// and [adjustments] are applied non-destructively at render time.
@immutable
class ImageLayer extends Layer {
  const ImageLayer({
    required super.id,
    required super.name,
    required this.assetId,
    required this.sourceWidth,
    required this.sourceHeight,
    this.crop,
    this.cropShape = CropShape.rectangle,
    this.cornerRadius = 0,
    this.maskId,
    this.adjustments = Adjustments.neutral,
    super.visible,
    super.locked,
    super.opacity,
    super.transform,
  });

  static const kindId = 'image';

  /// Id of the working (proxy) raster in the asset store.
  final String assetId;
  final int sourceWidth;
  final int sourceHeight;

  /// Crop rectangle in working-raster pixels; null = whole image.
  final Rect2? crop;
  final CropShape cropShape;

  /// Corner radius for [CropShape.roundedRectangle], in source px.
  final double cornerRadius;

  /// Id of an alpha mask (same size as the working raster), or null.
  final String? maskId;
  final Adjustments adjustments;

  @override
  String get kind => kindId;
  @override
  bool get isVector => false;

  Rect2 get effectiveCrop =>
      crop ?? Rect2(0, 0, sourceWidth.toDouble(), sourceHeight.toDouble());

  ImageLayer copyWith({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    LayerTransform? transform,
    String? assetId,
    int? sourceWidth,
    int? sourceHeight,
    Rect2? crop,
    bool clearCrop = false,
    CropShape? cropShape,
    double? cornerRadius,
    String? maskId,
    bool clearMask = false,
    Adjustments? adjustments,
  }) =>
      ImageLayer(
        id: id ?? this.id,
        name: name ?? this.name,
        visible: visible ?? this.visible,
        locked: locked ?? this.locked,
        opacity: opacity ?? this.opacity,
        transform: transform ?? this.transform,
        assetId: assetId ?? this.assetId,
        sourceWidth: sourceWidth ?? this.sourceWidth,
        sourceHeight: sourceHeight ?? this.sourceHeight,
        crop: clearCrop ? null : (crop ?? this.crop),
        cropShape: cropShape ?? this.cropShape,
        cornerRadius: cornerRadius ?? this.cornerRadius,
        maskId: clearMask ? null : (maskId ?? this.maskId),
        adjustments: adjustments ?? this.adjustments,
      );

  @override
  ImageLayer copyBase({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    LayerTransform? transform,
  }) =>
      copyWith(
          id: id,
          name: name,
          visible: visible,
          locked: locked,
          opacity: opacity,
          transform: transform);

  @override
  Map<String, Object?> toJson() => {
        ...baseJson(),
        'asset': assetId,
        'sw': sourceWidth,
        'sh': sourceHeight,
        if (crop != null) 'crop': crop!.toJson(),
        'cropShape': cropShape.name,
        if (cornerRadius != 0) 'radius': cornerRadius,
        if (maskId != null) 'mask': maskId,
        if (!adjustments.isNeutral) 'adjust': adjustments.toJson(),
      };

  static ImageLayer fromJson(Map<String, Object?> m) {
    final b = _readBase(m);
    return ImageLayer(
      id: b.id,
      name: b.name,
      visible: b.visible,
      locked: b.locked,
      opacity: b.opacity,
      transform: b.transform,
      assetId: m['asset'] as String,
      sourceWidth: m['sw'] as int,
      sourceHeight: m['sh'] as int,
      crop: m['crop'] == null ? null : Rect2.fromJson(m['crop']),
      cropShape: CropShape.values
          .byName(m['cropShape'] as String? ?? CropShape.rectangle.name),
      cornerRadius: (m['radius'] as num?)?.toDouble() ?? 0,
      maskId: m['mask'] as String?,
      adjustments: Adjustments.fromJson(m['adjust']),
    );
  }
}

enum TextAlign2 { left, center, right }

enum TextBackgroundKind { none, box, rounded, pill, speechBubble }

@immutable
class TextStyleSpec {
  const TextStyleSpec({
    this.fontFamily = 'Inter',
    this.fontSize = 56,
    this.bold = true,
    this.italic = false,
    this.underline = false,
    this.color = Rgba.white,
    this.strokeWidth = 6,
    this.strokeColor = Rgba.black,
    this.shadow,
    this.letterSpacing = 0,
    this.lineHeight = 1.1,
    this.align = TextAlign2.center,
    this.curve = 0,
    this.backgroundKind = TextBackgroundKind.none,
    this.backgroundColor = Rgba.white,
    this.backgroundPadding = 12,
  });

  final String fontFamily;
  final double fontSize;
  final bool bold;
  final bool italic;
  final bool underline;
  final Rgba color;
  final double strokeWidth;
  final Rgba strokeColor;
  final ShadowSpec? shadow;
  final double letterSpacing;

  /// Multiplier of font size.
  final double lineHeight;
  final TextAlign2 align;

  /// Arc bend in degrees: 0 = straight, positive bends up (smile), negative
  /// bends down. ±360 makes a full circle.
  final double curve;
  final TextBackgroundKind backgroundKind;
  final Rgba backgroundColor;
  final double backgroundPadding;

  TextStyleSpec copyWith({
    String? fontFamily,
    double? fontSize,
    bool? bold,
    bool? italic,
    bool? underline,
    Rgba? color,
    double? strokeWidth,
    Rgba? strokeColor,
    ShadowSpec? shadow,
    bool clearShadow = false,
    double? letterSpacing,
    double? lineHeight,
    TextAlign2? align,
    double? curve,
    TextBackgroundKind? backgroundKind,
    Rgba? backgroundColor,
    double? backgroundPadding,
  }) =>
      TextStyleSpec(
        fontFamily: fontFamily ?? this.fontFamily,
        fontSize: fontSize ?? this.fontSize,
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        underline: underline ?? this.underline,
        color: color ?? this.color,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        strokeColor: strokeColor ?? this.strokeColor,
        shadow: clearShadow ? null : (shadow ?? this.shadow),
        letterSpacing: letterSpacing ?? this.letterSpacing,
        lineHeight: lineHeight ?? this.lineHeight,
        align: align ?? this.align,
        curve: curve ?? this.curve,
        backgroundKind: backgroundKind ?? this.backgroundKind,
        backgroundColor: backgroundColor ?? this.backgroundColor,
        backgroundPadding: backgroundPadding ?? this.backgroundPadding,
      );

  Map<String, Object?> toJson() => {
        'font': fontFamily,
        'size': fontSize,
        'bold': bold,
        'italic': italic,
        'underline': underline,
        'color': color.toJson(),
        'strokeWidth': strokeWidth,
        'strokeColor': strokeColor.toJson(),
        if (shadow != null) 'shadow': shadow!.toJson(),
        'letterSpacing': letterSpacing,
        'lineHeight': lineHeight,
        'align': align.name,
        'curve': curve,
        'bg': backgroundKind.name,
        'bgColor': backgroundColor.toJson(),
        'bgPadding': backgroundPadding,
      };

  static TextStyleSpec fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    return TextStyleSpec(
      fontFamily: m['font'] as String,
      fontSize: (m['size'] as num).toDouble(),
      bold: m['bold'] as bool? ?? false,
      italic: m['italic'] as bool? ?? false,
      underline: m['underline'] as bool? ?? false,
      color: Rgba.fromJson(m['color']),
      strokeWidth: (m['strokeWidth'] as num?)?.toDouble() ?? 0,
      strokeColor: Rgba.fromJson(m['strokeColor'] ?? '#000000ff'),
      shadow: m['shadow'] == null ? null : ShadowSpec.fromJson(m['shadow']),
      letterSpacing: (m['letterSpacing'] as num?)?.toDouble() ?? 0,
      lineHeight: (m['lineHeight'] as num?)?.toDouble() ?? 1.1,
      align: TextAlign2.values.byName(m['align'] as String? ?? 'center'),
      curve: (m['curve'] as num?)?.toDouble() ?? 0,
      backgroundKind:
          TextBackgroundKind.values.byName(m['bg'] as String? ?? 'none'),
      backgroundColor: Rgba.fromJson(m['bgColor'] ?? '#ffffffff'),
      backgroundPadding: (m['bgPadding'] as num?)?.toDouble() ?? 12,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TextStyleSpec && _mapEq(other.toJson(), toJson());

  @override
  int get hashCode => Object.hashAll(toJson().values.map((v) => v.toString()));
}

/// A text layer (captions, labels, emoji). Supports any Unicode text; the
/// host rasterizer shapes it with the platform text engine.
@immutable
class TextLayer extends Layer {
  const TextLayer({
    required super.id,
    required super.name,
    required this.text,
    this.style = const TextStyleSpec(),
    super.visible,
    super.locked,
    super.opacity,
    super.transform,
  });

  static const kindId = 'text';

  final String text;
  final TextStyleSpec style;

  @override
  String get kind => kindId;
  @override
  bool get isVector => true;

  TextLayer copyWith({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    LayerTransform? transform,
    String? text,
    TextStyleSpec? style,
  }) =>
      TextLayer(
        id: id ?? this.id,
        name: name ?? this.name,
        visible: visible ?? this.visible,
        locked: locked ?? this.locked,
        opacity: opacity ?? this.opacity,
        transform: transform ?? this.transform,
        text: text ?? this.text,
        style: style ?? this.style,
      );

  @override
  TextLayer copyBase({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    LayerTransform? transform,
  }) =>
      copyWith(
          id: id,
          name: name,
          visible: visible,
          locked: locked,
          opacity: opacity,
          transform: transform);

  @override
  Map<String, Object?> toJson() =>
      {...baseJson(), 'text': text, 'style': style.toJson()};

  static TextLayer fromJson(Map<String, Object?> m) {
    final b = _readBase(m);
    return TextLayer(
      id: b.id,
      name: b.name,
      visible: b.visible,
      locked: b.locked,
      opacity: b.opacity,
      transform: b.transform,
      text: m['text'] as String,
      style: TextStyleSpec.fromJson(m['style']),
    );
  }
}

enum ShapeKind {
  rectangle,
  roundedRectangle,
  ellipse,
  star,
  heart,
  arrow,
  speechBubble,
  thoughtBubble,
  burst,
  sparkle,
  line,
}

/// A decorative vector shape.
@immutable
class ShapeLayer extends Layer {
  const ShapeLayer({
    required super.id,
    required super.name,
    required this.shape,
    this.width = 160,
    this.height = 160,
    this.fill = const Rgba(255, 196, 0),
    this.fillGradient,
    this.strokeColor = Rgba.white,
    this.strokeWidth = 6,
    this.cornerRadius = 24,
    this.points = 5,
    super.visible,
    super.locked,
    super.opacity,
    super.transform,
  });

  static const kindId = 'shape';

  final ShapeKind shape;
  final double width;
  final double height;
  final Rgba fill;
  final GradientSpec? fillGradient;
  final Rgba strokeColor;
  final double strokeWidth;
  final double cornerRadius;

  /// Points for stars/bursts.
  final int points;

  @override
  String get kind => kindId;
  @override
  bool get isVector => true;

  ShapeLayer copyWith({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    LayerTransform? transform,
    ShapeKind? shape,
    double? width,
    double? height,
    Rgba? fill,
    GradientSpec? fillGradient,
    bool clearGradient = false,
    Rgba? strokeColor,
    double? strokeWidth,
    double? cornerRadius,
    int? points,
  }) =>
      ShapeLayer(
        id: id ?? this.id,
        name: name ?? this.name,
        visible: visible ?? this.visible,
        locked: locked ?? this.locked,
        opacity: opacity ?? this.opacity,
        transform: transform ?? this.transform,
        shape: shape ?? this.shape,
        width: width ?? this.width,
        height: height ?? this.height,
        fill: fill ?? this.fill,
        fillGradient: clearGradient ? null : (fillGradient ?? this.fillGradient),
        strokeColor: strokeColor ?? this.strokeColor,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        cornerRadius: cornerRadius ?? this.cornerRadius,
        points: points ?? this.points,
      );

  @override
  ShapeLayer copyBase({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    LayerTransform? transform,
  }) =>
      copyWith(
          id: id,
          name: name,
          visible: visible,
          locked: locked,
          opacity: opacity,
          transform: transform);

  @override
  Map<String, Object?> toJson() => {
        ...baseJson(),
        'shape': shape.name,
        'w': width,
        'h': height,
        'fill': fill.toJson(),
        if (fillGradient != null) 'fillGradient': fillGradient!.toJson(),
        'strokeColor': strokeColor.toJson(),
        'strokeWidth': strokeWidth,
        'radius': cornerRadius,
        'points': points,
      };

  static ShapeLayer fromJson(Map<String, Object?> m) {
    final b = _readBase(m);
    return ShapeLayer(
      id: b.id,
      name: b.name,
      visible: b.visible,
      locked: b.locked,
      opacity: b.opacity,
      transform: b.transform,
      shape: ShapeKind.values.byName(m['shape'] as String),
      width: (m['w'] as num).toDouble(),
      height: (m['h'] as num).toDouble(),
      fill: Rgba.fromJson(m['fill']),
      fillGradient: m['fillGradient'] == null
          ? null
          : GradientSpec.fromJson(m['fillGradient']),
      strokeColor: Rgba.fromJson(m['strokeColor']),
      strokeWidth: (m['strokeWidth'] as num).toDouble(),
      cornerRadius: (m['radius'] as num?)?.toDouble() ?? 0,
      points: m['points'] as int? ?? 5,
    );
  }
}

@immutable
class Stroke {
  const Stroke({required this.points, required this.color, required this.width});

  /// Points in layer-local coordinates.
  final List<Vec2> points;
  final Rgba color;
  final double width;

  Map<String, Object?> toJson() => {
        // Flattened [x0, y0, x1, y1, ...] keeps project files compact.
        'p': [for (final p in points) ...[p.x, p.y]],
        'c': color.toJson(),
        'w': width,
      };

  static Stroke fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    final flat = (m['p'] as List<Object?>).cast<num>();
    return Stroke(
      points: [
        for (var i = 0; i + 1 < flat.length; i += 2)
          Vec2(flat[i].toDouble(), flat[i + 1].toDouble())
      ],
      color: Rgba.fromJson(m['c']),
      width: (m['w'] as num).toDouble(),
    );
  }
}

/// Freehand annotations (pen strokes).
@immutable
class DrawingLayer extends Layer {
  const DrawingLayer({
    required super.id,
    required super.name,
    required this.width,
    required this.height,
    this.strokes = const [],
    super.visible,
    super.locked,
    super.opacity,
    super.transform,
  });

  static const kindId = 'drawing';

  final double width;
  final double height;
  final List<Stroke> strokes;

  @override
  String get kind => kindId;
  @override
  bool get isVector => true;

  DrawingLayer copyWith({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    LayerTransform? transform,
    List<Stroke>? strokes,
  }) =>
      DrawingLayer(
        id: id ?? this.id,
        name: name ?? this.name,
        visible: visible ?? this.visible,
        locked: locked ?? this.locked,
        opacity: opacity ?? this.opacity,
        transform: transform ?? this.transform,
        width: width,
        height: height,
        strokes: strokes ?? this.strokes,
      );

  @override
  DrawingLayer copyBase({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    LayerTransform? transform,
  }) =>
      copyWith(
          id: id,
          name: name,
          visible: visible,
          locked: locked,
          opacity: opacity,
          transform: transform);

  @override
  Map<String, Object?> toJson() => {
        ...baseJson(),
        'w': width,
        'h': height,
        'strokes': [for (final s in strokes) s.toJson()],
      };

  static DrawingLayer fromJson(Map<String, Object?> m) {
    final b = _readBase(m);
    return DrawingLayer(
      id: b.id,
      name: b.name,
      visible: b.visible,
      locked: b.locked,
      opacity: b.opacity,
      transform: b.transform,
      width: (m['w'] as num).toDouble(),
      height: (m['h'] as num).toDouble(),
      strokes: [
        for (final s in (m['strokes'] as List<Object?>? ?? const []))
          Stroke.fromJson(s)
      ],
    );
  }
}

bool _mapEq(Map<String, Object?> a, Map<String, Object?> b) {
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    final o = b[e.key];
    if (e.value is Map || o is Map) {
      if (e.value.toString() != o.toString()) return false;
    } else if (e.value != o) {
      return false;
    }
  }
  return true;
}
