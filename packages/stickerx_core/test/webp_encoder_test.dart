import 'package:image/image.dart' as img;
import 'package:stickerx_core/stickerx_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

Raster decodeWebp(List<int> b) =>
    Raster.fromImage(img.decodeWebP(bytes(b))!);

void main() {
  const enc = WebpLosslessEncoder();

  group('VP8L encoder round-trips exactly', () {
    test('tiny 1x1 opaque pixel', () {
      final r = Raster.filled(1, 1, 10, 20, 30, 255);
      expect(sameRgba(decodeWebp(enc.encode(r)), r), isTrue);
    });

    test('2-colour image uses palette path with bit bundling', () {
      final r = Raster(37, 11);
      for (var i = 0; i < 37 * 11; i++) {
        final on = (i % 3 == 0);
        r.pixels[i * 4] = on ? 255 : 0;
        r.pixels[i * 4 + 3] = 255;
      }
      expect(sameRgba(decodeWebp(enc.encode(r)), r), isTrue);
    });

    test('anti-aliased disc with alpha (≤256 colours)', () {
      final r = disc(128, 50);
      expect(sameRgba(decodeWebp(enc.encode(r)), r), isTrue);
    });

    test('16-colour and 200-colour palettes', () {
      for (final n in [5, 16, 17, 200]) {
        final r = Raster(64, 48);
        for (var i = 0; i < 64 * 48; i++) {
          final k = (i * 7) % n;
          r.pixels[i * 4] = k * 3;
          r.pixels[i * 4 + 1] = 255 - k;
          r.pixels[i * 4 + 2] = k;
          r.pixels[i * 4 + 3] = 255 - (k % 4) * 60;
        }
        expect(sameRgba(decodeWebp(enc.encode(r)), r), isTrue, reason: '$n colours');
      }
    });

    test('full-colour noisy photo (subtract-green + LZ77 + cache)', () {
      final r = noisyPhoto(97, 61);
      expect(sameRgba(decodeWebp(enc.encode(r)), r), isTrue);
    });

    test('every predictor tile size, odd sizes, alpha gradients', () {
      for (final bits in [2, 3, 4, 5, 9]) {
        final r = noisyPhoto(67, 45, seed: bits, noise: 9);
        for (var i = 3; i < r.pixels.length; i += 4) {
          r.pixels[i] = (i ~/ 4) % 256;
        }
        final out = WebpLosslessEncoder(predictorBits: bits).encode(r);
        expect(sameRgba(decodeWebp(out), r), isTrue, reason: 'bits=$bits');
      }
    });

    test('predictor shrinks smooth photos', () {
      final r = noisyPhoto(256, 256, noise: 4);
      final withP = const WebpLosslessEncoder().encode(r).length;
      final without = const WebpLosslessEncoder(predictorBits: 0).encode(r).length;
      expect(withP, lessThan(without));
    });

    test('without colour cache', () {
      final r = noisyPhoto(50, 50, noise: 3);
      final out = const WebpLosslessEncoder(colorCacheBits: 0).encode(r);
      expect(sameRgba(decodeWebp(out), r), isTrue);
    });

    test('long runs and repeated rows (max-length copies)', () {
      final r = Raster.filled(512, 512, 0, 0, 0, 0);
      for (var y = 100; y < 400; y++) {
        for (var x = 0; x < 512; x++) {
          final i = (y * 512 + x) * 4;
          r.pixels[i] = (x * 7) & 0xff;
          r.pixels[i + 1] = 90;
          r.pixels[i + 2] = (x * 3) & 0xff;
          r.pixels[i + 3] = 255;
        }
      }
      expect(sameRgba(decodeWebp(enc.encode(r)), r), isTrue);
    });
  });

  test('fully transparent 512 sticker compresses to a few bytes', () {
    final r = Raster(512, 512);
    final out = enc.encode(r);
    expect(out.length, lessThan(200));
    expect(ImageDecoder.sniff(out), SourceFormat.webp);
  });

  test('StickerEncoder meets 100 KB budget via quantisation', () {
    final photo = noisyPhoto(512, 512, noise: 60);
    final res = const StickerEncoder().encodeWebp(photo, maxBytes: 100 * 1024);
    expect(res.length, lessThanOrEqualTo(100 * 1024));
    final back = decodeWebp(res.bytes);
    expect(back.width, 512);
    expect(back.height, 512);
  });

  test('tray PNG fits 50 KB', () {
    final r = disc(96, 40);
    final res = const StickerEncoder().encodePng(r, maxBytes: 50 * 1024);
    expect(res.length, lessThanOrEqualTo(50 * 1024));
  });
}
