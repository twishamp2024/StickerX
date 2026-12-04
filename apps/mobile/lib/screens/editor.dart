import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import '../services/app_services.dart';
import 'preview.dart';

enum _Panel { cutout, style, text, add, adjust, layers }

/// Touch editor: canvas on top, tool tabs at the bottom, each opening a
/// panel. Undo/redo, hold-to-compare and preview live in the app bar.
class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.services, required this.document});
  final AppServices services;
  final StickerDocument document;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  late final EditorController ed;
  final view = CanvasViewController();
  _Panel? _panel;
  bool _loading = true;
  bool _saving = false;

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    ed = EditorController(
      store: s.library.store,
      worker: s.worker,
      document: widget.document,
      rasterizer: s.rasterizer,
    );
    ed.load().whenComplete(() {
      if (mounted) setState(() => _loading = false);
    });
    _panel = widget.document.layers.any((l) => l is ImageLayer) ? _Panel.cutout : _Panel.text;
  }

  @override
  void dispose() {
    ed.dispose();
    view.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ed.save();
      await s.library.stickerEdited(ed.document.id);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _setPanel(_Panel p) {
    setState(() => _panel = _panel == p ? null : p);
    if (p != _Panel.cutout && ed.tool != EditorTool.draw) ed.tool = EditorTool.move;
    if (p == _Panel.cutout && ed.tool == EditorTool.draw) ed.tool = EditorTool.move;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (ed.isDirty) await _save();
        if (context.mounted) Navigator.pop(context);
      },
      child: ListenableBuilder(
        listenable: ed,
        builder: (context, _) => Scaffold(
          appBar: AppBar(
            title: Text(ed.document.name, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(tooltip: 'Undo', icon: const Icon(Icons.undo), onPressed: ed.canUndo ? ed.undo : null),
              IconButton(tooltip: 'Redo', icon: const Icon(Icons.redo), onPressed: ed.canRedo ? ed.redo : null),
              GestureDetector(
                onTapDown: (_) => ed.setShowBefore(true),
                onTapUp: (_) => ed.setShowBefore(false),
                onTapCancel: () => ed.setShowBefore(false),
                child: const Tooltip(
                  message: 'Hold to see the original',
                  child: Padding(padding: EdgeInsets.all(12), child: Icon(Icons.compare)),
                ),
              ),
              IconButton(
                tooltip: 'Preview & details',
                icon: const Icon(Icons.visibility_outlined),
                onPressed: () async {
                  await _save();
                  if (!context.mounted) return;
                  await Navigator.push(context,
                      MaterialPageRoute(builder: (_) => PreviewScreen(services: s, documentId: ed.document.id)));
                  final fresh = s.library.sticker(ed.document.id);
                  if (fresh != null && fresh != ed.document) ed.apply(fresh);
                },
              ),
              IconButton(
                tooltip: 'Save',
                icon: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.check),
                onPressed: _saving
                    ? null
                    : () async {
                        final messenger = ScaffoldMessenger.of(context);
                        try {
                          await _save();
                          messenger.showSnackBar(const SnackBar(
                              content: Text('Saved'), duration: Duration(seconds: 1)));
                        } catch (e) {
                          messenger.showSnackBar(SnackBar(content: Text('Could not save: $e')));
                        }
                      },
              ),
            ],
          ),
          body: Column(children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(child: StickerCanvas(editor: ed, view: view, padding: 16)),
                if (_loading) const Center(child: CircularProgressIndicator()),
                Positioned(left: 12, bottom: 12, child: _ViewControls(view: view)),
                if (ed.lastError != null)
                  Positioned(
                    left: 12, right: 12, top: 12,
                    child: Material(
                      color: context.sx.danger,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text('Preview failed: ${ed.lastError}', style: const TextStyle(color: Colors.white)),
                      ),
                    ),
                  ),
              ]),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              child: _panel == null
                  ? const SizedBox(width: double.infinity)
                  : Container(
                      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.38),
                      decoration: BoxDecoration(
                        color: context.sx.surface,
                        border: Border(top: BorderSide(color: context.sx.border)),
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        child: _panelBody(context),
                      ),
                    ),
            ),
            NavigationBar(
              height: 64,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              selectedIndex: _panel?.index ?? 0,
              indicatorColor: _panel == null ? Colors.transparent : null,
              onDestinationSelected: (i) => _setPanel(_Panel.values[i]),
              destinations: const [
                NavigationDestination(icon: Icon(Icons.content_cut), label: 'Cut out'),
                NavigationDestination(icon: Icon(Icons.border_outer), label: 'Style'),
                NavigationDestination(icon: Icon(Icons.title), label: 'Text'),
                NavigationDestination(icon: Icon(Icons.add_box_outlined), label: 'Add'),
                NavigationDestination(icon: Icon(Icons.tune), label: 'Edit'),
                NavigationDestination(icon: Icon(Icons.layers_outlined), label: 'Layers'),
              ],
            ),
          ]),
        ),
      ),
    );
  }

  Widget _panelBody(BuildContext context) => switch (_panel!) {
        _Panel.cutout => CutoutPanel(
            editor: ed,
            onManageModels: () => showDialog<void>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text('AI cut-out is not included'),
                content: const Text(
                    'This build of StickerX has no on-device AI model, so nothing is ever sent anywhere. '
                    'Use “Remove plain background”, Mark keep / Mark remove, the magic wand or the eraser.'),
                actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
              ),
            ),
          ),
        _Panel.style => StylePanel(
            editor: ed,
            presets: s.library.presets,
            onSavePreset: () async {
              final name = await promptText(context, title: 'Save style preset', hint: 'Preset name');
              if (name == null || name.trim().isEmpty) return;
              await s.library.savePreset(StylePreset(id: Ids.next(), name: name.trim(), style: ed.document.style));
              if (mounted) setState(() {});
            },
          ),
        _Panel.text => _TextPanel(editor: ed),
        _Panel.add => _AddPanel(editor: ed, services: s),
        _Panel.adjust => LayerPropertiesPanel(editor: ed),
        _Panel.layers => LayersPanel(editor: ed, dense: false),
      };
}

class _ViewControls extends StatelessWidget {
  const _ViewControls({required this.view});
  final CanvasViewController view;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: view,
        builder: (context, _) => Material(
          color: context.sx.surface.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(SxRadius.button),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'Fit', icon: const Icon(Icons.fit_screen_outlined), onPressed: view.fit),
            PopupMenuButton<PreviewBackdrop>(
              tooltip: 'Background',
              icon: const Icon(Icons.contrast),
              onSelected: view.setBackdrop,
              itemBuilder: (_) => const [
                PopupMenuItem(value: PreviewBackdrop.checker, child: Text('Transparent grid')),
                PopupMenuItem(value: PreviewBackdrop.light, child: Text('Light chat')),
                PopupMenuItem(value: PreviewBackdrop.dark, child: Text('Dark chat')),
              ],
            ),
            IconButton(
              tooltip: 'Safe area',
              isSelected: view.showSafeArea,
              icon: const Icon(Icons.crop_free),
              onPressed: view.toggleSafeArea,
            ),
          ]),
        ),
      );
}

class _TextPanel extends StatelessWidget {
  const _TextPanel({required this.editor});
  final EditorController editor;

  @override
  Widget build(BuildContext context) {
    final sel = editor.selectedLayer;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Add'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        ActionChip(avatar: const Icon(Icons.title, size: 18), label: const Text('Text'),
            onPressed: () => editor.addLayer(Elements.text('Your text'))),
        ActionChip(avatar: const Icon(Icons.short_text, size: 18), label: const Text('Caption'),
            onPressed: () => editor.addLayer(Elements.caption('Caption'))),
        ActionChip(avatar: const Icon(Icons.chat_bubble_outline, size: 18), label: const Text('Speech bubble'),
            onPressed: () => editor.addLayer(Elements.speech('Hi!'))),
      ]),
      const SectionHeader('Emoji'),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final e in decorEmojis)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => editor.addLayer(Elements.emoji(e)),
            child: Padding(padding: const EdgeInsets.all(6), child: Text(e, style: const TextStyle(fontSize: 28))),
          ),
      ]),
      if (sel is TextLayer) LayerPropertiesPanel(editor: editor),
    ]);
  }
}

class _AddPanel extends StatelessWidget {
  const _AddPanel({required this.editor, required this.services});
  final EditorController editor;
  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Shapes'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final k in ShapeKind.values)
          ActionChip(label: Text(shapeLabel(k)), onPressed: () => editor.addLayer(Elements.shape(k))),
      ]),
      const SectionHeader('Draw'),
      Row(children: [
        FilterChip(
          avatar: const Icon(Icons.gesture, size: 18),
          label: const Text('Draw on canvas'),
          selected: editor.tool == EditorTool.draw,
          onSelected: (v) => editor.tool = v ? EditorTool.draw : EditorTool.move,
        ),
      ]),
      if (editor.tool == EditorTool.draw) ...[
        const SizedBox(height: 8),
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
      ],
      const SectionHeader('Photo'),
      OutlinedButton.icon(
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('Add another photo'),
        onPressed: () async {
          final f = await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false);
          if (f == null) return;
          try {
            final r = await services.library.store.importImage(await f.readAsBytes(), name: f.name);
            await editor.addImage(r.asset.id, r.asset.workingWidth, r.asset.workingHeight);
          } on ImportException catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
            }
          }
        },
      ),
    ]);
  }
}
