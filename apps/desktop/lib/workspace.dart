import 'dart:io';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import 'main.dart';
import 'pack_view.dart';

const _imageTypes = XTypeGroup(
  label: 'Images',
  extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif'],
  uniformTypeIdentifiers: ['public.png', 'public.jpeg', 'org.webmproject.webp', 'com.microsoft.bmp', 'com.compuserve.gif'],
);

/// The desktop workspace: menu bar, toolbar, library (left), canvas
/// (centre), properties + layers (right) and a thumbnail strip (bottom).
class Workspace extends StatefulWidget {
  const Workspace({super.key, required this.services, required this.themeMode});
  final DesktopServices services;
  final ValueNotifier<ThemeMode> themeMode;

  @override
  State<Workspace> createState() => _WorkspaceState();
}

enum _RightTab { cutout, style, layer, add }

class _WorkspaceState extends State<Workspace> {
  EditorController? ed;
  final view = CanvasViewController();
  String? _openPackId;
  _RightTab _rightTab = _RightTab.cutout;
  bool _dragging = false;
  String _query = '';
  int _leftTab = 0;

  DesktopServices get s => widget.services;
  LibraryController get lib => s.library;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => lib.renderMissing(s.worker, rasterizer: s.rasterizer));
  }

  // ------------------------------------------------------------ documents

  Future<void> _open(StickerDocument d) async {
    await _saveCurrent();
    final c = EditorController(store: lib.store, worker: s.worker, document: d, rasterizer: s.rasterizer);
    setState(() {
      ed?.dispose();
      ed = c;
      _openPackId = null;
      _rightTab = d.layers.any((l) => l is ImageLayer) ? _RightTab.cutout : _RightTab.layer;
    });
    await c.load();
  }

  Future<void> _saveCurrent() async {
    final c = ed;
    if (c == null || !c.isDirty) return;
    await c.save();
    await lib.stickerEdited(c.document.id);
  }

  Future<void> _import(List<({String name, Uint8List bytes})> items) async {
    if (items.isEmpty) return;
    final r = await lib.importFiles(items, autoRemovePlainBackground: true);
    await lib.renderMissing(s.worker, docs: r.created, rasterizer: s.rasterizer);
    if (!mounted) return;
    if (r.failures.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('${r.failures.length} file${r.failures.length == 1 ? '' : 's'} not imported'),
          content: SingleChildScrollView(
              child: Text([for (final e in r.failures.entries) '• ${e.key}: ${e.value}'].join('\n'))),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );
    }
    if (r.created.isNotEmpty) await _open(r.created.first);
    if (r.created.length > 1) _snack('Imported ${r.created.length} images');
    if (r.duplicates > 0) _snack('${r.duplicates} image${r.duplicates == 1 ? ' was' : 's were'} already in the library — reused');
  }

  Future<List<({String name, Uint8List bytes})>> _read(Iterable<String> paths) async => [
        for (final path in paths) (name: p.basename(path), bytes: await File(path).readAsBytes()),
      ];

  Future<void> _importFiles() async {
    final files = await openFiles(acceptedTypeGroups: [_imageTypes]);
    await _import(await _read(files.map((f) => f.path)));
  }

  Future<void> _importFolder() async {
    final dir = await getDirectoryPath();
    if (dir == null) return;
    final exts = _imageTypes.extensions!.toSet();
    final paths = Directory(dir)
        .listSync()
        .whereType<File>()
        .where((f) => exts.contains(p.extension(f.path).replaceFirst('.', '').toLowerCase()))
        .map((f) => f.path)
        .toList()
      ..sort();
    if (paths.isEmpty) {
      _snack('No images found in that folder');
      return;
    }
    await _import(await _read(paths));
  }

  Future<void> _paste() async {
    final img = await Pasteboard.image;
    if (img != null) {
      await _import([(name: 'Pasted image', bytes: img)]);
      return;
    }
    final files = await Pasteboard.files();
    if (files.isNotEmpty) {
      await _import(await _read(files));
    } else {
      _snack('The clipboard has no image');
    }
  }

  Future<void> _newBlank() async {
    var d = StickerDocument.create(name: 'Text sticker');
    final t = Elements.text('Hello!');
    d = d.addLayer(t.copyBase(transform: t.transform.copyWith(position: const Vec2(256, 256))));
    await lib.saveSticker(d);
    await _open(d);
  }

  // --------------------------------------------------------------- export

  Future<void> _exportSticker({required bool png}) async {
    final c = ed;
    if (c == null) return;
    await _saveCurrent();
    final loc = await getSaveLocation(
      suggestedName: '${_safe(c.document.name)}.${png ? 'png' : 'webp'}',
      acceptedTypeGroups: [XTypeGroup(label: png ? 'PNG' : 'WebP', extensions: [png ? 'png' : 'webp'])],
    );
    if (loc == null) return;
    try {
      final bytes = await lib.exportStickerFile(c.document, png: png, rasterizer: s.rasterizer);
      await File(loc.path).writeAsBytes(bytes, flush: true);
      _snack('Saved ${p.basename(loc.path)} (${(bytes.length / 1024).toStringAsFixed(1)} KB)');
    } catch (e) {
      _snack('Export failed: $e');
    }
  }

  Future<void> _copySticker() async {
    final c = ed;
    if (c == null) return;
    final bytes = await lib.exportStickerFile(c.document, png: true, rasterizer: s.rasterizer);
    await Pasteboard.writeImage(bytes);
    _snack('Sticker copied — paste it into any app');
  }

  Future<void> _backup() async {
    final loc = await getSaveLocation(
      suggestedName: 'StickerX-backup-${DateTime.now().toIso8601String().substring(0, 10)}.zip',
      acceptedTypeGroups: const [XTypeGroup(label: 'Zip', extensions: ['zip'])],
    );
    if (loc == null) return;
    await lib.store.backupTo(File(loc.path));
    _snack('Backup saved');
  }

  Future<void> _restore() async {
    final f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'Zip', extensions: ['zip'])]);
    if (f == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: const Text('Your current stickers and packs will be replaced.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Restore')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      setState(() {
        ed?.dispose();
        ed = null;
      });
      await lib.store.restoreFrom(File(f.path));
      await lib.reload();
      await lib.renderMissing(s.worker, rasterizer: s.rasterizer);
      _snack('Library restored');
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _openProjectFile() async {
    final f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'StickerX', extensions: ['stickerx', 'zip'])]);
    if (f == null) return;
    try {
      final r = await lib.store.importProject(await File(f.path).readAsBytes());
      await lib.reload();
      await lib.renderMissing(s.worker,
          docs: r.documents.map(lib.sticker).whereType<StickerDocument>(), rasterizer: s.rasterizer);
      _snack('Imported ${r.documents.length} stickers and ${r.packs.length} packs');
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _importFont() async {
    final f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'Fonts', extensions: ['ttf', 'otf'])]);
    if (f == null) return;
    final family = await FontRegistry.instance.import(File(f.path), Directory(p.join(lib.store.root.path, 'fonts')));
    _snack('Font “$family” added');
    setState(() {});
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  static String _safe(String n) {
    final s = n.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    return s.isEmpty ? 'sticker' : s;
  }

  // ------------------------------------------------------------------- UI

  @override
  void dispose() {
    ed?.dispose();
    view.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ed;
    final meta = Platform.isMacOS;
    SingleActivator key(LogicalKeyboardKey k, {bool shift = false}) =>
        SingleActivator(k, meta: meta, control: !meta, shift: shift);

    final menus = <PlatformMenuItem>[
      PlatformMenu(label: 'StickerX', menus: [
        if (PlatformProvidedMenuItem.hasMenu(PlatformProvidedMenuItemType.about))
          const PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.about),
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(label: 'Import Font…', onSelected: _importFont),
        ]),
        if (PlatformProvidedMenuItem.hasMenu(PlatformProvidedMenuItemType.quit))
          const PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.quit),
      ]),
      PlatformMenu(label: 'File', menus: [
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(label: 'New Text Sticker', shortcut: key(LogicalKeyboardKey.keyN), onSelected: _newBlank),
          PlatformMenuItem(label: 'Import Images…', shortcut: key(LogicalKeyboardKey.keyO), onSelected: _importFiles),
          PlatformMenuItem(label: 'Import Folder…', onSelected: _importFolder),
          PlatformMenuItem(label: 'Open .stickerx File…', onSelected: _openProjectFile),
        ]),
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(label: 'Save', shortcut: key(LogicalKeyboardKey.keyS), onSelected: c == null ? null : _saveCurrent),
          PlatformMenuItem(label: 'Export Sticker as WebP…', shortcut: key(LogicalKeyboardKey.keyE),
              onSelected: c == null ? null : () => _exportSticker(png: false)),
          PlatformMenuItem(label: 'Export Sticker as PNG…', shortcut: key(LogicalKeyboardKey.keyE, shift: true),
              onSelected: c == null ? null : () => _exportSticker(png: true)),
        ]),
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(label: 'Back Up Library…', onSelected: _backup),
          PlatformMenuItem(label: 'Restore Library…', onSelected: _restore),
        ]),
      ]),
      PlatformMenu(label: 'Edit', menus: [
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(label: 'Undo', shortcut: key(LogicalKeyboardKey.keyZ),
              onSelected: c != null && c.canUndo ? c.undo : null),
          PlatformMenuItem(label: 'Redo', shortcut: key(LogicalKeyboardKey.keyZ, shift: true),
              onSelected: c != null && c.canRedo ? c.redo : null),
        ]),
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(label: 'Copy Sticker Image', shortcut: key(LogicalKeyboardKey.keyC, shift: true),
              onSelected: c == null ? null : _copySticker),
          PlatformMenuItem(label: 'Paste Image as New Sticker', shortcut: key(LogicalKeyboardKey.keyV),
              onSelected: _paste),
          PlatformMenuItem(label: 'Duplicate Layer', shortcut: key(LogicalKeyboardKey.keyD),
              onSelected: c?.duplicateSelected),
          PlatformMenuItem(label: 'Delete Layer', shortcut: const SingleActivator(LogicalKeyboardKey.backspace),
              onSelected: c?.deleteSelected),
        ]),
      ]),
      PlatformMenu(label: 'View', menus: [
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(label: 'Zoom In', shortcut: key(LogicalKeyboardKey.equal), onSelected: () => view.zoomBy(1.25)),
          PlatformMenuItem(label: 'Zoom Out', shortcut: key(LogicalKeyboardKey.minus), onSelected: () => view.zoomBy(0.8)),
          PlatformMenuItem(label: 'Fit', shortcut: key(LogicalKeyboardKey.digit0), onSelected: view.fit),
          PlatformMenuItem(label: 'Toggle Safe Area', onSelected: view.toggleSafeArea),
        ]),
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(label: 'Light Appearance', onSelected: () => widget.themeMode.value = ThemeMode.light),
          PlatformMenuItem(label: 'Dark Appearance', onSelected: () => widget.themeMode.value = ThemeMode.dark),
          PlatformMenuItem(label: 'System Appearance', onSelected: () => widget.themeMode.value = ThemeMode.system),
        ]),
      ]),
    ];

    final body = Shortcuts(
      shortcuts: {
        // Single-key tool shortcuts (only when no text field has focus).
        const SingleActivator(LogicalKeyboardKey.keyV): const _ToolIntent(EditorTool.move),
        const SingleActivator(LogicalKeyboardKey.keyE): const _ToolIntent(EditorTool.erase),
        const SingleActivator(LogicalKeyboardKey.keyR): const _ToolIntent(EditorTool.restore),
        const SingleActivator(LogicalKeyboardKey.keyW): const _ToolIntent(EditorTool.magicWand),
        const SingleActivator(LogicalKeyboardKey.keyB): const _ToolIntent(EditorTool.draw),
        const SingleActivator(LogicalKeyboardKey.bracketLeft): const _BrushIntent(0.8),
        const SingleActivator(LogicalKeyboardKey.bracketRight): const _BrushIntent(1.25),
      },
      child: Actions(
        actions: {
          _ToolIntent: CallbackAction<_ToolIntent>(onInvoke: (i) {
            if (ed != null) ed!.tool = i.tool;
            return null;
          }),
          _BrushIntent: CallbackAction<_BrushIntent>(onInvoke: (i) {
            final e = ed;
            if (e != null) {
              e.brush = BrushSpec(size: (e.brush.size * i.factor).clamp(2, 200), hardness: e.brush.hardness);
              e.tool = e.tool;
            }
            return null;
          }),
        },
        child: Focus(autofocus: true, child: _scaffold(context)),
      ),
    );

    // Native menu bar on macOS; an in-window menu bar elsewhere.
    if (Platform.isMacOS) return PlatformMenuBar(menus: menus, child: body);
    return CallbackShortcuts(
      bindings: {
        key(LogicalKeyboardKey.keyN): _newBlank,
        key(LogicalKeyboardKey.keyO): _importFiles,
        key(LogicalKeyboardKey.keyS): _saveCurrent,
        key(LogicalKeyboardKey.keyV): _paste,
        key(LogicalKeyboardKey.keyZ): () => ed?.undo(),
        key(LogicalKeyboardKey.keyZ, shift: true): () => ed?.redo(),
        key(LogicalKeyboardKey.keyY): () => ed?.redo(),
        key(LogicalKeyboardKey.keyE): () => _exportSticker(png: false),
        key(LogicalKeyboardKey.keyD): () => ed?.duplicateSelected(),
        const SingleActivator(LogicalKeyboardKey.delete): () => ed?.deleteSelected(),
      },
      child: Column(children: [
        _WindowsMenuBar(menus: menus),
        Expanded(child: body),
      ]),
    );
  }

  Widget _scaffold(BuildContext context) {
    final sx = context.sx;
    return Scaffold(
      body: DropTarget(
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: (d) async {
          setState(() => _dragging = false);
          await _import(await _read(d.files.map((f) => f.path)));
        },
        child: Stack(children: [
          Column(children: [
            _toolbar(context),
            Divider(height: 1, color: sx.border),
            Expanded(
              child: Row(children: [
                SizedBox(width: 280, child: _left(context)),
                VerticalDivider(width: 1, color: sx.border),
                Expanded(child: _center(context)),
                VerticalDivider(width: 1, color: sx.border),
                SizedBox(width: 320, child: _right(context)),
              ]),
            ),
            Divider(height: 1, color: sx.border),
            SizedBox(height: 92, child: _strip(context)),
          ]),
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: sx.violet.withValues(alpha: 0.10),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: sx.surface,
                      borderRadius: BorderRadius.circular(SxRadius.card),
                      border: Border.all(color: sx.violet, width: 2),
                    ),
                    child: const Text('Drop images to make stickers'),
                  ),
                ),
              ),
            ),
          ListenableBuilder(
            listenable: lib,
            builder: (context, _) => lib.job == null
                ? const SizedBox()
                : Positioned(left: 0, right: 0, top: 0, child: LinearProgressIndicator(value: lib.job!.fraction)),
          ),
        ]),
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final c = ed;
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: context.sx.surface,
      child: Row(children: [
        const SxLogo(size: 24),
        const SizedBox(width: 16),
        FilledButton.tonalIcon(onPressed: _importFiles, icon: const Icon(Icons.add_photo_alternate_outlined, size: 18), label: const Text('Import')),
        const SizedBox(width: 6),
        IconButton(tooltip: 'Paste image', onPressed: _paste, icon: const Icon(Icons.content_paste)),
        IconButton(tooltip: 'New text sticker', onPressed: _newBlank, icon: const Icon(Icons.text_fields)),
        const VerticalDivider(indent: 12, endIndent: 12),
        if (c != null)
          ListenableBuilder(
            listenable: c,
            builder: (context, _) => Row(children: [
              IconButton(tooltip: 'Undo', onPressed: c.canUndo ? c.undo : null, icon: const Icon(Icons.undo)),
              IconButton(tooltip: 'Redo', onPressed: c.canRedo ? c.redo : null, icon: const Icon(Icons.redo)),
              const SizedBox(width: 8),
              SegmentedButton<EditorTool>(
                showSelectedIcon: false,
                segments: [
                  for (final t in const [EditorTool.move, EditorTool.erase, EditorTool.restore, EditorTool.magicWand, EditorTool.draw])
                    ButtonSegment(value: t, icon: Icon(toolIcon(t), size: 18), tooltip: t.label),
                ],
                selected: {c.tool.isScribble || c.tool == EditorTool.colorKey ? EditorTool.magicWand : c.tool},
                onSelectionChanged: (v) => c.tool = v.first,
              ),
              const SizedBox(width: 8),
              Listener(
                onPointerDown: (_) => c.setShowBefore(true),
                onPointerUp: (_) => c.setShowBefore(false),
                child: const Tooltip(
                    message: 'Hold to compare with the original',
                    child: Padding(padding: EdgeInsets.all(8), child: Icon(Icons.compare))),
              ),
            ]),
          ),
        const Spacer(),
        ListenableBuilder(
          listenable: view,
          builder: (context, _) => Row(children: [
            IconButton(tooltip: 'Zoom out', onPressed: () => view.zoomBy(0.8), icon: const Icon(Icons.zoom_out)),
            SizedBox(width: 48, child: Text('${(view.zoom * 100).round()}%', textAlign: TextAlign.center)),
            IconButton(tooltip: 'Zoom in', onPressed: () => view.zoomBy(1.25), icon: const Icon(Icons.zoom_in)),
            IconButton(tooltip: 'Fit', onPressed: view.fit, icon: const Icon(Icons.fit_screen_outlined)),
            PopupMenuButton<PreviewBackdrop>(
              tooltip: 'Preview background',
              icon: const Icon(Icons.contrast),
              onSelected: view.setBackdrop,
              itemBuilder: (_) => const [
                PopupMenuItem(value: PreviewBackdrop.checker, child: Text('Transparent grid')),
                PopupMenuItem(value: PreviewBackdrop.light, child: Text('Light chat')),
                PopupMenuItem(value: PreviewBackdrop.dark, child: Text('Dark chat')),
              ],
            ),
            IconButton(
                tooltip: 'Safe area', isSelected: view.showSafeArea, onPressed: view.toggleSafeArea,
                icon: const Icon(Icons.crop_free)),
          ]),
        ),
        const VerticalDivider(indent: 12, endIndent: 12),
        PopupMenuButton<String>(
          tooltip: 'Export',
          enabled: c != null,
          onSelected: (v) => switch (v) {
            'webp' => _exportSticker(png: false),
            'png' => _exportSticker(png: true),
            _ => _copySticker(),
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'webp', child: Text('Save as WebP (WhatsApp-ready)…')),
            PopupMenuItem(value: 'png', child: Text('Save as PNG…')),
            PopupMenuItem(value: 'copy', child: Text('Copy image')),
          ],
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [Icon(Icons.ios_share, size: 18), SizedBox(width: 6), Text('Export')]),
          ),
        ),
      ]),
    );
  }

  Widget _left(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(8),
        child: SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('Stickers'), icon: Icon(Icons.emoji_emotions_outlined, size: 16)),
            ButtonSegment(value: 1, label: Text('Packs'), icon: Icon(Icons.collections_bookmark_outlined, size: 16)),
          ],
          selected: {_leftTab},
          onSelectionChanged: (v) => setState(() => _leftTab = v.first),
        ),
      ),
      Expanded(
        child: ListenableBuilder(
          listenable: lib,
          builder: (context, _) => _leftTab == 0 ? _stickerList(context) : _packList(context),
        ),
      ),
    ]);
  }

  Widget _stickerList(BuildContext context) {
    final items = lib.search(_query);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: TextField(
          decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search, size: 18), hintText: 'Search'),
          onChanged: (v) => setState(() => _query = v),
        ),
      ),
      Expanded(
        child: items.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text('Drop images here, paste, or use Import.', textAlign: TextAlign.center,
                      style: TextStyle(color: context.sx.textMuted)),
                  const SizedBox(height: 8),
                  TextButton(onPressed: _importFolder, child: const Text('Import a folder…')),
                ]),
              )
            : GridView.builder(
                padding: const EdgeInsets.all(8),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 84, mainAxisSpacing: 6, crossAxisSpacing: 6),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final d = items[i];
                  return Tooltip(
                    message: d.name,
                    waitDuration: const Duration(milliseconds: 600),
                    child: GestureDetector(
                      onTap: () => _open(d),
                      onSecondaryTapUp: (e) => _stickerContext(context, d, e.globalPosition),
                      child: StickerThumb(file: lib.store.thumbFile(d.id), selected: ed?.document.id == d.id),
                    ),
                  );
                },
              ),
      ),
    ]);
  }

  Future<void> _stickerContext(BuildContext context, StickerDocument d, Offset at) async {
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        PopupMenuItem(value: 'fav', child: Text(d.favorite ? 'Remove from favourites' : 'Add to favourites')),
        const PopupMenuItem(value: 'dup', child: Text('Duplicate')),
        const PopupMenuItem(value: 'var', child: Text('Make style variations')),
        for (final pk in lib.packs) PopupMenuItem(value: 'pack:${pk.id}', child: Text('Add to “${pk.name}”')),
        const PopupMenuItem(value: 'del', child: Text('Delete')),
      ],
    );
    switch (v) {
      case 'fav':
        await lib.toggleFavorite(d);
      case 'dup':
        final c = await lib.duplicateSticker(d);
        await lib.renderMissing(s.worker, docs: [c], rasterizer: s.rasterizer);
      case 'var':
        final vs = await lib.createVariations(d, StylePreset.builtIns.take(5).toList());
        await lib.renderMissing(s.worker, docs: vs, rasterizer: s.rasterizer);
      case 'del':
        if (ed?.document.id == d.id) {
          setState(() {
            ed?.dispose();
            ed = null;
          });
        }
        await lib.deleteStickers([d.id]);
      case final String x when x.startsWith('pack:'):
        final pk = lib.packs.firstWhere((e) => e.id == x.substring(5));
        await lib.addToPack(pk, [d.id]);
        _snack('Added to ${pk.name}');
    }
  }

  Widget _packList(BuildContext context) => ListView(children: [
        ListTile(
          leading: const Icon(Icons.add),
          title: const Text('New pack'),
          onTap: () async {
            final name = await promptText(context, title: 'New pack', hint: 'Pack name', action: 'Create');
            if (name == null || name.trim().isEmpty) return;
            final pk = await lib.createPack(name.trim());
            await _saveCurrent();
            setState(() => _openPackId = pk.id);
          },
        ),
        for (final pk in lib.packs)
          ListTile(
            selected: _openPackId == pk.id,
            title: Text(pk.name),
            subtitle: Text('${pk.stickerCount} stickers'),
            trailing: ValidationPill(lib.validate(pk)),
            onTap: () async {
              await _saveCurrent();
              setState(() => _openPackId = pk.id);
            },
          ),
      ]);

  Widget _center(BuildContext context) {
    if (_openPackId != null) {
      return PackView(
        services: s,
        packId: _openPackId!,
        onOpenSticker: (d) => _open(d),
        onClosed: () => setState(() => _openPackId = null),
      );
    }
    final c = ed;
    if (c == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SxLogo(size: 56, showWordmark: false),
          const SizedBox(height: 16),
          Text('Create. Customize. Stick.', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('Drop images anywhere, paste from the clipboard, or import files.',
              style: TextStyle(color: context.sx.textMuted)),
          const SizedBox(height: 16),
          Wrap(spacing: 8, children: [
            FilledButton.icon(onPressed: _importFiles, icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('Import images')),
            OutlinedButton.icon(onPressed: _importFolder, icon: const Icon(Icons.folder_open), label: const Text('Import folder')),
            OutlinedButton.icon(onPressed: _newBlank, icon: const Icon(Icons.text_fields), label: const Text('Text sticker')),
          ]),
        ]),
      );
    }
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => Stack(children: [
        Positioned.fill(child: StickerCanvas(editor: c, view: view, padding: 32)),
        if (c.rendering) const Positioned(right: 12, top: 12, child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
        if (c.lastError != null)
          Positioned(left: 12, bottom: 12, child: Text('Preview failed: ${c.lastError}', style: TextStyle(color: context.sx.danger))),
        Positioned(
          right: 12,
          bottom: 12,
          child: c.preview == null
              ? const SizedBox()
              : Material(
                  elevation: 2,
                  borderRadius: BorderRadius.circular(SxRadius.button),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    width: 300,
                    child: Row(children: [
                      Expanded(child: ChatPreview(image: _PreviewImage(c.preview!), stickerSize: 64)),
                      Expanded(child: ChatPreview(image: _PreviewImage(c.preview!), dark: true, stickerSize: 64)),
                    ]),
                  ),
                ),
        ),
      ]),
    );
  }

  Widget _right(BuildContext context) {
    final c = ed;
    if (c == null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text('Open a sticker to edit it.', style: TextStyle(color: context.sx.textMuted)),
      );
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(8),
        child: SegmentedButton<_RightTab>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: _RightTab.cutout, label: Text('Cut out')),
            ButtonSegment(value: _RightTab.style, label: Text('Style')),
            ButtonSegment(value: _RightTab.layer, label: Text('Layer')),
            ButtonSegment(value: _RightTab.add, label: Text('Add')),
          ],
          selected: {_rightTab},
          onSelectionChanged: (v) => setState(() => _rightTab = v.first),
        ),
      ),
      Expanded(
        flex: 3,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: switch (_rightTab) {
            _RightTab.cutout => CutoutPanel(
                editor: c,
                onManageModels: () => _snack(
                    'This build has no on-device AI model. Use plain-background removal, marks, the wand or the eraser.'),
              ),
            _RightTab.style => StylePanel(
                editor: c,
                presets: lib.presets,
                onSavePreset: () async {
                  final name = await promptText(context, title: 'Save style preset', hint: 'Preset name');
                  if (name == null || name.trim().isEmpty) return;
                  await lib.savePreset(StylePreset(id: Ids.next(), name: name.trim(), style: c.document.style));
                  setState(() {});
                },
              ),
            _RightTab.layer => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _StickerMeta(editor: c),
                LayerPropertiesPanel(editor: c),
              ]),
            _RightTab.add => _AddPanel(editor: c, library: lib),
          },
        ),
      ),
      Divider(height: 1, color: context.sx.border),
      const Padding(padding: EdgeInsets.fromLTRB(12, 8, 12, 0), child: SectionHeader('Layers')),
      Expanded(flex: 2, child: SingleChildScrollView(child: LayersPanel(editor: c))),
    ]);
  }

  Widget _strip(BuildContext context) => ListenableBuilder(
        listenable: lib,
        builder: (context, _) {
          final items = lib.recent;
          return ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(8),
            itemCount: items.length,
            separatorBuilder: (_, i) => const SizedBox(width: 6),
            itemBuilder: (context, i) => GestureDetector(
              onTap: () => _open(items[i]),
              child: StickerThumb(file: lib.store.thumbFile(items[i].id), size: 76, selected: ed?.document.id == items[i].id),
            ),
          );
        },
      );
}

class _ToolIntent extends Intent {
  const _ToolIntent(this.tool);
  final EditorTool tool;
}

class _BrushIntent extends Intent {
  const _BrushIntent(this.factor);
  final double factor;
}

/// Wraps a dart:ui image so it can be used where an ImageProvider is needed.
class _PreviewImage extends ImageProvider<_PreviewImage> {
  const _PreviewImage(this.image);
  final ui.Image image;

  @override
  Future<_PreviewImage> obtainKey(ImageConfiguration configuration) => Future.value(this);

  @override
  ImageStreamCompleter loadImage(_PreviewImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image.clone())));

  @override
  bool operator ==(Object other) => other is _PreviewImage && identical(other.image, image);

  @override
  int get hashCode => identityHashCode(image);
}

class _StickerMeta extends StatelessWidget {
  const _StickerMeta({required this.editor});
  final EditorController editor;

  @override
  Widget build(BuildContext context) {
    final d = editor.document;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Sticker'),
      TextFormField(
        key: ValueKey('name-${d.id}'),
        initialValue: d.name,
        decoration: const InputDecoration(labelText: 'Name', isDense: true),
        onChanged: (v) => editor.apply(editor.document.copyWith(name: v), coalesce: 'meta-name'),
      ),
      const SizedBox(height: 8),
      TextFormField(
        key: ValueKey('emoji-${d.id}'),
        initialValue: d.emojis.join(),
        decoration: const InputDecoration(labelText: 'Emoji (up to 3, for WhatsApp search)', isDense: true),
        onChanged: (v) => editor.apply(
            editor.document.copyWith(emojis: splitEmojis(v).take(WhatsAppRules.maxEmojis).toList()),
            coalesce: 'meta-emoji'),
      ),
      const SizedBox(height: 8),
      TextFormField(
        key: ValueKey('alt-${d.id}'),
        initialValue: d.accessibilityText,
        maxLength: WhatsAppRules.maxStaticAccessibilityLength,
        decoration: const InputDecoration(labelText: 'Description for screen readers', isDense: true),
        onChanged: (v) => editor.apply(editor.document.copyWith(accessibilityText: v), coalesce: 'meta-alt'),
      ),
    ]);
  }
}

class _AddPanel extends StatelessWidget {
  const _AddPanel({required this.editor, required this.library});
  final EditorController editor;
  final LibraryController library;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: editor,
        builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHeader('Text'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            ActionChip(label: const Text('Text'), onPressed: () => editor.addLayer(Elements.text('Your text'))),
            ActionChip(label: const Text('Caption'), onPressed: () => editor.addLayer(Elements.caption('Caption'))),
            ActionChip(label: const Text('Speech bubble'), onPressed: () => editor.addLayer(Elements.speech('Hi!'))),
          ]),
          const SectionHeader('Emoji'),
          Wrap(children: [
            for (final e in decorEmojis)
              InkWell(
                onTap: () => editor.addLayer(Elements.emoji(e)),
                child: Padding(padding: const EdgeInsets.all(4), child: Text(e, style: const TextStyle(fontSize: 24))),
              ),
          ]),
          const SectionHeader('Shapes'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final k in ShapeKind.values)
              ActionChip(label: Text(shapeLabel(k)), onPressed: () => editor.addLayer(Elements.shape(k))),
          ]),
          const SectionHeader('Draw'),
          ColorRow(value: editor.drawColor, onChanged: (c) {
            editor.drawColor = c;
            editor.tool = EditorTool.draw;
          }),
          SliderRow(label: 'Brush', value: editor.drawWidth, min: 2, max: 40, defaultValue: 8,
              format: (v) => '${v.round()} px',
              onChanged: (v) {
                editor.drawWidth = v;
                editor.tool = EditorTool.draw;
              }),
          const SectionHeader('Photo'),
          OutlinedButton.icon(
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Add photo layer…'),
            onPressed: () async {
              final f = await openFile(acceptedTypeGroups: [_imageTypes]);
              if (f == null) return;
              try {
                final r = await library.store.importImage(await File(f.path).readAsBytes(), name: f.name);
                await editor.addImage(r.asset.id, r.asset.workingWidth, r.asset.workingHeight);
              } on ImportException catch (e) {
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
              }
            },
          ),
        ]),
      );
}

/// Minimal in-window menu bar for Windows (macOS uses the native one).
class _WindowsMenuBar extends StatelessWidget {
  const _WindowsMenuBar({required this.menus});
  final List<PlatformMenuItem> menus;

  @override
  Widget build(BuildContext context) => MenuBar(children: [
        for (final m in menus.whereType<PlatformMenu>())
          SubmenuButton(
            menuChildren: [
              for (final g in m.menus)
                if (g is PlatformMenuItemGroup)
                  for (final item in g.members.where((x) => x is! PlatformMenu))
                    MenuItemButton(
                      shortcut: item.shortcut,
                      onPressed: item.onSelected,
                      child: Text(item.label),
                    ),
            ],
            child: Text(m.label),
          ),
      ]);
}
