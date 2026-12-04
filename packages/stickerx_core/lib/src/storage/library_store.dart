import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../imaging/decode.dart';
import '../imaging/raster.dart';
import '../mask/alpha_mask.dart';
import '../model/document.dart';
import '../model/layers.dart';
import '../model/pack.dart';
import '../model/preset.dart';

/// Metadata of an imported source image.
class AssetRecord {
  AssetRecord({
    required this.id,
    required this.sha256,
    required this.format,
    required this.originalFile,
    required this.originalWidth,
    required this.originalHeight,
    required this.workingWidth,
    required this.workingHeight,
    required this.importedAt,
    this.displayName = '',
  });

  final String id;
  final String sha256;
  final String format;
  final String originalFile;
  final int originalWidth, originalHeight;
  final int workingWidth, workingHeight;
  final DateTime importedAt;
  final String displayName;

  Map<String, Object?> toJson() => {
        'id': id,
        'sha256': sha256,
        'format': format,
        'original': originalFile,
        'ow': originalWidth,
        'oh': originalHeight,
        'ww': workingWidth,
        'wh': workingHeight,
        'importedAt': importedAt.toIso8601String(),
        'name': displayName,
      };

  static AssetRecord fromJson(Object? j) {
    final m = j as Map<String, Object?>;
    return AssetRecord(
      id: m['id'] as String,
      sha256: m['sha256'] as String,
      format: m['format'] as String,
      originalFile: m['original'] as String,
      originalWidth: m['ow'] as int,
      originalHeight: m['oh'] as int,
      workingWidth: m['ww'] as int,
      workingHeight: m['wh'] as int,
      importedAt: DateTime.parse(m['importedAt'] as String),
      displayName: m['name'] as String? ?? '',
    );
  }
}

class ImportResult {
  ImportResult(this.asset, {this.duplicate = false});
  final AssetRecord asset;

  /// True when identical bytes were imported before; the existing asset is
  /// reused instead of storing a second copy.
  final bool duplicate;
}

class StorageUsage {
  StorageUsage(this.byCategory);
  final Map<String, int> byCategory;
  int get total => byCategory.values.fold(0, (a, b) => a + b);
}

/// The local StickerX library: a plain, inspectable directory tree with
/// atomic JSON writes. No database server, no network.
///
/// ```
/// <root>/
///   library.json              format marker + version
///   originals/<sha256>.<ext>  imported files, byte-for-byte, never modified
///   assets/<id>.json|.png     asset metadata + working proxy (≤ 2048 px)
///   masks/<id>.png            background-removal masks (grayscale)
///   stickers/<id>/document.json, render.png, thumb.png
///   packs/<id>.json
///   presets/<id>.json
///   fonts/  models/           user-imported fonts and optional AI models
///   .tmp/                     staging for atomic writes; cleaned on open
/// ```
///
/// A plain file tree was chosen over SQLite: the data set is small
/// (hundreds of documents), every record is read whole, users can back it up
/// by copying a folder, and crash safety comes from write-to-temp + rename.
class LibraryStore {
  LibraryStore(this.root, {this.decoder = const ImageDecoder()});

  final Directory root;
  final ImageDecoder decoder;

  static const formatVersion = 1;

  Directory _dir(String name) => Directory(p.join(root.path, name));
  File _file(String rel) => File(p.join(root.path, rel));

  Future<void> open() async {
    for (final d in [
      'originals', 'assets', 'masks', 'stickers', 'packs', 'presets',
      'fonts', 'models', '.tmp',
    ]) {
      await _dir(d).create(recursive: true);
    }
    // Leftovers in .tmp are from interrupted writes: the previous complete
    // file is still in place, so they are safe to drop.
    await for (final e in _dir('.tmp').list()) {
      await e.delete(recursive: true);
    }
    final marker = _file('library.json');
    if (await marker.exists()) {
      final m = jsonDecode(await marker.readAsString()) as Map<String, Object?>;
      final v = m['version'] as int? ?? 1;
      if (v > formatVersion) {
        throw StateError('This library was created by a newer StickerX.');
      }
    } else {
      await _writeJson('library.json', {
        'app': 'StickerX',
        'version': formatVersion,
        'created': DateTime.now().toUtc().toIso8601String(),
      });
    }
  }

  // ---------------------------------------------------------------- atomic IO

  Future<void> _writeBytes(String rel, List<int> bytes) async {
    final target = _file(rel);
    await target.parent.create(recursive: true);
    final tmp = File(p.join(root.path, '.tmp',
        '${DateTime.now().microsecondsSinceEpoch}_${math.Random().nextInt(1 << 30)}'));
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  }

  Future<void> _writeJson(String rel, Object json) => _writeBytes(
      rel, utf8.encode(const JsonEncoder.withIndent(' ').convert(json)));

  Future<Object?> _readJson(String rel) async =>
      jsonDecode(await _file(rel).readAsString());

  // ---------------------------------------------------------------- assets

  /// Imports an image file. Validates and decodes it (throws
  /// [ImportException]), keeps the original bytes untouched, and stores a
  /// working proxy for editing. Identical files are de-duplicated.
  Future<ImportResult> importImage(Uint8List bytes, {String name = ''}) async {
    final hash = sha256.convert(bytes).toString();
    final existing = await _findAssetByHash(hash);
    if (existing != null) return ImportResult(existing, duplicate: true);

    final decoded = decoder.decode(bytes); // throws on bad input
    final ext = decoded.format.name == 'jpeg' ? 'jpg' : decoded.format.name;
    final originalRel = p.join('originals', '$hash.$ext');
    if (!await _file(originalRel).exists()) {
      await _writeBytes(originalRel, bytes);
    }
    final id = Ids.next();
    await _writeBytes(p.join('assets', '$id.png'),
        img.encodePng(decoded.raster.toImage(), level: 1));
    final rec = AssetRecord(
      id: id,
      sha256: hash,
      format: decoded.format.name,
      originalFile: originalRel,
      originalWidth: decoded.originalWidth,
      originalHeight: decoded.originalHeight,
      workingWidth: decoded.raster.width,
      workingHeight: decoded.raster.height,
      importedAt: DateTime.now().toUtc(),
      displayName: name,
    );
    await _writeJson(p.join('assets', '$id.json'), rec.toJson());
    return ImportResult(rec);
  }

  Future<AssetRecord?> _findAssetByHash(String hash) async {
    for (final a in await listAssets()) {
      if (a.sha256 == hash) return a;
    }
    return null;
  }

  Future<List<AssetRecord>> listAssets() async {
    final out = <AssetRecord>[];
    await for (final f in _dir('assets').list()) {
      if (f is File && f.path.endsWith('.json')) {
        try {
          out.add(AssetRecord.fromJson(jsonDecode(await f.readAsString())));
        } on FormatException {
          // Skip a damaged record rather than failing the whole library.
        }
      }
    }
    out.sort((a, b) => b.importedAt.compareTo(a.importedAt));
    return out;
  }

  Future<AssetRecord> assetRecord(String id) async =>
      AssetRecord.fromJson(await _readJson(p.join('assets', '$id.json')));

  Future<Raster> loadAsset(String id) async {
    final bytes = await _file(p.join('assets', '$id.png')).readAsBytes();
    return Raster.fromImage(img.decodePng(bytes)!);
  }

  /// Stores a raster as a new asset (e.g. a rendered sticker reused as a
  /// layer, or a collage cell).
  Future<AssetRecord> addRasterAsset(Raster r, {String name = ''}) async {
    final png = img.encodePng(r.toImage(), level: 1);
    final res = await importImage(png, name: name);
    return res.asset;
  }

  // ---------------------------------------------------------------- masks

  Future<String> saveMask(AlphaMask m, {String? id}) async {
    final mid = id ?? Ids.next();
    final gray = img.Image(width: m.width, height: m.height, numChannels: 1);
    gray.getBytes().setAll(0, m.data);
    await _writeBytes(p.join('masks', '$mid.png'), img.encodePng(gray, level: 1));
    return mid;
  }

  Future<AlphaMask> loadMask(String id) async {
    final im = img.decodePng(await _file(p.join('masks', '$id.png')).readAsBytes())!;
    final m = AlphaMask.empty(im.width, im.height);
    for (var y = 0; y < im.height; y++) {
      for (var x = 0; x < im.width; x++) {
        m.data[y * im.width + x] = im.getPixel(x, y).r.toInt();
      }
    }
    return m;
  }

  // ---------------------------------------------------------------- stickers

  Future<void> saveDocument(StickerDocument d) =>
      _writeJson(p.join('stickers', d.id, 'document.json'), d.toJson());

  Future<StickerDocument> loadDocument(String id) async =>
      StickerDocument.fromJson(await _readJson(p.join('stickers', id, 'document.json')));

  Future<List<StickerDocument>> listDocuments() async {
    final out = <StickerDocument>[];
    await for (final d in _dir('stickers').list()) {
      if (d is! Directory) continue;
      final f = File(p.join(d.path, 'document.json'));
      if (!await f.exists()) continue;
      try {
        out.add(StickerDocument.fromJson(jsonDecode(await f.readAsString())));
      } on FormatException {
        // Damaged document: skipped, still on disk for manual recovery.
      }
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  Future<void> deleteDocument(String id) async {
    final d = Directory(p.join(root.path, 'stickers', id));
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Cached renders for galleries; regenerated whenever a document changes.
  Future<void> saveRender(String docId, Raster render, {Raster? thumb}) async {
    await _writeBytes(p.join('stickers', docId, 'render.png'),
        img.encodePng(render.toImage(), level: 3));
    if (thumb != null) {
      await _writeBytes(p.join('stickers', docId, 'thumb.png'),
          img.encodePng(thumb.toImage(), level: 3));
    }
  }

  File renderFile(String docId) => _file(p.join('stickers', docId, 'render.png'));
  File thumbFile(String docId) => _file(p.join('stickers', docId, 'thumb.png'));

  // ---------------------------------------------------------------- packs

  Future<void> savePack(StickerPack pk) =>
      _writeJson(p.join('packs', '${pk.id}.json'), pk.toJson());

  Future<List<StickerPack>> listPacks() async {
    final out = <StickerPack>[];
    await for (final f in _dir('packs').list()) {
      if (f is File && f.path.endsWith('.json')) {
        try {
          out.add(StickerPack.fromJson(jsonDecode(await f.readAsString())));
        } on FormatException {
          // skip damaged
        }
      }
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  Future<void> deletePack(String id) async {
    final f = _file(p.join('packs', '$id.json'));
    if (await f.exists()) await f.delete();
  }

  // ---------------------------------------------------------------- presets

  Future<void> savePreset(StylePreset preset) =>
      _writeJson(p.join('presets', '${preset.id}.json'), preset.toJson());

  Future<List<StylePreset>> listPresets() async {
    final out = <StylePreset>[];
    await for (final f in _dir('presets').list()) {
      if (f is File && f.path.endsWith('.json')) {
        out.add(StylePreset.fromJson(jsonDecode(await f.readAsString())));
      }
    }
    out.sort((a, b) => a.name.compareTo(b.name));
    return out;
  }

  Future<void> deletePreset(String id) async {
    final f = _file(p.join('presets', '$id.json'));
    if (await f.exists()) await f.delete();
  }

  // ------------------------------------------------------- bundles & backup

  /// Exports documents (and everything they reference) as a portable
  /// `.stickerx` project bundle (zip).
  Future<Uint8List> exportProject(Iterable<String> docIds,
      {Iterable<StickerPack> packs = const []}) async {
    final archive = Archive();
    void add(String name, List<int> bytes) =>
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
    add('stickerx-project.json',
        utf8.encode(jsonEncode({'app': 'StickerX', 'kind': 'project', 'version': 1})));
    final assetIds = <String>{}, maskIds = <String>{};
    for (final id in docIds) {
      final d = await loadDocument(id);
      add('stickers/$id.json', utf8.encode(jsonEncode(d.toJson())));
      for (final l in d.layers.whereType<ImageLayer>()) {
        assetIds.add(l.assetId);
        if (l.maskId != null) maskIds.add(l.maskId!);
      }
    }
    for (final a in assetIds) {
      add('assets/$a.json', await _file(p.join('assets', '$a.json')).readAsBytes());
      add('assets/$a.png', await _file(p.join('assets', '$a.png')).readAsBytes());
    }
    for (final m in maskIds) {
      add('masks/$m.png', await _file(p.join('masks', '$m.png')).readAsBytes());
    }
    for (final pk in packs) {
      add('packs/${pk.id}.json', utf8.encode(jsonEncode(pk.toJson())));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Imports a `.stickerx` bundle. All ids are remapped so importing the
  /// same bundle twice never overwrites existing work.
  Future<({List<String> documents, List<String> packs})> importProject(
      Uint8List zipBytes) async {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (_) {
      throw const ImportException('corrupt', 'This is not a valid StickerX project file.');
    }
    ArchiveFile? find(String n) => archive.findFile(n);
    if (find('stickerx-project.json') == null) {
      throw const ImportException('corrupt', 'This is not a StickerX project file.');
    }
    // Reject path traversal entries outright.
    for (final f in archive.files) {
      final n = p.normalize(f.name);
      if (p.isAbsolute(n) || n.startsWith('..')) {
        throw const ImportException('corrupt', 'Project file contains unsafe paths.');
      }
    }
    final idMap = <String, String>{};
    String remap(String id) => idMap.putIfAbsent(id, Ids.next);

    for (final f in archive.files.where((f) => f.name.startsWith('assets/') && f.name.endsWith('.json'))) {
      final rec = AssetRecord.fromJson(jsonDecode(utf8.decode(f.content as List<int>)));
      final png = find('assets/${rec.id}.png');
      if (png == null) continue;
      final nid = remap(rec.id);
      final pngBytes = png.content as List<int>;
      // Validate the image before accepting it.
      decoder.decode(Uint8List.fromList(pngBytes));
      await _writeBytes(p.join('assets', '$nid.png'), pngBytes);
      await _writeJson(p.join('assets', '$nid.json'),
          AssetRecord(
            id: nid,
            sha256: rec.sha256,
            format: rec.format,
            originalFile: rec.originalFile,
            originalWidth: rec.originalWidth,
            originalHeight: rec.originalHeight,
            workingWidth: rec.workingWidth,
            workingHeight: rec.workingHeight,
            importedAt: rec.importedAt,
            displayName: rec.displayName,
          ).toJson());
    }
    for (final f in archive.files.where((f) => f.name.startsWith('masks/'))) {
      final oid = p.basenameWithoutExtension(f.name);
      await _writeBytes(p.join('masks', '${remap(oid)}.png'), f.content as List<int>);
    }
    final docs = <String>[];
    for (final f in archive.files.where((f) => f.name.startsWith('stickers/'))) {
      final d = StickerDocument.fromJson(jsonDecode(utf8.decode(f.content as List<int>)));
      final nd = d.copyWith(
        id: remap(d.id),
        layers: [
          for (final l in d.layers)
            if (l is ImageLayer)
              l.copyWith(
                  id: Ids.next(),
                  assetId: remap(l.assetId),
                  maskId: l.maskId == null ? null : remap(l.maskId!))
            else
              l.copyBase(id: Ids.next())
        ],
      );
      await saveDocument(nd);
      docs.add(nd.id);
    }
    final packs = <String>[];
    for (final f in archive.files.where((f) => f.name.startsWith('packs/'))) {
      final pk = StickerPack.fromJson(jsonDecode(utf8.decode(f.content as List<int>)));
      final np = pk.copyWith(
        id: Ids.next(),
        stickerIds: [for (final s in pk.stickerIds) if (idMap.containsKey(s)) idMap[s]!],
        iconStickerId: pk.iconStickerId == null ? null : idMap[pk.iconStickerId],
        clearIconSticker: pk.iconStickerId != null && !idMap.containsKey(pk.iconStickerId),
        clearIconAsset: true,
      );
      await savePack(np);
      packs.add(np.id);
    }
    return (documents: docs, packs: packs);
  }

  /// Full library backup as a zip (excludes caches and temp files).
  Future<void> backupTo(File target) async {
    final archive = Archive();
    await for (final e in root.list(recursive: true)) {
      if (e is! File) continue;
      final rel = p.relative(e.path, from: root.path);
      if (rel.startsWith('.tmp') || rel.endsWith('render.png') || rel.endsWith('thumb.png')) {
        continue;
      }
      final bytes = await e.readAsBytes();
      archive.addFile(ArchiveFile(p.posix.joinAll(p.split(rel)), bytes.length, bytes));
    }
    final tmp = File('${target.path}.partial');
    await tmp.writeAsBytes(ZipEncoder().encode(archive), flush: true);
    await tmp.rename(target.path);
  }

  /// Restores a backup into this (empty or existing) library. Existing files
  /// with the same path are replaced.
  Future<void> restoreFrom(File backup) async {
    final archive = ZipDecoder().decodeBytes(await backup.readAsBytes());
    if (archive.findFile('library.json') == null) {
      throw const ImportException('corrupt', 'This is not a StickerX backup.');
    }
    for (final f in archive.files) {
      if (!f.isFile) continue;
      final n = p.normalize(f.name);
      if (p.isAbsolute(n) || n.startsWith('..')) continue;
      await _writeBytes(n, f.content as List<int>);
    }
  }

  // ---------------------------------------------------------- maintenance

  Future<StorageUsage> usage() async {
    final m = <String, int>{};
    await for (final e in root.list(recursive: true)) {
      if (e is! File) continue;
      final top = p.split(p.relative(e.path, from: root.path)).first;
      m[top] = (m[top] ?? 0) + await e.length();
    }
    return StorageUsage(m);
  }

  /// Deletes assets and masks no document references. Originals are kept
  /// unless [includeOriginals] is set. Returns bytes freed.
  Future<int> collectGarbage({bool includeOriginals = false}) async {
    final docs = await listDocuments();
    final used = <String>{for (final d in docs) ...d.referencedAssetIds};
    var freed = 0;
    final keptHashes = <String>{};
    for (final a in await listAssets()) {
      if (used.contains(a.id)) {
        keptHashes.add(a.sha256);
        continue;
      }
      for (final ext in ['png', 'json']) {
        final f = _file(p.join('assets', '${a.id}.$ext'));
        if (await f.exists()) {
          freed += await f.length();
          await f.delete();
        }
      }
    }
    await for (final f in _dir('masks').list()) {
      if (f is File && !used.contains(p.basenameWithoutExtension(f.path))) {
        freed += await f.length();
        await f.delete();
      }
    }
    if (includeOriginals) {
      await for (final f in _dir('originals').list()) {
        if (f is File && !keptHashes.contains(p.basenameWithoutExtension(f.path))) {
          freed += await f.length();
          await f.delete();
        }
      }
    }
    return freed;
  }
}
