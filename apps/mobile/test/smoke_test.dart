import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_mobile/main.dart';
import 'package:stickerx_mobile/screens/editor.dart';
import 'package:stickerx_mobile/screens/pack_editor.dart';
import 'package:stickerx_mobile/services/app_services.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

/// Renders the real mobile screens against a temporary library to catch
/// layout and runtime errors that the analyzer cannot see.
void main() {
  late Directory dir;
  late AppServices services;

  Future<void> setUpServices(WidgetTester tester) async {
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('sx_mobile');
      final lib = LibraryController(LibraryStore(Directory('${dir.path}/library')));
      await lib.load();
      final settings = AppSettings(File('${dir.path}/settings.json'));
      services = AppServices(lib, await RenderWorker.spawn(), VectorLayerRasterizer(), settings);
    });
  }

  Future<void> tearDownServices(WidgetTester tester) async {
    await tester.runAsync(() async {
      services.worker.dispose();
      await dir.delete(recursive: true);
    });
  }

  for (final size in const [Size(390, 844), Size(820, 1180)]) {
    testWidgets('home tabs render without errors at ${size.width.toInt()}px', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await setUpServices(tester);
      await tester.pumpWidget(StickerXMobileApp(services: services));
      await tester.pump();
      expect(find.text('Create. Customize. Stick.'), findsOneWidget);
      await tester.tap(find.text('Packs').last);
      await tester.pump();
      expect(find.textContaining('Group 3–30 stickers'), findsOneWidget);
      await tester.tap(find.text('Settings').last);
      await tester.pump();
      expect(find.text('Back up library'), findsOneWidget);
      await tearDownServices(tester);
    });
  }

  testWidgets('editor opens a text sticker and switches every panel', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await setUpServices(tester);
    var doc = StickerDocument.create(name: 'Smoke');
    doc = doc.addLayer(Elements.shape(ShapeKind.star));
    await tester.runAsync(() => services.library.saveSticker(doc));
    await tester.pumpWidget(MaterialApp(
      theme: buildSxTheme(Brightness.light, compact: false),
      home: EditorScreen(services: services, document: doc),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    for (final tab in ['Cut out', 'Style', 'Text', 'Add', 'Edit', 'Layers']) {
      await tester.tap(find.text(tab).last);
      await tester.pump();
    }
    expect(find.text('Star'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tearDownServices(tester);
  });

  testWidgets('pack editor shows validation for an empty pack', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await setUpServices(tester);
    final pack = (await tester.runAsync(() => services.library.createPack('Smoke pack')))!;
    await tester.pumpWidget(MaterialApp(
      theme: buildSxTheme(Brightness.dark, compact: false),
      home: PackEditorScreen(services: services, packId: pack.id),
    ));
    await tester.pump();
    expect(find.text('Add to WhatsApp'), findsOneWidget);
    expect(find.textContaining('issue'), findsWidgets);
    await tearDownServices(tester);
  });
}
