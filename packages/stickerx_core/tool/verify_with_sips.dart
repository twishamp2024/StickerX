// macOS-only dev check: encodes test rasters with StickerX's WebP encoder,
// decodes them with Apple ImageIO (`sips`), and compares pixels exactly.
//   dart run tool/verify_with_sips.dart
import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:stickerx_core/stickerx_core.dart';

Raster photo(int w, int h, int seed) {
  final rnd = math.Random(seed);
  final r = Raster(w, h);
  for (var i = 0; i < w * h; i++) {
    final x = i % w, y = i ~/ w;
    r.pixels[i * 4] = (x * 255 ~/ w + rnd.nextInt(12)).clamp(0, 255);
    r.pixels[i * 4 + 1] = (y * 255 ~/ h + rnd.nextInt(12)).clamp(0, 255);
    r.pixels[i * 4 + 2] = rnd.nextInt(256);
    final d = math.sqrt(math.pow(x - w / 2, 2) + math.pow(y - h / 2, 2));
    r.pixels[i * 4 + 3] = (w / 2.3 - d).clamp(0, 1) * 255 ~/ 1;
  }
  return r;
}

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('sx_sips');
  var failures = 0;
  final cases = <String, (Raster, WebpLosslessEncoder)>{
    'predictor': (photo(512, 512, 1), const WebpLosslessEncoder()),
    'predictor-bits2': (photo(131, 77, 2), const WebpLosslessEncoder(predictorBits: 2)),
    'no-predictor': (photo(200, 120, 3), const WebpLosslessEncoder(predictorBits: 0)),
    'palette': (quantize(photo(300, 300, 4), 64), const WebpLosslessEncoder()),
    'palette-2': (quantize(photo(99, 31, 5), 2), const WebpLosslessEncoder()),
    'near-lossless': (nearLossless(photo(512, 512, 6), 2), const WebpLosslessEncoder()),
  };
  for (final e in cases.entries) {
    final (r, enc) = e.value;
    final webp = p.join(dir.path, '${e.key}.webp');
    final png = p.join(dir.path, '${e.key}.png');
    await File(webp).writeAsBytes(enc.encode(r));
    final res = await Process.run('sips', ['-s', 'format', 'png', webp, '--out', png]);
    if (res.exitCode != 0) {
      stdout.writeln('${e.key}: sips failed: ${res.stderr}');
      failures++;
      continue;
    }
    final back = Raster.fromImage(img.decodePng(await File(png).readAsBytes())!);
    var bad = 0, maxErr = 0;
    for (var i = 0; i < r.pixels.length; i += 4) {
      final a = r.pixels[i + 3];
      if ((back.pixels[i + 3] - a).abs() > 0) bad++;
      if (a == 0) continue;
      // ImageIO may return premultiplied-then-unpremultiplied values for
      // translucent pixels; compare opaque pixels exactly.
      if (a == 255) {
        for (var c = 0; c < 3; c++) {
          final d = (back.pixels[i + c] - r.pixels[i + c]).abs();
          if (d > maxErr) maxErr = d;
        }
      }
    }
    final ok = bad == 0 && maxErr == 0 && back.width == r.width;
    if (!ok) failures++;
    stdout.writeln('${e.key.padRight(16)} ${ok ? 'EXACT' : 'MISMATCH'}  alphaDiffs=$bad maxOpaqueRgbErr=$maxErr');
  }
  await dir.delete(recursive: true);
  exit(failures == 0 ? 0 : 1);
}
