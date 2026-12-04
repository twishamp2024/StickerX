import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import '../services/app_services.dart';
import 'home.dart';

/// Sticker preview & details: the real exported WebP shown in light and dark
/// chats, its size against the WhatsApp limit, metadata and sharing.
class PreviewScreen extends StatefulWidget {
  const PreviewScreen({super.key, required this.services, required this.documentId});
  final AppServices services;
  final String documentId;

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  Uint8List? _webp;
  Object? _error;
  late StickerDocument _doc;
  late final TextEditingController _name, _emojis, _alt, _tags;

  LibraryController get lib => widget.services.library;

  @override
  void initState() {
    super.initState();
    _doc = lib.sticker(widget.documentId)!;
    _name = TextEditingController(text: _doc.name);
    _emojis = TextEditingController(text: _doc.emojis.join());
    _alt = TextEditingController(text: _doc.accessibilityText);
    _tags = TextEditingController(text: _doc.tags.join(', '));
    _encode();
  }

  @override
  void dispose() {
    for (final c in [_name, _emojis, _alt, _tags]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _encode() async {
    setState(() {
      _webp = null;
      _error = null;
    });
    try {
      final b = await lib.exportStickerFile(_doc, rasterizer: widget.services.rasterizer);
      if (mounted) setState(() => _webp = b);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _saveMeta() async {
    _doc = _doc.copyWith(
      name: _name.text.trim().isEmpty ? _doc.name : _name.text.trim(),
      emojis: splitEmojis(_emojis.text).take(WhatsAppRules.maxEmojis).toList(),
      accessibilityText: _alt.text.trim(),
      tags: _tags.text.split(',').map((t) => t.trim()).where((t) => t.isNotEmpty).toList(),
    );
    await lib.saveSticker(_doc);
    await lib.stickerEdited(_doc.id);
  }

  Future<void> _share({required bool png}) async {
    final bytes = png
        ? await lib.exportStickerFile(_doc, png: true, rasterizer: widget.services.rasterizer)
        : _webp;
    if (bytes == null) return;
    final dir = await getTemporaryDirectory();
    final safe = _doc.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    final f = File(p.join(dir.path, '${safe.isEmpty ? 'sticker' : safe}.${png ? 'png' : 'webp'}'));
    await f.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: png ? 'image/png' : 'image/webp')]));
  }

  @override
  Widget build(BuildContext context) {
    final sx = context.sx;
    final webp = _webp;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _saveMeta();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Preview'),
          actions: [
            IconButton(
              tooltip: _doc.favorite ? 'Remove from favourites' : 'Add to favourites',
              icon: Icon(_doc.favorite ? Icons.star : Icons.star_border, color: _doc.favorite ? sx.sun : null),
              onPressed: () async {
                _doc = _doc.copyWith(favorite: !_doc.favorite);
                await lib.saveSticker(_doc);
                setState(() {});
              },
            ),
            PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'png':
                    await _share(png: true);
                  case 'duplicate':
                    final copy = await lib.duplicateSticker(_doc);
                    await lib.renderMissing(widget.services.worker, docs: [copy], rasterizer: widget.services.rasterizer);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Duplicated')));
                    }
                  case 'variations':
                    final vs = await lib.createVariations(_doc, StylePreset.builtIns.take(5).toList());
                    await lib.renderMissing(widget.services.worker, docs: vs, rasterizer: widget.services.rasterizer);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('Created ${vs.length} style variations')));
                    }
                  case 'delete':
                    if (await confirm(context, 'Delete this sticker?', 'It will be removed from every pack.')) {
                      await lib.deleteStickers([_doc.id]);
                      if (context.mounted) Navigator.of(context)..pop()..pop();
                    }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'png', child: Text('Share as PNG')),
                PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                PopupMenuItem(value: 'variations', child: Text('Make style variations')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (_error != null)
            Text('Could not export: $_error', style: TextStyle(color: sx.danger))
          else if (webp == null)
            const SizedBox(height: 240, child: Center(child: CircularProgressIndicator()))
          else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(SxRadius.card),
              child: Row(children: [
                Expanded(child: ChatPreview(image: MemoryImage(webp), stickerSize: 120)),
                Expanded(child: ChatPreview(image: MemoryImage(webp), dark: true, stickerSize: 120)),
              ]),
            ),
            const SizedBox(height: 12),
            _SizeRow(bytes: webp.length),
          ],
          const SectionHeader('Details'),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 12),
          TextField(
            controller: _emojis,
            decoration: const InputDecoration(
                labelText: 'Emoji (up to 3)', helperText: 'Helps people find the sticker in WhatsApp'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _alt,
            maxLength: WhatsAppRules.maxStaticAccessibilityLength,
            decoration: const InputDecoration(labelText: 'Description for screen readers'),
          ),
          TextField(controller: _tags, decoration: const InputDecoration(labelText: 'Tags (comma separated)')),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.ios_share),
                label: const Text('Share WebP'),
                onPressed: webp == null ? null : () => _share(png: false),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.library_add_outlined),
                label: const Text('Add to pack'),
                onPressed: () async {
                  await _saveMeta();
                  if (!context.mounted) return;
                  final pack = await pickPack(context, lib);
                  if (pack == null) return;
                  await lib.addToPack(pack, [_doc.id]);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Added to ${pack.name}')));
                  }
                },
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _SizeRow extends StatelessWidget {
  const _SizeRow({required this.bytes});
  final int bytes;

  @override
  Widget build(BuildContext context) {
    final ok = bytes <= WhatsAppRules.maxStaticStickerBytes;
    final sx = context.sx;
    return Row(children: [
      Icon(ok ? Icons.check_circle : Icons.error, size: 18, color: ok ? sx.mint : sx.danger),
      const SizedBox(width: 8),
      Expanded(
        child: Text('512 × 512 WebP · ${(bytes / 1024).toStringAsFixed(1)} KB of '
            '${WhatsAppRules.maxStaticStickerBytes ~/ 1024} KB'),
      ),
    ]);
  }
}
