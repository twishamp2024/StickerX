import 'package:stickerx_core/stickerx_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  group('Masks', () {
    test('brush erase then restore', () {
      final m = AlphaMask(50, 50);
      const MaskBrush(BrushSpec(size: 10, hardness: 1), BrushMode.erase)
          .stroke(m, [const Vec2(10, 25), const Vec2(40, 25)]);
      expect(m.at(25, 25), 0);
      expect(m.at(25, 5), 255);
      const MaskBrush(BrushSpec(size: 10, hardness: 1), BrushMode.restore)
          .stroke(m, [const Vec2(10, 25), const Vec2(40, 25)]);
      expect(m.at(25, 25), 255);
    });

    test('soft brush has partial coverage at the rim', () {
      final m = AlphaMask(40, 40);
      const MaskBrush(BrushSpec(size: 20, hardness: 0), BrushMode.erase)
          .dab(m, const Vec2(20, 20));
      expect(m.at(20, 20), lessThan(20));
      final rim = m.at(28, 20);
      expect(rim, inInclusiveRange(40, 254));
    });

    test('magic wand contiguous vs global', () {
      // Two separate green areas split by a black bar.
      final r = Raster.filled(30, 10, 0, 200, 0, 255);
      for (var y = 0; y < 10; y++) {
        final i = (y * 30 + 15) * 4;
        r.pixels[i] = r.pixels[i + 1] = r.pixels[i + 2] = 0;
      }
      final contiguous = magicWand(r, 2, 2, tolerance: 10);
      expect(contiguous.at(5, 5), 255);
      expect(contiguous.at(25, 5), 0);
      final global = magicWand(r, 2, 2, tolerance: 10, contiguous: false);
      expect(global.at(25, 5), 255);
      expect(global.at(15, 5), 0);
    });

    test('color key removes the key colour only', () {
      final r = subjectOnBackdrop(40);
      final keep = colorKey(r, 0xFF2EA043, tolerance: 10);
      expect(keep.at(1, 1), 0);
      expect(keep.at(20, 20), 255);
    });

    test('uniform background removal isolates subject', () {
      final r = subjectOnBackdrop(80);
      final keep = removeUniformBackground(r)!;
      expect(keep.at(2, 2), lessThan(10));
      expect(keep.at(40, 40), greaterThan(245));
    });

    test('busy background returns null (suggest other tools)', () {
      expect(removeUniformBackground(noisyPhoto(60, 60, noise: 255)), isNull);
    });

    test('scribble segmentation follows colour edges', () {
      final r = subjectOnBackdrop(60);
      final m = scribbleSegment(r,
          foreground: [const Vec2(30, 30)],
          background: [const Vec2(2, 2)],
          feather: 0);
      expect(m.at(30, 30), 255);
      expect(m.at(20, 20), 255); // inside subject edge (15..44)
      expect(m.at(10, 30), 0);
      expect(m.at(50, 50), 0);
    });

    test('grow and shrink are exact', () {
      final m = AlphaMask.empty(41, 41);
      m.data[20 * 41 + 20] = 255;
      final g = m.grow(5);
      expect(g.at(25, 20), 255);
      expect(g.at(27, 20), 0);
      final s = g.grow(-3);
      expect(s.at(22, 20), 255);
      expect(s.at(25, 20), 0);
    });

    test('refine removes specks and fills holes', () {
      final m = AlphaMask.empty(50, 50);
      for (var y = 10; y < 40; y++) {
        for (var x = 10; x < 40; x++) {
          m.data[y * 50 + x] = 255;
        }
      }
      m.data[25 * 50 + 25] = 0; // hole
      m.data[2 * 50 + 2] = 255; // speck
      final r = m.refine(minArea: 10, feather: 0);
      expect(r.at(25, 25), 255);
      expect(r.at(2, 2), 0);
    });
  });

  group('Silhouette effects', () {
    PremulCanvas contentDisc() => PremulCanvas.fromRaster(disc(100, 25));

    test('outer outline follows the silhouette, not the bounding box', () {
      final out = applyStickerStyle(contentDisc(),
              const StickerStyle(outlines: [OutlineSpec(width: 6, color: Rgba.white, smoothness: 0)]))
          .toRaster();
      // 4 px outside the disc edge on the horizontal axis → white outline.
      final i = (50 * 100 + 50 + 25 + 4) * 4;
      expect(out.pixels[i + 3], 255);
      expect(out.pixels[i], 255);
      // Corner of the bounding square (inside bbox, far from disc) → empty.
      final corner = ((50 - 24) * 100 + (50 - 24)) * 4;
      expect(out.pixels[corner + 3], 0);
      // Beyond the outline → transparent.
      final far = (50 * 100 + 50 + 25 + 9) * 4;
      expect(out.pixels[far + 3], 0);
      // Content colour preserved in the middle.
      expect(out.pixels[(50 * 100 + 50) * 4], 0xE5);
    });

    test('double outline stacks rings outward', () {
      final out = applyStickerStyle(
              contentDisc(),
              const StickerStyle(outlines: [
                OutlineSpec(width: 4, color: Rgba.white, smoothness: 0),
                OutlineSpec(width: 4, color: Rgba.black, smoothness: 0),
              ]))
          .toRaster();
      final inner = (50 * 100 + 50 + 25 + 2) * 4;
      final outer = (50 * 100 + 50 + 25 + 6) * 4;
      expect(out.pixels[inner], 255);
      expect(out.pixels[outer], 0);
      expect(out.pixels[outer + 3], 255);
    });

    test('gradient outline varies colour across the canvas', () {
      final out = applyStickerStyle(
              contentDisc(),
              const StickerStyle(outlines: [
                OutlineSpec(
                    width: 6,
                    smoothness: 0,
                    gradient: GradientSpec(colors: [Rgba(255, 0, 0), Rgba(0, 0, 255)])),
              ]))
          .toRaster();
      final left = (50 * 100 + 50 - 28) * 4, right = (50 * 100 + 50 + 28) * 4;
      expect(out.pixels[left], greaterThan(out.pixels[right]));
      expect(out.pixels[right + 2], greaterThan(out.pixels[left + 2]));
    });

    test('inner outline stays inside the shape', () {
      final out = applyStickerStyle(
              contentDisc(),
              const StickerStyle(outlines: [
                OutlineSpec(width: 4, color: Rgba.black, placement: OutlinePlacement.inner),
              ]))
          .toRaster();
      final ring = (50 * 100 + 50 + 23) * 4;
      expect(out.pixels[ring], lessThan(30));
      final outside = (50 * 100 + 50 + 28) * 4;
      expect(out.pixels[outside + 3], 0);
    });

    test('drop shadow appears offset below', () {
      final out = applyStickerStyle(
              contentDisc(),
              const StickerStyle(shadows: [
                ShadowSpec(offset: Vec2(0, 10), blur: 0, opacity: 1),
              ]))
          .toRaster();
      final below = ((50 + 30) * 100 + 50) * 4;
      final above = ((50 - 30) * 100 + 50) * 4;
      expect(out.pixels[below + 3], greaterThan(200));
      expect(out.pixels[above + 3], 0);
    });

    test('glow surrounds the shape', () {
      final out = applyStickerStyle(
              contentDisc(),
              const StickerStyle(shadows: [
                ShadowSpec(kind: ShadowKind.outerGlow, blur: 6, spread: 3, opacity: 1),
              ]))
          .toRaster();
      final near = (50 * 100 + 50 + 27) * 4;
      expect(out.pixels[near + 3], greaterThan(50));
    });
  });

  group('Adjustments', () {
    test('neutral is identity', () {
      final r = noisyPhoto(10, 10);
      expect(identical(applyAdjustments(r, Adjustments.neutral), r), isTrue);
    });

    test('grayscale makes channels equal', () {
      final r = applyAdjustments(noisyPhoto(10, 10), const Adjustments(grayscale: 1));
      for (var i = 0; i < r.pixels.length; i += 4) {
        expect((r.pixels[i] - r.pixels[i + 1]).abs(), lessThanOrEqualTo(1));
        expect((r.pixels[i] - r.pixels[i + 2]).abs(), lessThanOrEqualTo(1));
      }
    });

    test('brightness raises values; alpha untouched', () {
      final src = Raster.filled(4, 4, 100, 100, 100, 128);
      final r = applyAdjustments(src, const Adjustments(brightness: 0.5));
      expect(r.pixels[0], greaterThan(100));
      expect(r.pixels[3], 128);
    });

    test('hue rotation 360° ≈ identity', () {
      final src = noisyPhoto(8, 8);
      final r = applyAdjustments(src, const Adjustments(hue: 360));
      for (var i = 0; i < src.pixels.length; i++) {
        expect((r.pixels[i] - src.pixels[i]).abs(), lessThanOrEqualTo(1));
      }
    });
  });
}
