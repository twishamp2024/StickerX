import 'package:meta/meta.dart';

import '../geometry/affine.dart';
import 'color.dart';

/// Multi-stop linear gradient.
@immutable
class GradientSpec {
  const GradientSpec({required this.colors, this.angle = 0});

  /// Evenly spaced stops; at least two.
  final List<Rgba> colors;

  /// Direction in radians; 0 = left→right.
  final double angle;

  Rgba sample(double t) {
    if (colors.length == 1) return colors.first;
    final x = t.clamp(0.0, 1.0) * (colors.length - 1);
    final i = x.floor().clamp(0, colors.length - 2);
    return colors[i].lerp(colors[i + 1], x - i);
  }

  Map<String, Object?> toJson() =>
      {'colors': [for (final c in colors) c.toJson()], 'angle': angle};

  static GradientSpec fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    return GradientSpec(
      colors: [for (final c in m['colors'] as List<Object?>) Rgba.fromJson(c)],
      angle: (m['angle'] as num?)?.toDouble() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GradientSpec &&
      other.angle == angle &&
      _listEq(other.colors, colors);

  @override
  int get hashCode => Object.hash(angle, Object.hashAll(colors));
}

enum OutlinePlacement { outer, inner }

/// One outline ring that follows the sticker's alpha silhouette.
///
/// Multiple outlines stack outward in list order (a "double" outline is two
/// specs), each starting where the previous outer one ended.
@immutable
class OutlineSpec {
  const OutlineSpec({
    this.enabled = true,
    this.width = 8,
    this.color = Rgba.white,
    this.gradient,
    this.opacity = 1,
    this.smoothness = 0.5,
    this.placement = OutlinePlacement.outer,
  });

  final bool enabled;

  /// Thickness in canvas pixels (at 512 px canvas).
  final double width;
  final Rgba color;

  /// When set, overrides [color].
  final GradientSpec? gradient;
  final double opacity;

  /// 0 = follow every pixel of the silhouette, 1 = strongly rounded corners.
  final double smoothness;
  final OutlinePlacement placement;

  OutlineSpec copyWith({
    bool? enabled,
    double? width,
    Rgba? color,
    GradientSpec? gradient,
    bool clearGradient = false,
    double? opacity,
    double? smoothness,
    OutlinePlacement? placement,
  }) =>
      OutlineSpec(
        enabled: enabled ?? this.enabled,
        width: width ?? this.width,
        color: color ?? this.color,
        gradient: clearGradient ? null : (gradient ?? this.gradient),
        opacity: opacity ?? this.opacity,
        smoothness: smoothness ?? this.smoothness,
        placement: placement ?? this.placement,
      );

  Map<String, Object?> toJson() => {
        'enabled': enabled,
        'width': width,
        'color': color.toJson(),
        if (gradient != null) 'gradient': gradient!.toJson(),
        'opacity': opacity,
        'smooth': smoothness,
        'placement': placement.name,
      };

  static OutlineSpec fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    return OutlineSpec(
      enabled: m['enabled'] as bool? ?? true,
      width: (m['width'] as num).toDouble(),
      color: Rgba.fromJson(m['color']),
      gradient:
          m['gradient'] == null ? null : GradientSpec.fromJson(m['gradient']),
      opacity: (m['opacity'] as num?)?.toDouble() ?? 1,
      smoothness: (m['smooth'] as num?)?.toDouble() ?? 0.5,
      placement: OutlinePlacement.values.byName(
          m['placement'] as String? ?? OutlinePlacement.outer.name),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is OutlineSpec &&
      other.enabled == enabled &&
      other.width == width &&
      other.color == color &&
      other.gradient == gradient &&
      other.opacity == opacity &&
      other.smoothness == smoothness &&
      other.placement == placement;

  @override
  int get hashCode => Object.hash(
      enabled, width, color, gradient, opacity, smoothness, placement);
}

enum ShadowKind { drop, inner, outerGlow, innerGlow }

/// Drop shadow, inner shadow, or glow derived from the sticker silhouette.
@immutable
class ShadowSpec {
  const ShadowSpec({
    this.kind = ShadowKind.drop,
    this.enabled = true,
    this.color = const Rgba(0, 0, 0),
    this.opacity = 0.35,
    this.offset = const Vec2(0, 6),
    this.blur = 8,
    this.spread = 0,
  });

  final ShadowKind kind;
  final bool enabled;
  final Rgba color;
  final double opacity;
  final Vec2 offset;
  final double blur;
  final double spread;

  ShadowSpec copyWith({
    ShadowKind? kind,
    bool? enabled,
    Rgba? color,
    double? opacity,
    Vec2? offset,
    double? blur,
    double? spread,
  }) =>
      ShadowSpec(
        kind: kind ?? this.kind,
        enabled: enabled ?? this.enabled,
        color: color ?? this.color,
        opacity: opacity ?? this.opacity,
        offset: offset ?? this.offset,
        blur: blur ?? this.blur,
        spread: spread ?? this.spread,
      );

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'enabled': enabled,
        'color': color.toJson(),
        'opacity': opacity,
        'offset': offset.toJson(),
        'blur': blur,
        'spread': spread,
      };

  static ShadowSpec fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    return ShadowSpec(
      kind: ShadowKind.values.byName(m['kind'] as String),
      enabled: m['enabled'] as bool? ?? true,
      color: Rgba.fromJson(m['color']),
      opacity: (m['opacity'] as num).toDouble(),
      offset: Vec2.fromJson(m['offset']),
      blur: (m['blur'] as num).toDouble(),
      spread: (m['spread'] as num?)?.toDouble() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ShadowSpec &&
      other.kind == kind &&
      other.enabled == enabled &&
      other.color == color &&
      other.opacity == opacity &&
      other.offset == offset &&
      other.blur == blur &&
      other.spread == spread;

  @override
  int get hashCode =>
      Object.hash(kind, enabled, color, opacity, offset, blur, spread);
}

/// Per-layer colour adjustments. All neutral values leave pixels unchanged.
@immutable
class Adjustments {
  const Adjustments({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.hue = 0,
    this.grayscale = 0,
    this.sepia = 0,
    this.blur = 0,
    this.tint,
    this.tintAmount = 0,
  });

  static const neutral = Adjustments();

  /// -1..1
  final double brightness;

  /// -1..1
  final double contrast;

  /// -1..1 (−1 = fully desaturated)
  final double saturation;

  /// Hue rotation in degrees, −180..180.
  final double hue;

  /// 0..1
  final double grayscale;

  /// 0..1
  final double sepia;

  /// Blur radius in source pixels.
  final double blur;

  /// Custom colour wash.
  final Rgba? tint;

  /// 0..1
  final double tintAmount;

  bool get isNeutral => this == neutral;

  Adjustments copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
    double? hue,
    double? grayscale,
    double? sepia,
    double? blur,
    Rgba? tint,
    double? tintAmount,
  }) =>
      Adjustments(
        brightness: brightness ?? this.brightness,
        contrast: contrast ?? this.contrast,
        saturation: saturation ?? this.saturation,
        hue: hue ?? this.hue,
        grayscale: grayscale ?? this.grayscale,
        sepia: sepia ?? this.sepia,
        blur: blur ?? this.blur,
        tint: tint ?? this.tint,
        tintAmount: tintAmount ?? this.tintAmount,
      );

  Map<String, Object?> toJson() => {
        if (brightness != 0) 'brightness': brightness,
        if (contrast != 0) 'contrast': contrast,
        if (saturation != 0) 'saturation': saturation,
        if (hue != 0) 'hue': hue,
        if (grayscale != 0) 'grayscale': grayscale,
        if (sepia != 0) 'sepia': sepia,
        if (blur != 0) 'blur': blur,
        if (tint != null) 'tint': tint!.toJson(),
        if (tintAmount != 0) 'tintAmount': tintAmount,
      };

  static Adjustments fromJson(Object? json) {
    if (json == null) return neutral;
    final m = json as Map<String, Object?>;
    double d(String k) => (m[k] as num?)?.toDouble() ?? 0;
    return Adjustments(
      brightness: d('brightness'),
      contrast: d('contrast'),
      saturation: d('saturation'),
      hue: d('hue'),
      grayscale: d('grayscale'),
      sepia: d('sepia'),
      blur: d('blur'),
      tint: m['tint'] == null ? null : Rgba.fromJson(m['tint']),
      tintAmount: d('tintAmount'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Adjustments &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.hue == hue &&
      other.grayscale == grayscale &&
      other.sepia == sepia &&
      other.blur == blur &&
      other.tint == tint &&
      other.tintAmount == tintAmount;

  @override
  int get hashCode => Object.hash(brightness, contrast, saturation, hue,
      grayscale, sepia, blur, tint, tintAmount);
}

/// Sticker-level style: outlines and shadows applied to the composed
/// silhouette of all visible content layers.
@immutable
class StickerStyle {
  const StickerStyle({this.outlines = const [], this.shadows = const []});

  static const none = StickerStyle();

  /// Classic WhatsApp look: 8 px white stroke plus a soft shadow.
  static const classic = StickerStyle(
    outlines: [OutlineSpec(width: 8, color: Rgba.white)],
    shadows: [ShadowSpec(opacity: 0.25, offset: Vec2(0, 3), blur: 6)],
  );

  final List<OutlineSpec> outlines;
  final List<ShadowSpec> shadows;

  StickerStyle copyWith(
          {List<OutlineSpec>? outlines, List<ShadowSpec>? shadows}) =>
      StickerStyle(
          outlines: outlines ?? this.outlines,
          shadows: shadows ?? this.shadows);

  /// Total outward reach of enabled outer outlines, in pixels.
  double get outerReach => outlines
      .where((o) => o.enabled && o.placement == OutlinePlacement.outer)
      .fold(0.0, (s, o) => s + o.width);

  Map<String, Object?> toJson() => {
        'outlines': [for (final o in outlines) o.toJson()],
        'shadows': [for (final s in shadows) s.toJson()],
      };

  static StickerStyle fromJson(Object? json) {
    if (json == null) return none;
    final m = json as Map<String, Object?>;
    return StickerStyle(
      outlines: [
        for (final o in (m['outlines'] as List<Object?>? ?? const []))
          OutlineSpec.fromJson(o)
      ],
      shadows: [
        for (final s in (m['shadows'] as List<Object?>? ?? const []))
          ShadowSpec.fromJson(s)
      ],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StickerStyle &&
      _listEq(other.outlines, outlines) &&
      _listEq(other.shadows, shadows);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(outlines), Object.hashAll(shadows));
}

bool _listEq<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
