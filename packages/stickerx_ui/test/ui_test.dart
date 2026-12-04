import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

Widget _app(Widget child, {Brightness b = Brightness.light}) => MaterialApp(
      theme: buildSxTheme(b, compact: true),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  test('themes expose StickerX tokens in light and dark', () {
    for (final b in Brightness.values) {
      final t = buildSxTheme(b, compact: false);
      expect(t.extension<SxColors>(), isNotNull);
      expect(t.colorScheme.primary, t.extension<SxColors>()!.violet);
    }
  });

  testWidgets('ValidationPill reflects errors, warnings and ready state', (tester) async {
    const err = ValidationIssue(IssueSeverity.error, 'too_few', 'Add at least 3 stickers');
    const warn = ValidationIssue(IssueSeverity.warning, 'no_emoji', 'Add emoji');
    await tester.pumpWidget(_app(const Column(children: [
      ValidationPill(ValidationReport([err, warn])),
      ValidationPill(ValidationReport([warn])),
      ValidationPill(ValidationReport([])),
    ])));
    expect(find.text('Fix 1 issue'), findsOneWidget);
    expect(find.text('1 warning'), findsOneWidget);
    expect(find.text('Ready to export'), findsOneWidget);
  });

  test('Elements factory creates distinct, centred-ish layers', () {
    final a = Elements.text('Hi');
    final b = Elements.shape(ShapeKind.heart);
    expect(a.id, isNot(b.id));
    expect(a.transform.position.x, 256);
    expect(shapeLabel(ShapeKind.ellipse), 'Circle');
  });

  testWidgets('editor panels drive the controller (undo/redo, layers, style)', (tester) async {
    final dir = await tester.runAsync(() => Directory.systemTemp.createTemp('sx_ui'));
    final store = LibraryStore(dir!);
    final worker = await tester.runAsync(RenderWorker.spawn);
    await tester.runAsync(store.open);
    var doc = StickerDocument.create(name: 'Test');
    doc = doc.addLayer(Elements.shape(ShapeKind.star)).addLayer(Elements.shape(ShapeKind.heart));
    final ed = EditorController(store: store, worker: worker!, document: doc);

    await tester.pumpWidget(_app(Column(children: [
      LayersPanel(editor: ed),
      StylePanel(editor: ed),
    ])));
    expect(find.text('Star'), findsOneWidget);
    expect(find.text('Heart'), findsOneWidget);

    // Applying a preset changes the style and is undoable.
    final before = ed.document.style;
    await tester.runAsync(() async {
      ed.applyPreset(StylePreset.builtIns.firstWhere((p) => p.style != before));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(ed.document.style, isNot(before));
    expect(ed.canUndo, isTrue);
    ed.undo();
    expect(ed.document.style, before);

    // Hiding a layer via the eye button.
    await tester.tap(find.byTooltip('Hide').first);
    await tester.pump();
    expect(ed.document.layers.where((l) => !l.visible), hasLength(1));

    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      worker.dispose();
      await dir.delete(recursive: true);
    });
    ed.dispose();
  });

  test('imports named only by a number get a readable name', () async {
    final dir = await Directory.systemTemp.createTemp('sx_ui_names');
    final lib = LibraryController(LibraryStore(dir));
    await lib.store.open();
    final png = img.encodePng(img.Image(width: 64, height: 64)..clear(img.ColorRgb8(200, 90, 20)));
    final r = await lib.importFiles([
      (name: '1000000034.jpg', bytes: png),
      (name: 'my_cat-photo.png', bytes: png),
    ]);
    expect(r.created.map((d) => d.name), ['Sticker 1', 'my cat photo']);
    await dir.delete(recursive: true);
  });

  test('VersionedFileImage changes cache identity when the file changes', () {
    final f = File('/tmp/thumb.png');
    final a = VersionedFileImage(f, DateTime.utc(2026, 1, 1));
    expect(a, VersionedFileImage(f, DateTime.utc(2026, 1, 1)));
    expect(a, isNot(VersionedFileImage(f, DateTime.utc(2026, 1, 2))));
  });
}
