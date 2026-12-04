import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:stickerx_core/stickerx_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  group('ImageDecoder', () {
    const dec = ImageDecoder();

    test('sniffs formats by magic bytes, not extension', () {
      final png = img.encodePng(img.Image(width: 2, height: 2));
      final jpg = img.encodeJpg(img.Image(width: 2, height: 2));
      final bmp = img.encodeBmp(img.Image(width: 2, height: 2));
      final gif = img.encodeGif(img.Image(width: 2, height: 2));
      expect(ImageDecoder.sniff(png), SourceFormat.png);
      expect(ImageDecoder.sniff(jpg), SourceFormat.jpeg);
      expect(ImageDecoder.sniff(bmp), SourceFormat.bmp);
      expect(ImageDecoder.sniff(gif), SourceFormat.gif);
      expect(ImageDecoder.sniff(bytes([1, 2, 3, 4])), isNull);
    });

    test('decodes transparent PNG preserving alpha', () {
      final src = disc(64, 20);
      final d = dec.decode(img.encodePng(src.toImage()));
      expect(d.format, SourceFormat.png);
      expect(sameRgba(d.raster, src), isTrue);
    });

    test('first frame of a GIF', () {
      final a = img.Image(width: 4, height: 4)..clear(img.ColorRgb8(255, 0, 0));
      final b = img.Image(width: 4, height: 4)..clear(img.ColorRgb8(0, 0, 255));
      a.addFrame(b);
      final d = dec.decode(img.encodeGif(a));
      expect(d.raster.pixels[0], greaterThan(200)); // red frame
    });

    test('rejects empty, unknown and corrupted files safely', () {
      expect(() => dec.decode(bytes([])), throwsA(isA<ImportException>()));
      expect(() => dec.decode(bytes(List.filled(100, 7))),
          throwsA(isA<ImportException>().having((e) => e.code, 'code', 'unsupported')));
      final png = img.encodePng(noisyPhoto(64, 64).toImage());
      final truncated = bytes(png.sublist(0, png.length ~/ 3));
      expect(() => dec.decode(truncated), throwsA(isA<ImportException>()));
    });

    test('refuses oversized dimensions before decoding', () {
      const small = ImageDecoder(maxEdge: 100);
      final png = img.encodePng(img.Image(width: 200, height: 10));
      expect(() => small.decode(png),
          throwsA(isA<ImportException>().having((e) => e.code, 'code', 'dimensions')));
    });

    test('very large images are reduced to the working size', () {
      final big = img.Image(width: 5000, height: 1000);
      final d = dec.decode(img.encodePng(big));
      expect(d.originalWidth, 5000);
      expect(d.raster.width, 2048);
      expect(d.raster.height, closeTo(410, 1));
    });
  });

  group('Raster transforms', () {
    test('rotate90 four times is identity', () {
      final r = noisyPhoto(7, 5);
      expect(sameRgba(r.rotate90(1).rotate90(1).rotate90(1).rotate90(1), r), isTrue);
      expect(r.rotate90(1).width, 5);
    });

    test('flips are involutions', () {
      final r = noisyPhoto(9, 4);
      expect(sameRgba(r.flipHorizontal().flipHorizontal(), r), isTrue);
      expect(sameRgba(r.flipVertical().flipVertical(), r), isTrue);
      expect(r.flipHorizontal().argbAt(0, 0), r.argbAt(8, 0));
    });

    test('downscale has no dark halo at transparent edges', () {
      // White opaque left half, transparent *black* right half.
      final r = Raster(64, 64);
      for (var y = 0; y < 64; y++) {
        for (var x = 0; x < 32; x++) {
          final i = (y * 64 + x) * 4;
          r.pixels[i] = r.pixels[i + 1] = r.pixels[i + 2] = r.pixels[i + 3] = 255;
        }
      }
      final s = r.resize(7, 7);
      for (var x = 0; x < 7; x++) {
        final i = (3 * 7 + x) * 4;
        if (s.pixels[i + 3] > 0) expect(s.pixels[i], 255); // stays white
      }
    });

    test('opaqueBounds finds content box', () {
      final r = Raster(20, 20);
      r.pixels[(5 * 20 + 3) * 4 + 3] = 255;
      r.pixels[(12 * 20 + 15) * 4 + 3] = 255;
      final b = r.opaqueBounds()!;
      expect([b.left, b.top, b.right, b.bottom], [3, 5, 15, 12]);
      expect(Raster(4, 4).opaqueBounds(), isNull);
    });
  });

  test('distance transform is exact Euclidean', () {
    const w = 31, h = 31;
    final dt = distanceTransform(w, h, (i) => i == 15 * w + 15);
    for (final (x, y) in [(15, 15), (20, 15), (18, 19), (0, 0)]) {
      final expected = math.sqrt(math.pow(x - 15, 2) + math.pow(y - 15, 2));
      expect(dt[y * w + x], closeTo(expected, 1e-4));
    }
  });
}
