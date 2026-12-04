import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import '../services/app_services.dart';
import '../services/platform_channels.dart';
import 'editor.dart';
import 'pack_editor.dart';
import 'settings.dart';

/// Home: sticker library, packs and settings, with a Create button.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.services});
  final AppServices services;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  late final ShareInBridge _shareIn;

  AppServices get s => widget.services;
  LibraryController get lib => s.library;

  @override
  void initState() {
    super.initState();
    _shareIn = ShareInBridge((files, skipped) async {
      final items = <({String name, Uint8List bytes})>[];
      for (final f in files) {
        items.add((name: 'Shared image', bytes: await f.readAsBytes()));
        await f.delete().catchError((_) => f);
      }
      if (!mounted) return;
      if (skipped > 0) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(skipped == 1
              ? 'One shared item could not be opened (not an image, or access was not granted).'
              : '$skipped shared items could not be opened (not images, or access was not granted).'),
        ));
      }
      if (items.isNotEmpty) await importAndOpen(context, s, items);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shareIn.drain();
      lib.renderMissing(s.worker, rasterizer: s.rasterizer);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(index: _tab, children: [
          StickersTab(services: s),
          PacksTab(services: s),
          SettingsScreen(services: s),
        ]),
      ),
      floatingActionButton: _tab == 2
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _tab == 0 ? showCreateSheet(context, s) : _newPack(),
              icon: const Icon(Icons.add),
              label: Text(_tab == 0 ? 'Create' : 'New pack'),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.emoji_emotions_outlined), selectedIcon: Icon(Icons.emoji_emotions), label: 'Stickers'),
          NavigationDestination(icon: Icon(Icons.collections_bookmark_outlined), selectedIcon: Icon(Icons.collections_bookmark), label: 'Packs'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }

  Future<void> _newPack() async {
    final name = await promptText(context, title: 'New pack', hint: 'Pack name', action: 'Create');
    if (name == null || name.trim().isEmpty) return;
    final p = await lib.createPack(name.trim(), author: s.settings.defaultAuthor);
    if (mounted) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => PackEditorScreen(services: s, packId: p.id)));
    }
  }
}

// ================================================================ create

Future<void> showCreateSheet(BuildContext context, AppServices s) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: const Text('From gallery'),
          subtitle: const Text('Pick one or more photos'),
          onTap: () => Navigator.pop(c, 'gallery'),
        ),
        ListTile(
          leading: const Icon(Icons.photo_camera_outlined),
          title: const Text('Take a photo'),
          onTap: () => Navigator.pop(c, 'camera'),
        ),
        ListTile(
          leading: const Icon(Icons.text_fields),
          title: const Text('Text sticker'),
          subtitle: const Text('Start from an empty canvas'),
          onTap: () => Navigator.pop(c, 'blank'),
        ),
      ]),
    ),
  );
  if (choice == null || !context.mounted) return;
  final picker = ImagePicker();
  try {
    switch (choice) {
      case 'gallery':
        final files = await picker.pickMultiImage(requestFullMetadata: false);
        if (files.isEmpty || !context.mounted) return;
        final items = [for (final f in files) (name: f.name, bytes: await f.readAsBytes())];
        if (context.mounted) await importAndOpen(context, s, items);
      case 'camera':
        final f = await picker.pickImage(source: ImageSource.camera, requestFullMetadata: false);
        if (f == null) return;
        final bytes = await f.readAsBytes();
        if (context.mounted) await importAndOpen(context, s, [(name: 'Photo', bytes: bytes)]);
      case 'blank':
        var doc = StickerDocument.create(name: 'Text sticker');
        final t = Elements.text('Hello!');
        doc = doc.addLayer(t.copyBase(transform: t.transform.copyWith(position: const Vec2(256, 256))));
        await s.library.saveSticker(doc);
        if (context.mounted) await openEditor(context, s, doc);
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not open the picture: $e')));
    }
  }
}

/// Imports images with a progress dialog; opens the editor for a single
/// image and reports anything that failed.
Future<void> importAndOpen(BuildContext context, AppServices s, List<({String name, Uint8List bytes})> items) async {
  final lib = s.library;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => ListenableBuilder(
      listenable: lib,
      builder: (c, _) => AlertDialog(
        title: const Text('Importing'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LinearProgressIndicator(value: lib.job?.fraction),
          const SizedBox(height: 12),
          Text(lib.job?.label ?? 'Preparing…', maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
        actions: [TextButton(onPressed: lib.cancelJob, child: const Text('Stop'))],
      ),
    ),
  );
  final result = await lib.importFiles(items, autoRemovePlainBackground: s.settings.autoRemovePlainBackground);
  await lib.renderMissing(s.worker, docs: result.created, rasterizer: s.rasterizer);
  if (!context.mounted) return;
  Navigator.pop(context);
  if (result.failures.isNotEmpty) {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${result.failures.length} file${result.failures.length == 1 ? '' : 's'} not imported'),
        content: SingleChildScrollView(
          child: Text([for (final e in result.failures.entries) '• ${e.key}: ${e.value}'].join('\n')),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
  }
  if (!context.mounted) return;
  if (result.created.length == 1) {
    await openEditor(context, s, result.created.first);
  } else if (result.created.isNotEmpty) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Created ${result.created.length} stickers')));
  }
}

Future<void> openEditor(BuildContext context, AppServices s, StickerDocument doc) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => EditorScreen(services: s, document: doc)));

// ============================================================== stickers

class StickersTab extends StatefulWidget {
  const StickersTab({super.key, required this.services});
  final AppServices services;

  @override
  State<StickersTab> createState() => _StickersTabState();
}

class _StickersTabState extends State<StickersTab> {
  String _query = '';
  bool _favoritesOnly = false;
  final _selected = <String>{};

  AppServices get s => widget.services;
  LibraryController get lib => s.library;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        var items = lib.search(_query);
        if (_favoritesOnly) items = items.where((d) => d.favorite).toList();
        final selecting = _selected.isNotEmpty;
        return CustomScrollView(slivers: [
          SliverAppBar(
            floating: true,
            title: selecting ? Text('${_selected.length} selected') : const SxLogo(size: 26),
            leading: selecting
                ? IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_selected.clear))
                : null,
            actions: selecting ? _selectionActions(context) : null,
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: Row(children: [
                Expanded(
                  child: TextField(
                    decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search), hintText: 'Search stickers, tags, emoji'),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Icon(Icons.star, size: 18),
                  selected: _favoritesOnly,
                  tooltip: 'Favourites',
                  onSelected: (v) => setState(() => _favoritesOnly = v),
                ),
              ]),
            ),
          ),
          if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _EmptyState(
                onCreate: () => showCreateSheet(context, s),
                filtered: _query.isNotEmpty || _favoritesOnly,
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 128, mainAxisSpacing: 10, crossAxisSpacing: 10),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final d = items[i];
                  final sel = _selected.contains(d.id);
                  return Semantics(
                    label: d.name,
                    button: true,
                    selected: sel,
                    child: GestureDetector(
                      onTap: () => selecting ? _toggle(d.id) : openEditor(context, s, d),
                      onLongPress: () => _toggle(d.id),
                      child: Stack(children: [
                        Positioned.fill(child: StickerThumb(file: lib.store.thumbFile(d.id), selected: sel)),
                        if (d.favorite)
                          Positioned(right: 6, top: 6, child: Icon(Icons.star, size: 16, color: context.sx.sun)),
                        if (sel)
                          Positioned(left: 6, top: 6, child: Icon(Icons.check_circle, size: 20, color: context.sx.violet)),
                      ]),
                    ),
                  );
                },
              ),
            ),
        ]);
      },
    );
  }

  void _toggle(String id) => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  List<Widget> _selectionActions(BuildContext context) => [
        IconButton(
          tooltip: 'Add to pack',
          icon: const Icon(Icons.library_add_outlined),
          onPressed: () async {
            final pack = await pickPack(context, lib);
            if (pack == null) return;
            await lib.addToPack(pack, _selected);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Added to ${pack.name}')));
            }
            setState(_selected.clear);
          },
        ),
        PopupMenuButton<String>(
          onSelected: (v) async {
            switch (v) {
              case 'favorite':
                for (final id in _selected) {
                  final d = lib.sticker(id);
                  if (d != null && !d.favorite) await lib.toggleFavorite(d);
                }
              case 'style':
                final preset = await showModalBottomSheet<StylePreset>(
                  context: context,
                  showDragHandle: true,
                  builder: (c) => ListView(shrinkWrap: true, children: [
                    for (final p in lib.presets) ListTile(title: Text(p.name), onTap: () => Navigator.pop(c, p)),
                  ]),
                );
                if (preset == null) return;
                final ids = _selected.toList();
                await lib.applyPresetToMany(preset, ids);
                await lib.renderMissing(s.worker,
                    docs: ids.map(lib.sticker).whereType<StickerDocument>(), rasterizer: s.rasterizer, force: true);
              case 'duplicate':
                for (final id in _selected) {
                  final d = lib.sticker(id);
                  if (d != null) {
                    final copy = await lib.duplicateSticker(d);
                    await lib.renderMissing(s.worker, docs: [copy], rasterizer: s.rasterizer);
                  }
                }
              case 'delete':
                final ok = await confirm(context, 'Delete ${_selected.length} sticker${_selected.length == 1 ? '' : 's'}?',
                    'They will also be removed from every pack. This cannot be undone.');
                if (!ok) return;
                await lib.deleteStickers(_selected);
            }
            setState(_selected.clear);
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'favorite', child: Text('Mark as favourite')),
            PopupMenuItem(value: 'style', child: Text('Apply style to all…')),
            PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ];
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onCreate, required this.filtered});
  final VoidCallback onCreate;
  final bool filtered;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          const SxLogo(size: 64, showWordmark: false),
          const SizedBox(height: 16),
          Text(filtered ? 'No stickers match.' : 'Create. Customize. Stick.',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            filtered
                ? 'Try another search.'
                : 'Turn any photo into a sticker. Everything happens on this device.',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.sx.textMuted),
          ),
          if (!filtered) ...[
            const SizedBox(height: 20),
            FilledButton.icon(onPressed: onCreate, icon: const Icon(Icons.add), label: const Text('Create a sticker')),
          ],
        ]),
      );
}

// ================================================================= packs

class PacksTab extends StatelessWidget {
  const PacksTab({super.key, required this.services});
  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final lib = services.library;
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) => CustomScrollView(slivers: [
        const SliverAppBar(floating: true, title: Text('Packs')),
        if (lib.packs.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text('Group 3–30 stickers into a pack to add them to WhatsApp.',
                    textAlign: TextAlign.center, style: TextStyle(color: context.sx.textMuted)),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: lib.packs.length,
            itemBuilder: (context, i) {
              final p = lib.packs[i];
              final icon = p.iconStickerId ?? (p.stickerIds.isEmpty ? null : p.stickerIds.first);
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                leading: icon == null
                    ? const CircleAvatar(child: Icon(Icons.collections_bookmark_outlined))
                    : SizedBox(width: 56, height: 56, child: StickerThumb(file: lib.store.thumbFile(icon), size: 56)),
                title: Text(p.name),
                subtitle: Text('${p.stickerCount} sticker${p.stickerCount == 1 ? '' : 's'}'
                    '${p.author.isEmpty ? '' : ' · ${p.author}'}'),
                trailing: ValidationPill(lib.validate(p)),
                onTap: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => PackEditorScreen(services: services, packId: p.id))),
              );
            },
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ]),
    );
  }
}

Future<StickerPack?> pickPack(BuildContext context, LibraryController lib) =>
    showModalBottomSheet<StickerPack>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('New pack…'),
            onTap: () async {
              final name = await promptText(c, title: 'New pack', hint: 'Pack name', action: 'Create');
              if (name == null || name.trim().isEmpty) return;
              final p = await lib.createPack(name.trim());
              if (c.mounted) Navigator.pop(c, p);
            },
          ),
          for (final p in lib.packs)
            ListTile(
              leading: const Icon(Icons.collections_bookmark_outlined),
              title: Text(p.name),
              subtitle: Text('${p.stickerCount} stickers'),
              onTap: () => Navigator.pop(c, p),
            ),
        ]),
      ),
    );

Future<bool> confirm(BuildContext context, String title, String body, {String action = 'Delete'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.sx.danger),
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Opens a file the app wrote (for share sheets).
File tempFile(String dir, String name) => File('$dir${Platform.pathSeparator}$name');
