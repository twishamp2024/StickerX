import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:stickerx_core/stickerx_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late Directory tmp;
  late LibraryStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('stickerx_test');
    store = LibraryStore(Directory(p.join(tmp.path, 'lib')));
    await store.open();
  });
  tearDown(() => tmp.delete(recursive: true));

  test('import keeps original bytes and de-duplicates', () async {
    final png = img.encodePng(disc(64, 20).toImage());
    final a = await store.importImage(png, name: 'disc.png');
    expect(a.duplicate, isFalse);
    final again = await store.importImage(png);
    expect(again.duplicate, isTrue);
    expect(again.asset.id, a.asset.id);
    final original = File(p.join(store.root.path, a.asset.originalFile));
    expect(await original.readAsBytes(), png);
    final working = await store.loadAsset(a.asset.id);
    expect(working.width, 64);
  });

  test('corrupted import throws and stores nothing', () async {
    await expectLater(store.importImage(bytes([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])),
        throwsA(isA<ImportException>()));
    expect(await store.listAssets(), isEmpty);
  });

  test('save, reopen and edit documents and packs', () async {
    final a = await store.importImage(img.encodePng(disc(80, 30).toImage()));
    var doc = StickerOps.fromAsset(assetId: a.asset.id, width: 80, height: 80, name: 'Ünïcødé 名前 ${'long' * 40}');
    await store.saveDocument(doc);
    final pk = StickerPack.create(name: 'P', author: 'A').addSticker(doc.id);
    await store.savePack(pk);

    final reopened = LibraryStore(store.root);
    await reopened.open();
    final docs = await reopened.listDocuments();
    expect(docs.single.name, doc.name);
    doc = docs.single.copyWith(favorite: true);
    await reopened.saveDocument(doc);
    expect((await reopened.loadDocument(doc.id)).favorite, isTrue);
    expect((await reopened.listPacks()).single.stickerIds, [doc.id]);
  });

  test('masks round trip', () async {
    final m = AlphaMask(30, 20);
    m.data[5] = 17;
    final id = await store.saveMask(m);
    final back = await store.loadMask(id);
    expect(back.data, m.data);
  });

  test('interrupted writes leave previous file intact and tmp is cleaned', () async {
    final doc = StickerDocument.create(name: 'Safe');
    await store.saveDocument(doc);
    // Simulate a crash mid-write: stray temp file.
    await File(p.join(store.root.path, '.tmp', 'partial')).writeAsString('{garbage');
    final reopened = LibraryStore(store.root);
    await reopened.open();
    expect(await Directory(p.join(store.root.path, '.tmp')).list().isEmpty, isTrue);
    expect((await reopened.loadDocument(doc.id)).name, 'Safe');
  });

  test('project bundle export/import remaps ids', () async {
    final a = await store.importImage(img.encodePng(disc(50, 20).toImage()));
    final m = await store.saveMask(AlphaMask(50, 50));
    var doc = StickerOps.fromAsset(assetId: a.asset.id, width: 50, height: 50);
    doc = doc.replaceLayer((doc.layers.first as ImageLayer).copyWith(maskId: m));
    await store.saveDocument(doc);
    final pk = StickerPack.create(name: 'P', author: 'A').addSticker(doc.id);
    final zip = await store.exportProject([doc.id], packs: [pk]);

    final res = await store.importProject(zip);
    expect(res.documents, hasLength(1));
    expect(res.documents.single, isNot(doc.id));
    final imported = await store.loadDocument(res.documents.single);
    final layer = imported.layers.first as ImageLayer;
    expect(layer.assetId, isNot(a.asset.id));
    expect((await store.loadAsset(layer.assetId)).width, 50);
    expect(await store.loadMask(layer.maskId!), isA<AlphaMask>());
    final packs = await store.listPacks();
    expect(packs.single.stickerIds, [imported.id]);
  });

  test('backup and restore into a new library', () async {
    final a = await store.importImage(img.encodePng(disc(40, 10).toImage()));
    final doc = StickerOps.fromAsset(assetId: a.asset.id, width: 40, height: 40);
    await store.saveDocument(doc);
    final backup = File(p.join(tmp.path, 'backup.zip'));
    await store.backupTo(backup);

    final fresh = LibraryStore(Directory(p.join(tmp.path, 'restored')));
    await fresh.open();
    await fresh.restoreFrom(backup);
    expect((await fresh.listDocuments()).single.id, doc.id);
    expect((await fresh.loadAsset(a.asset.id)).width, 40);
  });

  test('garbage collection frees unreferenced assets only', () async {
    final keep = await store.importImage(img.encodePng(disc(40, 10).toImage()));
    await store.importImage(img.encodePng(disc(40, 15).toImage()));
    await store.saveDocument(StickerOps.fromAsset(assetId: keep.asset.id, width: 40, height: 40));
    final freed = await store.collectGarbage();
    expect(freed, greaterThan(0));
    expect((await store.listAssets()).map((a) => a.id), [keep.asset.id]);
    expect((await store.usage()).total, greaterThan(0));
  });
}
