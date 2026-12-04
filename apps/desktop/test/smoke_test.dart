import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_desktop/main.dart';
import 'package:stickerx_desktop/workspace.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

/// Renders the real desktop workspace against a temporary library.
void main() {
  testWidgets('workspace renders, opens a sticker and a pack', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    late Directory dir;
    late DesktopServices s;
    late StickerPack pack;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('sx_desktop');
      final lib = LibraryController(LibraryStore(Directory('${dir.path}/library')));
      await lib.load();
      final doc = StickerDocument.create(name: 'Smoke star').addLayer(Elements.shape(ShapeKind.star));
      await lib.saveSticker(doc);
      pack = await lib.createPack('Smoke pack');
      await lib.addToPack(pack, [doc.id]);
      s = DesktopServices(lib, await RenderWorker.spawn(), VectorLayerRasterizer());
    });

    await tester.pumpWidget(MaterialApp(
      theme: buildSxTheme(Brightness.light, compact: true),
      home: Workspace(services: s, themeMode: ValueNotifier(ThemeMode.light)),
    ));
    await tester.pump();
    expect(find.text('Create. Customize. Stick.'), findsOneWidget);

    // Open the sticker from the library grid.
    await tester.tap(find.byType(StickerThumb).first);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump();
    for (final tab in ['Style', 'Layer', 'Add', 'Cut out']) {
      await tester.tap(find.text(tab).last);
      await tester.pump();
    }
    expect(find.text('LAYERS'), findsWidgets);

    // Switch to packs and open the pack manager.
    await tester.tap(find.text('Packs').first);
    await tester.pump();
    await tester.tap(find.text('Smoke pack').first);
    await tester.pump();
    expect(find.text('Export WhatsApp-ready folder…'), findsOneWidget);
    expect(find.textContaining('WhatsApp Desktop has no public way'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      s.worker.dispose();
      await dir.delete(recursive: true);
    });
  });
}
