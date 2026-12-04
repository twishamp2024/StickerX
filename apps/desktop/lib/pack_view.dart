import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import 'main.dart';

/// Desktop pack manager: metadata, ordering, tray icon, validation and
/// exports. WhatsApp Desktop offers no public API for third-party sticker
/// packs, so the desktop edition exports files and never pretends to add a
/// pack to WhatsApp directly.
class PackView extends StatefulWidget {
  const PackView({super.key, required this.services, required this.packId, required this.onOpenSticker, required this.onClosed});
  final DesktopServices services;
  final String packId;
  final ValueChanged<StickerDocument> onOpenSticker;
  final VoidCallback onClosed;

  @override
  State<PackView> createState() => _PackViewState();
}

class _PackViewState extends State<PackView> {
  bool _busy = false;

  LibraryController get lib => widget.services.library;
  StickerPack? get pack => lib.packs.where((x) => x.id == widget.packId).firstOrNull;

  Future<void> _edit(StickerPack Function(StickerPack) f) async {
    final pk = pack;
    if (pk != null) await lib.savePack(f(pk));
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _exportFolder(StickerPack pk) async {
    final dir = await getDirectoryPath(confirmButtonText: 'Export here');
    if (dir == null) return;
    setState(() => _busy = true);
    try {
      final bundle = await lib.buildWhatsAppBundle(pk, rasterizer: widget.services.rasterizer);
      final safe = pk.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
      final out = await LibraryController.writeBundleFolder(
          bundle, Directory(p.join(dir, safe.isEmpty ? bundle.identifier : safe)));
      final total = bundle.stickers.fold<int>(0, (a, s) => a + s.webp.length);
      _snack('Exported ${bundle.stickers.length} stickers (${(total / 1024).round()} KB) to ${out.path}');
    } on PackExportException catch (e) {
      _snack(e.report.errors.map((i) => i.message).join('\n'));
    } catch (e) {
      _snack('Export failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportProject(StickerPack pk) async {
    final loc = await getSaveLocation(
      suggestedName: '${pk.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim()}.stickerx',
      acceptedTypeGroups: const [XTypeGroup(label: 'StickerX', extensions: ['stickerx'])],
    );
    if (loc == null) return;
    final bytes = await lib.store.exportProject(pk.stickerIds, packs: [pk]);
    await File(loc.path).writeAsBytes(bytes, flush: true);
    _snack('Saved ${p.basename(loc.path)} — open it in StickerX Mobile to add the pack to WhatsApp');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final pk = pack;
        if (pk == null) return const Center(child: Text('Pack deleted.'));
        final report = lib.validate(pk);
        final iconId = pk.iconStickerId ?? (pk.stickerIds.isEmpty ? null : pk.stickerIds.first);
        final sx = context.sx;
        return ListView(padding: const EdgeInsets.all(24), children: [
          Row(children: [
            SizedBox(
              width: 72, height: 72,
              child: iconId == null ? const Icon(Icons.image_outlined) : StickerThumb(file: lib.store.thumbFile(iconId), size: 72),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TextFormField(
                  key: ValueKey('pn-${pk.id}'),
                  initialValue: pk.name,
                  style: Theme.of(context).textTheme.titleLarge,
                  maxLength: WhatsAppRules.maxNameLength,
                  decoration: const InputDecoration(labelText: 'Pack name', counterText: ''),
                  onFieldSubmitted: (v) => _edit((x) => x.copyWith(name: v.trim().isEmpty ? x.name : v.trim())),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  key: ValueKey('pa-${pk.id}'),
                  initialValue: pk.author,
                  maxLength: WhatsAppRules.maxPublisherLength,
                  decoration: const InputDecoration(labelText: 'Author / publisher', counterText: '',
                      helperText: 'Press Enter to save'),
                  onFieldSubmitted: (v) => _edit((x) => x.copyWith(author: v.trim())),
                ),
              ]),
            ),
            const SizedBox(width: 16),
            ValidationPill(report),
            IconButton(tooltip: 'Close', onPressed: widget.onClosed, icon: const Icon(Icons.close)),
          ]),
          SectionHeader('Stickers (${pk.stickerCount}/${WhatsAppRules.maxStickers})'),
          Text('Drag to reorder. Right-click a sticker for options. Add stickers from the library (right-click › Add to pack).',
              style: TextStyle(color: sx.textMuted, fontSize: 12)),
          const SizedBox(height: 8),
          SizedBox(
            height: 112,
            child: ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: pk.stickerIds.length,
              onReorderItem: (from, to) => _edit((x) => x.moveSticker(x.stickerIds[from], to)),
              itemBuilder: (context, i) {
                final id = pk.stickerIds[i];
                return Padding(
                  key: ValueKey(id),
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onDoubleTap: () {
                      final d = lib.sticker(id);
                      if (d != null) widget.onOpenSticker(d);
                    },
                    onSecondaryTapUp: (e) => _menu(pk, id, e.globalPosition),
                    child: Stack(children: [
                      StickerThumb(file: lib.store.thumbFile(id), size: 96, selected: id == iconId),
                      if (id == iconId)
                        Positioned(left: 4, bottom: 4, child: Icon(Icons.push_pin, size: 14, color: sx.violet)),
                    ]),
                  ),
                );
              },
            ),
          ),
          const SectionHeader('WhatsApp check'),
          ValidationList(report),
          const SectionHeader('Export'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: !report.canExport || _busy ? null : () => _exportFolder(pk),
              icon: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.folder_zip_outlined),
              label: Text(_busy ? (lib.job?.label ?? 'Exporting…') : 'Export WhatsApp-ready folder…'),
            ),
            OutlinedButton.icon(
              onPressed: () => _exportProject(pk),
              icon: const Icon(Icons.ios_share),
              label: const Text('Save .stickerx for StickerX Mobile…'),
            ),
            TextButton.icon(
              onPressed: () async {
                await lib.duplicatePack(pk);
                _snack('Pack duplicated');
              },
              icon: const Icon(Icons.copy_all_outlined),
              label: const Text('Duplicate'),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: sx.danger),
              onPressed: () async {
                await lib.deletePack(pk.id);
                widget.onClosed();
              },
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete pack'),
            ),
          ]),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: sx.surfaceAlt, borderRadius: BorderRadius.circular(SxRadius.button)),
            child: Text(
              'WhatsApp Desktop has no public way for other apps to add sticker packs. The folder export contains '
              '512×512 WebP stickers (≤100 KB each), a 96×96 tray icon and contents.json in the format used by '
              "WhatsApp's official sample apps. To add the pack to WhatsApp, open the .stickerx file in StickerX "
              'Mobile and tap “Add to WhatsApp”.',
              style: TextStyle(color: sx.textMuted, fontSize: 12),
            ),
          ),
        ]);
      },
    );
  }

  Future<void> _menu(StickerPack pk, String id, Offset at) async {
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: const [
        PopupMenuItem(value: 'open', child: Text('Edit sticker')),
        PopupMenuItem(value: 'icon', child: Text('Use as tray icon')),
        PopupMenuItem(value: 'remove', child: Text('Remove from pack')),
      ],
    );
    switch (v) {
      case 'open':
        final d = lib.sticker(id);
        if (d != null) widget.onOpenSticker(d);
      case 'icon':
        await _edit((x) => x.copyWith(iconStickerId: id, clearIconAsset: true));
      case 'remove':
        await _edit((x) => x.removeSticker(id));
    }
  }
}
