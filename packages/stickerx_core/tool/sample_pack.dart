// Builds a sample WhatsApp pack from synthetic art into <out>, so encoder
// output can be checked with independent decoders (e.g. macOS `sips`,
// libwebp `dwebp`).   dart run tool/sample_pack.dart <out-dir>
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:stickerx_core/stickerx_core.dart';

Raster art(int seed) {
  final rnd = math.Random(seed);
  final r = Raster(400, 400);
  for (var y = 0; y < 400; y++) {
    for (var x = 0; x < 400; x++) {
      final d = math.sqrt(math.pow(x - 200, 2) + math.pow(y - 200, 2));
      final cov = (170 - d + 0.5).clamp(0.0, 1.0);
      if (cov == 0) continue;
      final i = (y * 400 + x) * 4;
      r.pixels[i] = (x * 255 ~/ 400 + rnd.nextInt(30)).clamp(0, 255);
      r.pixels[i + 1] = (seed * 60 + y ~/ 3).clamp(0, 255);
      r.pixels[i + 2] = (255 - x * 255 ~/ 400).clamp(0, 255);
      r.pixels[i + 3] = (cov * 255).round();
    }
  }
  return r;
}

void main(List<String> args) {
  final out = Directory(args.isEmpty ? 'build/sample_pack' : args.first)..createSync(recursive: true);
  final assets = <String, Raster>{};
  final docs = <String, StickerDocument>{};
  final presets = StylePreset.builtIns;
  for (var i = 0; i < 3; i++) {
    assets['a$i'] = art(i);
    final d = presets[i + 2].applyTo(StickerOps.fromAsset(assetId: 'a$i', width: 400, height: 400, name: 'Sample $i'))
        .copyWith(emojis: ['😀']);
    docs[d.id] = d;
  }
  final pack = StickerPack.create(name: 'StickerX Sample', author: 'StickerX').copyWith(stickerIds: docs.keys.toList());
  final sw = Stopwatch()..start();
  final bundle = const WhatsAppExporter().build(
    pack: pack,
    docs: docs,
    render: (d, size) => const StickerRenderer().render(d, MapRenderInputs(assets: assets), RenderOptions(size: size)),
  );
  for (final e in bundle.files().entries) {
    File(p.join(out.path, e.key)).writeAsBytesSync(e.value);
  }
  for (final s in bundle.stickers) {
    stdout.writeln('${s.fileName}: ${(s.webp.length / 1024).toStringAsFixed(1)} KB (${s.strategy})');
  }
  stdout.writeln('tray.png: ${(bundle.trayPng.length / 1024).toStringAsFixed(1)} KB; built in ${sw.elapsedMilliseconds} ms');
}
