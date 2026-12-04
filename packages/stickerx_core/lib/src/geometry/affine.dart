import 'dart:math' as math;

import 'package:meta/meta.dart';

/// A 2D point / vector.
@immutable
class Vec2 {
  const Vec2(this.x, this.y);

  static const zero = Vec2(0, 0);

  final double x;
  final double y;

  Vec2 operator +(Vec2 o) => Vec2(x + o.x, y + o.y);
  Vec2 operator -(Vec2 o) => Vec2(x - o.x, y - o.y);
  Vec2 operator *(double s) => Vec2(x * s, y * s);

  double get length => math.sqrt(x * x + y * y);

  Map<String, Object?> toJson() => {'x': x, 'y': y};
  static Vec2 fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    return Vec2((m['x'] as num).toDouble(), (m['y'] as num).toDouble());
  }

  @override
  bool operator ==(Object other) =>
      other is Vec2 && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'Vec2($x, $y)';
}

/// Axis-aligned rectangle.
@immutable
class Rect2 {
  const Rect2(this.left, this.top, this.width, this.height);

  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;
  double get bottom => top + height;
  Vec2 get center => Vec2(left + width / 2, top + height / 2);
  bool get isEmpty => width <= 0 || height <= 0;

  Map<String, Object?> toJson() =>
      {'l': left, 't': top, 'w': width, 'h': height};
  static Rect2 fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    return Rect2((m['l'] as num).toDouble(), (m['t'] as num).toDouble(),
        (m['w'] as num).toDouble(), (m['h'] as num).toDouble());
  }

  @override
  bool operator ==(Object other) =>
      other is Rect2 &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => 'Rect2($left, $top, ${width}x$height)';
}

/// Affine matrix  | a c tx |
///                | b d ty |
@immutable
class Affine {
  const Affine(this.a, this.b, this.c, this.d, this.tx, this.ty);

  static const identity = Affine(1, 0, 0, 1, 0, 0);

  final double a, b, c, d, tx, ty;

  factory Affine.translation(double x, double y) => Affine(1, 0, 0, 1, x, y);
  factory Affine.scale(double sx, [double? sy]) =>
      Affine(sx, 0, 0, sy ?? sx, 0, 0);
  factory Affine.rotation(double radians) {
    final cs = math.cos(radians), sn = math.sin(radians);
    return Affine(cs, sn, -sn, cs, 0, 0);
  }

  /// `this * o`: applies [o] first, then this.
  Affine multiply(Affine o) => Affine(
        a * o.a + c * o.b,
        b * o.a + d * o.b,
        a * o.c + c * o.d,
        b * o.c + d * o.d,
        a * o.tx + c * o.ty + tx,
        b * o.tx + d * o.ty + ty,
      );

  Vec2 apply(Vec2 p) => Vec2(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty);

  double get determinant => a * d - b * c;

  Affine? invert() {
    final det = determinant;
    if (det.abs() < 1e-12) return null;
    final id = 1 / det;
    return Affine(
      d * id,
      -b * id,
      -c * id,
      a * id,
      (c * ty - d * tx) * id,
      (b * tx - a * ty) * id,
    );
  }
}

/// Placement of a layer on the sticker canvas, decomposed into
/// user-editable components. The layer's local origin is its content center.
@immutable
class LayerTransform {
  const LayerTransform({
    this.position = const Vec2(256, 256),
    this.scale = 1,
    this.rotation = 0,
    this.flipX = false,
    this.flipY = false,
  });

  /// Center of the layer in canvas pixels.
  final Vec2 position;
  final double scale;

  /// Rotation in radians, clockwise in screen space (y down).
  final double rotation;
  final bool flipX;
  final bool flipY;

  /// Maps layer-local coordinates (origin at the content top-left, size
  /// [contentWidth] x [contentHeight]) into canvas coordinates.
  Affine matrixFor(double contentWidth, double contentHeight) {
    return Affine.translation(position.x, position.y)
        .multiply(Affine.rotation(rotation))
        .multiply(Affine.scale(scale * (flipX ? -1 : 1), scale * (flipY ? -1 : 1)))
        .multiply(Affine.translation(-contentWidth / 2, -contentHeight / 2));
  }

  LayerTransform copyWith({
    Vec2? position,
    double? scale,
    double? rotation,
    bool? flipX,
    bool? flipY,
  }) =>
      LayerTransform(
        position: position ?? this.position,
        scale: scale ?? this.scale,
        rotation: rotation ?? this.rotation,
        flipX: flipX ?? this.flipX,
        flipY: flipY ?? this.flipY,
      );

  Map<String, Object?> toJson() => {
        'pos': position.toJson(),
        'scale': scale,
        'rot': rotation,
        'fx': flipX,
        'fy': flipY,
      };

  static LayerTransform fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    return LayerTransform(
      position: Vec2.fromJson(m['pos']),
      scale: (m['scale'] as num).toDouble(),
      rotation: (m['rot'] as num).toDouble(),
      flipX: m['fx'] as bool? ?? false,
      flipY: m['fy'] as bool? ?? false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LayerTransform &&
      other.position == position &&
      other.scale == scale &&
      other.rotation == rotation &&
      other.flipX == flipX &&
      other.flipY == flipY;

  @override
  int get hashCode => Object.hash(position, scale, rotation, flipX, flipY);
}
