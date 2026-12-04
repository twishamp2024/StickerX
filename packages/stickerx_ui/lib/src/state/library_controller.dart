import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:stickerx_core/stickerx_core.dart';

import '../render/render_worker.dart';
import '../render/vector_rasterizer.dart';

/// Result of a batch import: what succeeded and why the rest failed.
class BatchImportResult {
  BatchImportResult(this.created, this.failures, this.duplicates);
  final List<StickerDocument> created;
  final Map<String, String> failures;
  final int duplicates;
}

/// Progress of a long-running job (import, export, batch effect).
class JobProgress {
  JobProgress(this.label, this.done, this.total);
  final String label;
  final int done;
  final int total;
  double get fraction => total == 0 ? 0 : done / total;
}

/// Library-wide state: stickers, packs, presets, imports and exports.
/// Shared by both StickerX editions.
class LibraryController extends ChangeNotifier {
  LibraryController(this.store);

  final LibraryStore store;

  List<StickerDocument> stickers = [];
  List<StickerPack> packs = [];
  List<StylePreset> userPresets = [];
  JobProgress? job;
  bool _cancelRequested = false;

  List<StylePreset> get presets => [...StylePreset.builtIns, ...userPresets];

  Future<void> load() async {
    await store.open();
    await reload();
  }

  Future<void> reload() async {
    stickers = await store.listDocuments();
    packs = await store.listPacks();
    userPresets = await store.listPresets();
    notifyListeners();
  }

  StickerDocument? sticker(String id) {
    for (final s in stickers) {
      if (s.id == id) return s;
    }
    return null;
  }

  Map<String, StickerDocument> get stickerMap => {for (final s in stickers) s.id: s};

  List<StickerDocument> get favorites => stickers.where((s) => s.favorite).toList();
  List<StickerDocument> get recent => stickers.take(12).toList();

  List<StickerDocument> search(String q) {
    final t = q.trim().toLowerCase();
    if (t.isEmpty) return stickers;
    return stickers
        .where((s) =>
            s.name.toLowerCase().contains(t) ||
            s.tags.any((g) => g.toLowerCase().contains(t)) ||
            s.emojis.any((e) => e.contains(t)))
        .toList();
  }

  void cancelJob() => _cancelRequested = true;

  void _progress(String label, int done, int total) {
    job = JobProgress(label, done, total);
    notifyListeners();
  }

  // ---------------------------------------------------------------- import

  /// Imports files and creates one sticker per image, off the UI isolate.
  /// Bad files are reported, never fatal.
  Future<BatchImportResult> importFiles(List<({String name, Uint8List bytes})> files,
      {StickerStyle style = StickerStyle.classic, bool autoRemovePlainBackground = false}) async {
    final created = <StickerDocument>[];
    final failures = <String, String>{};
    var dups = 0;
    _cancelRequested = false;
    final root = store.root.path;
    for (final (i, f) in files.indexed) {
      if (_cancelRequested) break;
      _progress('Importing ${f.name}', i, files.length);
      try {
        final bytes = f.bytes;
        final name = f.name;
        // Decode + write in a background isolate: large photos never block UI.
        final res = await Isolate.run(() async {
          final s = LibraryStore(Directory(root));
          final r = await s.importImage(bytes, name: name);
          String? maskId;
          if (autoRemovePlainBackground) {
            final src = await s.loadAsset(r.asset.id);
            final keep = removeUniformBackground(src);
            if (keep != null) maskId = await s.saveMask(keep);
          }
          return (r.asset.toJson(), r.duplicate, maskId);
        });
        final asset = AssetRecord.fromJson(res.$1);
        if (res.$2) dups++;
        var doc = StickerOps.fromAsset(
          assetId: asset.id,
          width: asset.workingWidth,
          height: asset.workingHeight,
          name: _niceName(name, fallback: 'Sticker ${stickers.length + created.length + 1}'),
          style: style,
        );
        if (res.$3 != null) {
          final l = doc.layers.first as ImageLayer;
          doc = doc.replaceLayer(l.copyWith(maskId: res.$3));
          final src = await store.loadAsset(asset.id);
          final mask = await store.loadMask(res.$3!);
          doc = StickerOps.autoCrop(doc, l.id, src, mask);
        }
        await store.saveDocument(doc);
        created.add(doc);
      } on ImportException catch (e) {
        failures[f.name] = e.message;
      } catch (e) {
        failures[f.name] = 'Could not import: $e';
      }
    }
    job = null;
    await reload();
    return BatchImportResult(created, failures, dups);
  }

  /// Turns a file name into a sticker name. Names with no words in them
  /// (empty, or bare numbers such as the media ids Android's photo picker
  /// hands out, e.g. `1000000034.jpg`) fall back to [fallback].
  static String _niceName(String file, {String fallback = 'Sticker'}) {
    final base = file.split(RegExp(r'[\\/]')).last;
    final dot = base.lastIndexOf('.');
    final n = (dot > 0 ? base.substring(0, dot) : base).replaceAll(RegExp(r'[_-]+'), ' ').trim();
    if (n.isEmpty || RegExp(r'^[\d\s]+$').hasMatch(n)) return fallback;
    return n.length > 60 ? '${n.substring(0, 60)}…' : n;
  }

  /// Renders gallery images (512 px + 192 px thumb) for documents that
  /// have none yet, e.g. right after a batch import.
  Future<void> renderMissing(RenderWorker worker,
      {Iterable<StickerDocument>? docs, VectorLayerRasterizer? rasterizer, bool force = false}) async {
    final r = rasterizer ?? VectorLayerRasterizer();
    final list = (docs ?? stickers).toList();
    var changed = false;
    for (final d in list) {
      if (!force && await store.thumbFile(d.id).exists()) continue;
      try {
        for (final l in d.layers.whereType<ImageLayer>()) {
          worker.putAsset(l.assetId, await store.loadAsset(l.assetId));
          if (l.maskId != null) worker.putMask(l.maskId!, await store.loadMask(l.maskId!));
        }
        final vectors = await rasterizeVectorLayers(r, d);
        vectors.forEach(worker.putVector);
        final full = await worker.render(d);
        final thumb = await worker.render(d, size: 192);
        await store.saveRender(d.id, full, thumb: thumb);
        changed = true;
      } catch (_) {
        // A sticker whose source is missing keeps the placeholder thumb.
      }
    }
    if (changed) notifyListeners();
  }

  // -------------------------------------------------------------- stickers

  Future<void> saveSticker(StickerDocument d) async {
    await store.saveDocument(d);
    await reload();
  }

  Future<void> toggleFavorite(StickerDocument d) =>
      saveSticker(d.copyWith(favorite: !d.favorite));

  Future<StickerDocument> duplicateSticker(StickerDocument d) async {
    final copy = StickerOps.duplicate(d);
    await store.saveDocument(copy);
    await reload();
    return copy;
  }

  /// Deletes stickers and removes them from every pack.
  Future<void> deleteStickers(Iterable<String> ids) async {
    final set = ids.toSet();
    for (final id in set) {
      await store.deleteDocument(id);
    }
    for (final p in packs) {
      if (p.stickerIds.any(set.contains)) {
        var np = p;
        for (final id in set) {
          np = np.removeSticker(id);
        }
        await store.savePack(np);
      }
    }
    await reload();
  }

  /// Applies a preset to many stickers at once (batch effects).
  Future<void> applyPresetToMany(StylePreset preset, Iterable<String> ids) async {
    final list = ids.toList();
    for (final (i, id) in list.indexed) {
      _progress('Applying ${preset.name}', i, list.length);
      final d = sticker(id);
      if (d != null) await store.saveDocument(preset.applyTo(d));
    }
    job = null;
    await _bumpPacksContaining(list);
    await reload();
  }

  Future<List<StickerDocument>> createVariations(StickerDocument d, List<StylePreset> ps) async {
    final vs = StickerOps.variations(d, ps);
    for (final v in vs) {
      await store.saveDocument(v);
    }
    await reload();
    return vs;
  }

  Future<void> _bumpPacksContaining(List<String> ids) async {
    for (final p in packs) {
      if (p.stickerIds.any(ids.contains)) await store.savePack(p.bumpVersion());
    }
  }

  /// Call after a sticker was edited so packs refresh in messaging apps.
  Future<void> stickerEdited(String id) async {
    await _bumpPacksContaining([id]);
    await reload();
  }

  // ----------------------------------------------------------------- packs

  Future<StickerPack> createPack(String name, {String author = ''}) async {
    final p = StickerPack.create(name: name, author: author);
    await store.savePack(p);
    await reload();
    return p;
  }

  Future<void> savePack(StickerPack p) async {
    await store.savePack(p.copyWith(updatedAt: DateTime.now().toUtc()));
    await reload();
  }

  Future<void> deletePack(String id) async {
    await store.deletePack(id);
    await reload();
  }

  Future<StickerPack> duplicatePack(StickerPack p) async {
    final d = p.duplicate(newName: '${p.name} copy');
    await store.savePack(d);
    await reload();
    return d;
  }

  Future<void> addToPack(StickerPack p, Iterable<String> stickerIds) async {
    var np = p;
    for (final id in stickerIds) {
      np = np.addSticker(id);
    }
    await savePack(np);
  }

  ValidationReport validate(StickerPack p) =>
      const WhatsAppExporter().validatePack(p, stickerMap);

  // ---------------------------------------------------------------- presets

  Future<void> savePreset(StylePreset p) async {
    await store.savePreset(p);
    await reload();
  }

  Future<void> deletePreset(String id) async {
    await store.deletePreset(id);
    await reload();
  }

  // ----------------------------------------------------------------- export

  /// Builds a verified WhatsApp bundle. Vector layers are rasterized on the
  /// UI isolate (they need the text engine); everything else — rendering,
  /// encoding, size budgeting and verification — runs in a background
  /// isolate.
  Future<WhatsAppPackBundle> buildWhatsAppBundle(StickerPack pack,
      {VectorLayerRasterizer? rasterizer}) async {
    final r = rasterizer ?? VectorLayerRasterizer();
    final docs = {for (final id in pack.stickerIds) if (sticker(id) != null) id: sticker(id)!};
    _progress('Preparing ${pack.name}', 0, docs.length + 1);
    final vectors = <String, VectorRaster>{};
    for (final d in docs.values) {
      vectors.addAll(await rasterizeVectorLayers(r, d));
    }
    final root = store.root.path;
    Raster? customTray;
    if (pack.iconAssetId != null) customTray = await store.loadAsset(pack.iconAssetId!);
    _progress('Encoding ${pack.name}', 0, docs.length + 1);
    try {
      return await Isolate.run(() async {
        final s = LibraryStore(Directory(root));
        final inputs = MapRenderInputs(vectors: vectors);
        for (final d in docs.values) {
          for (final l in d.layers.whereType<ImageLayer>()) {
            inputs.assets[l.assetId] ??= await s.loadAsset(l.assetId);
            if (l.maskId != null) inputs.masks[l.maskId!] ??= await s.loadMask(l.maskId!);
          }
        }
        return const WhatsAppExporter().build(
          pack: pack,
          docs: docs,
          customTray: customTray,
          render: (d, size) =>
              const StickerRenderer().render(d, inputs, RenderOptions(size: size)),
        );
      });
    } finally {
      job = null;
      notifyListeners();
    }
  }

  /// Writes a bundle as a folder (contents.json + WebP + tray) atomically:
  /// files go to `<dir>.partial` first, then the folder is renamed, so an
  /// interrupted export never leaves a half-written pack behind.
  static Future<Directory> writeBundleFolder(WhatsAppPackBundle b, Directory target) async {
    final partial = Directory('${target.path}.partial');
    if (await partial.exists()) await partial.delete(recursive: true);
    await partial.create(recursive: true);
    for (final e in b.files().entries) {
      await File('${partial.path}${Platform.pathSeparator}${e.key}').writeAsBytes(e.value, flush: true);
    }
    if (await target.exists()) await target.delete(recursive: true);
    return partial.rename(target.path);
  }

  /// Renders one sticker to export-ready bytes (WebP ≤ 100 KB, or PNG).
  Future<Uint8List> exportStickerFile(StickerDocument d,
      {bool png = false, VectorLayerRasterizer? rasterizer}) async {
    final vectors = await rasterizeVectorLayers(rasterizer ?? VectorLayerRasterizer(), d);
    final root = store.root.path;
    return Isolate.run(() async {
      final s = LibraryStore(Directory(root));
      final inputs = MapRenderInputs(vectors: vectors);
      for (final l in d.layers.whereType<ImageLayer>()) {
        inputs.assets[l.assetId] = await s.loadAsset(l.assetId);
        if (l.maskId != null) inputs.masks[l.maskId!] = await s.loadMask(l.maskId!);
      }
      final r = const StickerRenderer().render(d, inputs);
      return png
          ? const StickerEncoder().encodePng(r, maxBytes: 1 << 30).bytes
          : const StickerEncoder()
              .encodeWebp(r, maxBytes: WhatsAppRules.maxStaticStickerBytes)
              .bytes;
    });
  }
}
