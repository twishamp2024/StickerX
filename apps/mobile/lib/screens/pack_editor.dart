import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import '../services/app_services.dart';
import '../services/platform_channels.dart';
import 'home.dart';

/// Pack editor: metadata, ordering, tray icon, validation and export.
class PackEditorScreen extends StatefulWidget {
  const PackEditorScreen({super.key, required this.services, required this.packId});
  final AppServices services;
  final String packId;

  @override
  State<PackEditorScreen> createState() => _PackEditorScreenState();
}

class _PackEditorScreenState extends State<PackEditorScreen> {
  final _wa = WhatsAppBridge();
  bool _busy = false;
  Map<String, bool> _status = {};

  LibraryController get lib => widget.services.library;
  StickerPack? get pack => lib.packs.where((x) => x.id == widget.packId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    final pk = pack;
    if (pk == null) return;
    final st = await _wa.status(WhatsAppExporter.identifierFor(pk));
    if (mounted) setState(() => _status = st);
  }

  Future<void> _edit(StickerPack Function(StickerPack) f) async {
    final pk = pack;
    if (pk != null) await lib.savePack(f(pk));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final pk = pack;
        if (pk == null) return const Scaffold(body: Center(child: Text('Pack deleted.')));
        final report = lib.validate(pk);
        final iconId = pk.iconStickerId ?? (pk.stickerIds.isEmpty ? null : pk.stickerIds.first);
        return Scaffold(
          appBar: AppBar(
            title: Text(pk.name),
            actions: [
              PopupMenuButton<String>(
                onSelected: (v) => _menu(v, pk),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'duplicate', child: Text('Duplicate pack')),
                  PopupMenuItem(value: 'share', child: Text('Share pack file (.stickerx)')),
                  PopupMenuItem(value: 'delete', child: Text('Delete pack')),
                ],
              ),
            ],
          ),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 120), children: [
            Row(children: [
              SizedBox(
                width: 72,
                height: 72,
                child: iconId == null
                    ? const Icon(Icons.image_outlined)
                    : StickerThumb(file: lib.store.thumbFile(iconId), size: 72),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(pk.name, style: Theme.of(context).textTheme.titleMedium),
                  Text(pk.author.isEmpty ? 'No author yet' : pk.author,
                      style: TextStyle(color: context.sx.textMuted)),
                  const SizedBox(height: 6),
                  ValidationPill(report),
                ]),
              ),
            ]),
            const SizedBox(height: 16),
            TextFormField(
              key: ValueKey('author-${pk.id}'),
              initialValue: pk.author,
              maxLength: WhatsAppRules.maxPublisherLength,
              decoration: const InputDecoration(labelText: 'Author / publisher'),
              onFieldSubmitted: (v) => _edit((x) => x.copyWith(author: v.trim())),
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
              onChanged: (v) => _authorDraft = v,
            ),
            SectionHeader('Stickers (${pk.stickerCount}/${WhatsAppRules.maxStickers})',
                trailing: TextButton.icon(
                  onPressed: () => _addStickers(pk),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add'),
                )),
            Text('Long-press and drag to reorder. Tap a sticker for options.',
                style: TextStyle(color: context.sx.textMuted, fontSize: 12)),
            const SizedBox(height: 8),
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: pk.stickerIds.length,
              onReorderItem: (from, to) => _edit((x) => x.moveSticker(x.stickerIds[from], to)),
              itemBuilder: (context, i) {
                final id = pk.stickerIds[i];
                final d = lib.sticker(id);
                return ListTile(
                  key: ValueKey(id),
                  contentPadding: EdgeInsets.zero,
                  leading: SizedBox(width: 52, height: 52, child: StickerThumb(file: lib.store.thumbFile(id), size: 52)),
                  title: Text(d?.name ?? 'Missing sticker'),
                  subtitle: Text([
                    if (d != null && d.emojis.isNotEmpty) d.emojis.join(' '),
                    if (id == iconId) 'Tray icon',
                  ].join(' · ')),
                  onTap: () => _stickerMenu(pk, id),
                );
              },
            ),
            const SectionHeader('WhatsApp check'),
            ValidationList(report),
            if (_status['consumerAdded'] == true || _status['businessAdded'] == true)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('This pack is already in WhatsApp. Adding it again updates it.',
                    style: TextStyle(color: context.sx.textMuted)),
              ),
          ]),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                icon: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send_rounded),
                label: Text(_busy ? (lib.job?.label ?? 'Preparing…') : 'Add to WhatsApp'),
                onPressed: !report.canExport || _busy ? null : () => _addToWhatsApp(pk),
              ),
            ),
          ),
        );
      },
    );
  }

  String? _authorDraft;

  @override
  void deactivate() {
    final d = _authorDraft;
    if (d != null && pack != null && d.trim() != pack!.author) {
      _edit((x) => x.copyWith(author: d.trim()));
    }
    super.deactivate();
  }

  Future<void> _addToWhatsApp(StickerPack pk) async {
    setState(() => _busy = true);
    try {
      final bundle = await lib.buildWhatsAppBundle(pk, rasterizer: widget.services.rasterizer);
      final r = await _wa.add(bundle);
      if (!mounted) return;
      final msg = r.ok
          ? 'Added to WhatsApp'
          : r.cancelled
              ? 'Not added'
              : 'WhatsApp did not add the pack: ${r.error ?? 'unknown reason'}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await _refreshStatus();
    } on PackExportException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.report.errors.map((i) => i.message).join('\n'))));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addStickers(StickerPack pk) async {
    final chosen = <String>{};
    final ids = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SizedBox(
          height: MediaQuery.sizeOf(c).height * 0.7,
          child: Column(children: [
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 110, mainAxisSpacing: 8, crossAxisSpacing: 8),
                itemCount: lib.stickers.length,
                itemBuilder: (c, i) {
                  final d = lib.stickers[i];
                  final inPack = pk.stickerIds.contains(d.id);
                  return GestureDetector(
                    onTap: inPack ? null : () => set(() => chosen.contains(d.id) ? chosen.remove(d.id) : chosen.add(d.id)),
                    child: Opacity(
                      opacity: inPack ? 0.35 : 1,
                      child: StickerThumb(file: lib.store.thumbFile(d.id), selected: chosen.contains(d.id)),
                    ),
                  );
                },
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: chosen.isEmpty ? null : () => Navigator.pop(c, chosen),
                  child: Text('Add ${chosen.length}'),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
    if (ids != null) await lib.addToPack(pk, ids);
  }

  Future<void> _stickerMenu(StickerPack pk, String id) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Edit sticker'), onTap: () => Navigator.pop(c, 'edit')),
          ListTile(leading: const Icon(Icons.image_outlined), title: const Text('Use as tray icon'), onTap: () => Navigator.pop(c, 'icon')),
          ListTile(leading: const Icon(Icons.remove_circle_outline), title: const Text('Remove from pack'), onTap: () => Navigator.pop(c, 'remove')),
        ]),
      ),
    );
    switch (v) {
      case 'edit':
        final d = lib.sticker(id);
        if (d != null && mounted) await openEditor(context, widget.services, d);
      case 'icon':
        await _edit((x) => x.copyWith(iconStickerId: id, clearIconAsset: true));
      case 'remove':
        await _edit((x) => x.removeSticker(id));
    }
  }

  Future<void> _menu(String v, StickerPack pk) async {
    switch (v) {
      case 'rename':
        final name = await promptText(context, title: 'Rename pack', initial: pk.name);
        if (name != null && name.trim().isNotEmpty) await _edit((x) => x.copyWith(name: name.trim()));
      case 'duplicate':
        await lib.duplicatePack(pk);
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pack duplicated')));
      case 'share':
        final bytes = await lib.store.exportProject(pk.stickerIds, packs: [pk]);
        final dir = await getTemporaryDirectory();
        final safe = pk.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
        final f = File(p.join(dir.path, '${safe.isEmpty ? 'pack' : safe}.stickerx'));
        await f.writeAsBytes(bytes, flush: true);
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/zip')]));
      case 'delete':
        if (!mounted) return;
        if (await confirm(context, 'Delete “${pk.name}”?', 'The stickers stay in your library.')) {
          final id = WhatsAppExporter.identifierFor(pk);
          await _wa.unpublish(id);
          await lib.deletePack(pk.id);
          if (mounted) Navigator.pop(context);
        }
    }
  }
}
