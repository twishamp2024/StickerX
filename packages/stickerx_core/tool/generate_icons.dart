// Generates StickerX app icons for every platform from one geometric
// definition, using StickerX Core's own outline and shadow engine.
//
//   dart run tool/generate_icons.dart <repo-root>
//
// Geometry (in a 1024 design square):
//   * An "X" made of two capsules (round-capped bars) — the sticker.
//   * A white die-cut border around the X (outer outline).
//   * The bottom-right arm's tip is "peeling": the tip is cut on a diagonal
//     and a folded flap shows the sticker's paper back.
//   * Soft drop shadow, on a violet tile.
import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:stickerx_core/stickerx_core.dart';

const violet = 0xFF5B3DF5;
const violetDeep = 0xFF4127D9;
const coral = 0xFFFF5C7A;
const sun = 0xFFFFC53D;
const paper = 0xFFF2EFFA;
const ink = 0xFF15131D;

double _seg(double px, double py, double ax, double ay, double bx, double by) {
  final dx = bx - ax, dy = by - ay;
  final t = (((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)).clamp(0.0, 1.0);
  final x = ax + dx * t - px, y = ay + dy * t - py;
  return math.sqrt(x * x + y * y);
}

/// Signed distance (px, 1024 space) to the X glyph with the peeled tip.
double xGlyph(double x, double y) {
  const r = 92.0; // half bar thickness
  final a = _seg(x, y, 300, 300, 724, 724) - r; // "\" arm
  final b = _seg(x, y, 724, 300, 300, 724) - r; // "/" arm
  var d = math.min(a, b);
  // Peel cut: remove the region beyond the line x + y = 1390 (bottom-right tip).
  final cut = (x + y - 1390) / math.sqrt2;
  if (_seg(x, y, 300, 300, 724, 724) - r <= d + 0.001) {
    d = math.max(d, cut);
  }
  return d;
}

/// The folded flap: a triangle reflected across the cut line, showing paper.
double flap(double x, double y) {
  // Reflect point across the line x + y = 1390.
  final k = (x + y - 1390);
  final rx = x - k, ry = y - k;
  // The flap is the part of the original arm beyond the cut, mirrored back,
  // limited to the region before the cut.
  if (x + y > 1390) return 1e9;
  final armD = _seg(rx, ry, 300, 300, 724, 724) - 92;
  final beyond = -(rx + ry - 1390) / math.sqrt2;
  return math.max(armD, beyond);
}

Raster renderGlyph(int size, {required bool withFlap, double scale = 1, double ox = 0, double oy = 0}) {
  final r = Raster(size, size);
  final k = 1024 / size / scale;
  for (var py = 0; py < size; py++) {
    for (var px = 0; px < size; px++) {
      final x = (px + 0.5 - ox) * k, y = (py + 0.5 - oy) * k;
      final i = (py * size + px) * 4;
      final dGlyph = xGlyph(x, y) / k;
      final cg = (0.5 - dGlyph).clamp(0.0, 1.0);
      if (cg > 0) {
        // Coral → sun diagonal tint across the glyph.
        final t = ((x + y) / 2048).clamp(0.0, 1.0);
        final c0 = Rgba.fromArgb32(coral), c1 = Rgba.fromArgb32(sun);
        final c = c0.lerp(c1, t * 0.55);
        r.pixels[i] = c.r;
        r.pixels[i + 1] = c.g;
        r.pixels[i + 2] = c.b;
        r.pixels[i + 3] = (cg * 255).round();
      }
      if (withFlap) {
        final df = flap(x, y) / k;
        final cf = (0.5 - df).clamp(0.0, 1.0);
        if (cf > 0) {
          final pc = Rgba.fromArgb32(paper);
          final a = r.pixels[i + 3] / 255;
          final na = cf + a * (1 - cf);
          r.pixels[i] = ((pc.r * cf + r.pixels[i] * a * (1 - cf)) / na).round();
          r.pixels[i + 1] = ((pc.g * cf + r.pixels[i + 1] * a * (1 - cf)) / na).round();
          r.pixels[i + 2] = ((pc.b * cf + r.pixels[i + 2] * a * (1 - cf)) / na).round();
          r.pixels[i + 3] = (na * 255).round();
        }
      }
    }
  }
  return r;
}

/// Sticker = glyph + white die-cut border + soft shadow (StickerX's own engine).
Raster stickerMark(int size, {double scale = 1, double ox = 0, double oy = 0, bool shadow = true}) {
  final glyph = renderGlyph(size, withFlap: true, scale: scale, ox: ox, oy: oy);
  final u = size / 1024 * scale;
  final styled = applyStickerStyle(
    PremulCanvas.fromRaster(glyph),
    StickerStyle(
      outlines: [OutlineSpec(width: 34 * u, color: Rgba.white, smoothness: 0.6)],
      shadows: shadow
          ? [ShadowSpec(color: Rgba.fromArgb32(0xFF1A0B6B), opacity: 0.35, offset: Vec2(0, 18 * u), blur: 36 * u)]
          : const [],
    ),
  );
  return styled.toRaster();
}

Raster tile(int size, {double cornerFraction = 0, double inset = 0}) {
  final r = Raster(size, size);
  final c0 = Rgba.fromArgb32(violet), c1 = Rgba.fromArgb32(violetDeep);
  final x0 = inset, x1 = size - inset;
  final rad = (x1 - x0) * cornerFraction;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final cx = size / 2, cy = size / 2, half = (x1 - x0) / 2;
      final qx = (x + 0.5 - cx).abs() - (half - rad);
      final qy = (y + 0.5 - cy).abs() - (half - rad);
      final d = math.sqrt(math.pow(math.max(qx, 0), 2) + math.pow(math.max(qy, 0), 2)) +
          math.min(math.max(qx, qy), 0) - rad;
      final cov = (0.5 - d).clamp(0.0, 1.0);
      if (cov <= 0) continue;
      final c = c0.lerp(c1, ((x + y) / (2 * size)));
      final i = (y * size + x) * 4;
      r.pixels[i] = c.r;
      r.pixels[i + 1] = c.g;
      r.pixels[i + 2] = c.b;
      r.pixels[i + 3] = (cov * 255).round();
    }
  }
  return r;
}

Raster over(Raster bottom, Raster top) {
  final c = PremulCanvas.fromRaster(bottom)..composite(PremulCanvas.fromRaster(top));
  return c.toRaster();
}

Future<void> writePng(String path, Raster r) async {
  await File(path).parent.create(recursive: true);
  await File(path).writeAsBytes(img.encodePng(r.toImage()));
  stdout.writeln('  wrote $path');
}

Future<void> main(List<String> args) async {
  final root = args.isEmpty ? '../..' : args.first;
  final out = p.join(root, 'branding', 'generated');
  const master = 1024;

  // Full-bleed square (iOS, Android legacy, Windows, store listings).
  final square = over(tile(master), stickerMark(master, scale: 0.86, ox: master * 0.07, oy: master * 0.06));
  await writePng(p.join(out, 'icon_square_1024.png'), square);

  // macOS: rounded tile inset per Apple's grid (824/1024 body).
  final macTile = tile(master, cornerFraction: 0.225, inset: 100);
  final mac = over(macTile, stickerMark(master, scale: 0.66, ox: master * 0.17, oy: master * 0.16));
  await writePng(p.join(out, 'icon_macos_1024.png'), mac);

  // Android adaptive foreground (safe zone = inner 66%), background colour.
  final fg = stickerMark(432, scale: 0.6, ox: 432 * 0.2, oy: 432 * 0.19);
  await writePng(p.join(out, 'android_adaptive_foreground_432.png'), fg);

  // Transparent mark (for splash screens and about dialogs).
  await writePng(p.join(out, 'mark_512.png'), stickerMark(512, scale: 0.92, ox: 20, oy: 14));

  // Monochrome (Android 13 themed icons / Windows tile glyph).
  final mono = renderGlyph(432, withFlap: false, scale: 0.6, ox: 432 * 0.2, oy: 432 * 0.2);
  for (var i = 0; i < mono.pixels.length; i += 4) {
    mono.pixels[i] = mono.pixels[i + 1] = mono.pixels[i + 2] = 255;
  }
  await writePng(p.join(out, 'android_monochrome_432.png'), mono);

  // Platform size sets.
  for (final s in [16, 32, 64, 128, 256, 512, 1024]) {
    await writePng(p.join(out, 'macos', 'app_icon_$s.png'), mac.resize(s, s));
  }
  for (final s in [16, 24, 32, 48, 64, 128, 256]) {
    await writePng(p.join(out, 'windows', 'icon_$s.png'), square.resize(s, s));
  }
  await writePng(p.join(out, 'ios', 'Icon-1024.png'), square);
  for (final (name, s) in [('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)]) {
    await writePng(p.join(out, 'android', 'mipmap-$name', 'ic_launcher.png'), square.resize(s, s));
  }
}
