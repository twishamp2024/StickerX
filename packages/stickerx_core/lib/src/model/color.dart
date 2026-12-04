import 'package:meta/meta.dart';

/// Straight (non-premultiplied) 8-bit RGBA colour.
@immutable
class Rgba {
  const Rgba(this.r, this.g, this.b, [this.a = 255]);

  /// From 0xAARRGGBB.
  factory Rgba.fromArgb32(int argb) => Rgba(
      (argb >> 16) & 0xff, (argb >> 8) & 0xff, argb & 0xff, (argb >> 24) & 0xff);

  /// Parses `#RRGGBB` or `#RRGGBBAA`.
  factory Rgba.hex(String hex) {
    var h = hex.startsWith('#') ? hex.substring(1) : hex;
    if (h.length == 6) h = '${h}ff';
    if (h.length != 8) throw FormatException('Invalid colour: $hex');
    final v = int.parse(h, radix: 16);
    return Rgba((v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff);
  }

  static const white = Rgba(255, 255, 255);
  static const black = Rgba(0, 0, 0);
  static const transparent = Rgba(0, 0, 0, 0);

  final int r, g, b, a;

  int get argb32 => (a << 24) | (r << 16) | (g << 8) | b;

  String get hex =>
      '#${[r, g, b, a].map((c) => c.toRadixString(16).padLeft(2, '0')).join()}';

  Rgba withAlpha(int alpha) => Rgba(r, g, b, alpha.clamp(0, 255));

  /// Linear interpolation, t in [0,1].
  Rgba lerp(Rgba o, double t) {
    int l(int x, int y) => (x + (y - x) * t).round().clamp(0, 255);
    return Rgba(l(r, o.r), l(g, o.g), l(b, o.b), l(a, o.a));
  }

  String toJson() => hex;
  static Rgba fromJson(Object? json) => Rgba.hex(json as String);

  @override
  bool operator ==(Object other) =>
      other is Rgba && other.argb32 == argb32;

  @override
  int get hashCode => argb32;

  @override
  String toString() => 'Rgba($hex)';
}
