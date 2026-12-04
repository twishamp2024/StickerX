import 'dart:convert';

import 'package:stickerx_core/stickerx_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

StickerDocument docWithImage(String assetId, {List<String> emojis = const ['😀']}) =>
    StickerOps.fromAsset(assetId: assetId, width: 100, height: 100, name: 'S $assetId')
        .copyWith(emojis: emojis);

void main() {
  group('Document model', () {
    test('JSON round trip of every layer type and style', () {
      var d = docWithImage('a1');
      d = d
          .addLayer(const TextLayer(
              id: 't', name: 'Caption', text: 'Hola 👋 नमस्ते مرحبا',
              style: TextStyleSpec(curve: 40, backgroundKind: TextBackgroundKind.speechBubble)))
          .addLayer(const ShapeLayer(id: 's', name: 'Star', shape: ShapeKind.star))
          .addLayer(const DrawingLayer(id: 'd', name: 'Pen', width: 512, height: 512, strokes: [
            Stroke(points: [Vec2(1, 2), Vec2(3, 4)], color: Rgba.black, width: 4)
          ]))
          .copyWith(style: StylePreset.builtIns.firstWhere((p) => p.id == 'builtin.rainbow').style);
      final back = StickerDocument.fromJson(jsonDecode(jsonEncode(d.toJson())));
      expect(jsonEncode(back.toJson()), jsonEncode(d.toJson()));
      expect((back.layerById('t') as TextLayer).text, contains('नमस्ते'));
    });

    test('rejects documents from a newer schema', () {
      final j = docWithImage('x').toJson()..['schema'] = 99;
      expect(() => StickerDocument.fromJson(j), throwsFormatException);
    });

    test('layer add / duplicate / move / remove', () {
      var d = docWithImage('a');
      final id = d.layers.first.id;
      d = d.duplicateLayer(id, newId: 'dup');
      expect(d.layers.map((l) => l.id), [id, 'dup']);
      expect(d.layerById('dup')!.name, endsWith('copy'));
      d = d.moveLayer('dup', 0);
      expect(d.layers.first.id, 'dup');
      d = d.removeLayer('dup');
      expect(d.layers.length, 1);
    });

    test('history undo/redo and coalescing', () {
      final h = History<int>(0);
      h.push(1);
      h.push(2, coalesceKey: 'drag');
      h.push(3, coalesceKey: 'drag');
      expect(h.present, 3);
      expect(h.undo(), 1);
      expect(h.redo(), 3);
      h.undo();
      h.push(9);
      expect(h.canRedo, isFalse);
    });
  });

  group('Rendering', () {
    test('renders image layer fitted with outline, transparent corners', () {
      final asset = disc(200, 90);
      final doc = StickerOps.fromAsset(assetId: 'a', width: 200, height: 200);
      final out = const StickerRenderer()
          .render(doc, MapRenderInputs(assets: {'a': asset}));
      expect(out.width, 512);
      expect(out.alphaAt(256, 256), 255);
      expect(out.alphaAt(2, 2), 0);
      expect(out.hasTransparency, isTrue);
    });

    test('render at tray size scales effects', () {
      final doc = StickerOps.fromAsset(assetId: 'a', width: 200, height: 200);
      final out = const StickerRenderer().render(
          doc, MapRenderInputs(assets: {'a': disc(200, 90)}), const RenderOptions(size: 96));
      expect(out.width, 96);
      expect(out.alphaAt(48, 48), 255);
    });

    test('mask and circle crop are non-destructive', () {
      final asset = Raster.filled(100, 100, 255, 0, 0, 255);
      final mask = AlphaMask(100, 100);
      for (var x = 0; x < 50; x++) {
        for (var y = 0; y < 100; y++) {
          mask.data[y * 100 + x] = 0;
        }
      }
      var doc = StickerOps.fromAsset(assetId: 'a', width: 100, height: 100, style: StickerStyle.none);
      final l = doc.layers.first as ImageLayer;
      doc = doc.replaceLayer(l.copyWith(maskId: 'm', cropShape: CropShape.circle));
      final out = const StickerRenderer().render(
          doc, MapRenderInputs(assets: {'a': asset}, masks: {'m': mask}));
      expect(out.alphaAt(150, 256), 0); // left half masked
      expect(out.alphaAt(360, 256), 255); // right half visible
      expect(out.alphaAt(470, 30), 0); // circle corner clipped
      expect(asset.alphaAt(0, 0), 255); // source untouched
    });

    test('vector layers composite from host rasters', () {
      var doc = StickerDocument.create().copyWith(style: StickerStyle.none);
      doc = doc.addLayer(const ShapeLayer(id: 's', name: 'Box', shape: ShapeKind.rectangle,
          width: 100, height: 100));
      final out = const StickerRenderer().render(doc, MapRenderInputs(vectors: {
        's': VectorRaster(Raster.filled(200, 200, 0, 0, 255, 255), pixelRatio: 2),
      }));
      expect(out.alphaAt(256, 256), 255);
      expect(out.alphaAt(256 + 60, 256), 0);
      expect(out.pixels[(256 * 512 + 256) * 4 + 2], 255);
    });

    test('auto crop trims transparent whitespace', () {
      final src = Raster(200, 200);
      for (var y = 80; y < 120; y++) {
        for (var x = 50; x < 90; x++) {
          src.pixels[(y * 200 + x) * 4 + 3] = 255;
        }
      }
      var doc = StickerOps.fromAsset(assetId: 'a', width: 200, height: 200);
      doc = StickerOps.autoCrop(doc, doc.layers.first.id, src, null, padding: 0);
      final l = doc.layers.first as ImageLayer;
      expect(l.crop, const Rect2(50, 80, 40, 40));
      expect(l.transform.scale, greaterThan(5));
    });

    test('collage and variations', () {
      final c = StickerOps.collage([
        for (var i = 0; i < 4; i++) (assetId: 'a$i', width: 100, height: 50)
      ]);
      expect(c.layers.length, 4);
      final vs = StickerOps.variations(c, StylePreset.builtIns.take(3).toList());
      expect(vs.map((v) => v.id).toSet().length, 3);
    });
  });

  group('Pack + WhatsApp validation', () {
    final docs = {for (final id in ['a', 'b', 'c', 'd']) id: docWithImage(id)};

    StickerPack pack(List<String> ids) =>
        StickerPack.create(name: 'My pack', author: 'Me').copyWith(stickerIds: ids);

    test('pack ordering, replace, delete bump content version', () {
      var p = pack(['a', 'b', 'c']);
      final v = p.contentVersion;
      p = p.moveSticker('c', 0);
      expect(p.stickerIds, ['c', 'a', 'b']);
      p = p.replaceSticker('a', 'd').removeSticker('b');
      expect(p.stickerIds, ['c', 'd']);
      expect(p.contentVersion, v + 3);
      expect(p.addSticker('c').stickerIds.length, 2); // no duplicates
      final dup = p.duplicate(newName: 'Copy');
      expect(dup.id, isNot(p.id));
      expect(StickerPack.fromJson(jsonDecode(jsonEncode(p.toJson()))).stickerIds, p.stickerIds);
    });

    test('empty and too-small packs are errors', () {
      const ex = WhatsAppExporter();
      expect(ex.validatePack(pack([]), docs).has('empty_pack'), isTrue);
      expect(ex.validatePack(pack(['a', 'b']), docs).has('too_few_stickers'), isTrue);
      expect(ex.validatePack(pack(['a', 'b', 'c']), docs).canExport, isTrue);
    });

    test('metadata limits', () {
      const ex = WhatsAppExporter();
      final long = 'x' * 200;
      final r = ex.validatePack(
          pack(['a', 'b', 'c']).copyWith(name: long, author: '', publisherWebsite: 'ftp://x'),
          docs);
      expect(r.has('name_too_long'), isTrue);
      expect(r.has('missing_publisher'), isTrue);
      expect(r.has('bad_url'), isTrue);
    });

    test('too many stickers and emoji rules', () {
      const ex = WhatsAppExporter();
      final many = {for (var i = 0; i < 31; i++) 's$i': docWithImage('s$i')};
      expect(ex.validatePack(pack(many.keys.toList()), many).has('too_many_stickers'), isTrue);
      final e = {...docs, 'e': docWithImage('e', emojis: ['😀😃😄😁'])};
      expect(ex.validatePack(pack(['a', 'b', 'e']), e).has('too_many_emojis'), isTrue);
      final none = {...docs, 'n': docWithImage('n', emojis: [])};
      final r = ex.validatePack(pack(['a', 'b', 'n']), none);
      expect(r.has('no_emoji'), isTrue);
      expect(r.canExport, isTrue);
    });

    test('splitEmojis handles ZWJ and skin tones', () {
      expect(splitEmojis('👍🏽❤️👨‍👩‍👧'), hasLength(3));
    });

    test('build() renders, encodes and verifies a real pack', () {
      const ex = WhatsAppExporter();
      final asset = noisyPhoto(300, 300, noise: 30);
      final circleDocs = {
        for (final id in ['a', 'b', 'c'])
          id: docWithImage(id).copyWith(layers: [
            (docWithImage(id).layers.first as ImageLayer)
                .copyWith(cropShape: CropShape.circle, sourceWidth: 300, sourceHeight: 300)
          ])
      };
      var progress = 0;
      final bundle = ex.build(
        pack: pack(['a', 'b', 'c']),
        docs: circleDocs,
        render: (d, size) => const StickerRenderer().render(
            d, MapRenderInputs(assets: {d.layers.first is ImageLayer ? (d.layers.first as ImageLayer).assetId : '': asset}),
            RenderOptions(size: size)),
        onProgress: (d, t) => progress = d,
      );
      expect(progress, 4);
      expect(bundle.stickers, hasLength(3));
      for (final s in bundle.stickers) {
        expect(s.webp.length, lessThanOrEqualTo(WhatsAppRules.maxStaticStickerBytes));
        expect(WhatsAppExporter.validateStickerFile(s.webp, s.stickerId).where((i) => i.isError), isEmpty);
      }
      expect(bundle.trayPng.length, lessThanOrEqualTo(WhatsAppRules.maxTrayBytes));
      final contents = jsonDecode(utf8.decode(bundle.files()['contents.json']!)) as Map;
      final packJson = (contents['sticker_packs'] as List).single as Map;
      expect(packJson['tray_image_file'], 'tray.png');
      expect((packJson['stickers'] as List).length, 3);
      final ios = bundle.iosPasteboardJson();
      expect(base64Decode(ios['tray_image'] as String), bundle.trayPng);
    });

    test('validateStickerFile rejects wrong size and format', () {
      final wrong = const WebpLosslessEncoder().encode(disc(256, 100));
      expect(WhatsAppExporter.validateStickerFile(wrong, 'x').map((i) => i.code),
          contains('bad_dimensions'));
      expect(WhatsAppExporter.validateStickerFile(bytes([1, 2, 3]), 'x').map((i) => i.code),
          contains('bad_format'));
    });
  });
}
