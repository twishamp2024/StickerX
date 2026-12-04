import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:stickerx_core/stickerx_core.dart';

import '../state/editor_controller.dart';
import '../theme/tokens.dart';
import 'controls.dart';

// ============================================================= fonts

/// User font collection: `.ttf`/`.otf` files in the library's `fonts/`
/// folder are registered at runtime with [FontLoader] (fully offline).
class FontRegistry {
  FontRegistry._();
  static final instance = FontRegistry._();

  final _loaded = <String>[];
  List<String> get customFamilies => List.unmodifiable(_loaded);

  /// Families normally present on each platform (no downloads).
  static List<String> get systemFamilies {
    if (Platform.isMacOS || Platform.isIOS) {
      return [
        '.AppleSystemUIFont',
        'Helvetica Neue',
        'Avenir Next',
        'Georgia',
        'Marker Felt',
        'Chalkboard SE',
        'Courier New',
        'Futura',
        'Noteworthy',
        'Apple Color Emoji'
      ];
    }
    if (Platform.isWindows) {
      return [
        'Segoe UI',
        'Arial',
        'Georgia',
        'Impact',
        'Comic Sans MS',
        'Courier New',
        'Trebuchet MS',
        'Segoe Print',
        'Segoe UI Emoji'
      ];
    }
    return ['Roboto', 'sans-serif-condensed', 'serif', 'monospace', 'casual', 'cursive'];
  }

  List<String> get allFamilies => [...systemFamilies, ..._loaded];

  Future<void> loadFrom(Directory fontsDir) async {
    if (!await fontsDir.exists()) return;
    await for (final f in fontsDir.list()) {
      if (f is! File) continue;
      final ext = p.extension(f.path).toLowerCase();
      if (ext != '.ttf' && ext != '.otf') continue;
      final family = p.basenameWithoutExtension(f.path);
      if (_loaded.contains(family)) continue;
      try {
        final bytes = await f.readAsBytes();
        final loader = FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
        _loaded.add(family);
      } catch (_) {
        // Invalid font files are ignored.
      }
    }
  }

  /// Copies a font into the library and registers it.
  Future<String> import(File font, Directory fontsDir) async {
    await fontsDir.create(recursive: true);
    final dest = File(p.join(fontsDir.path, p.basename(font.path)));
    await font.copy(dest.path);
    await loadFrom(fontsDir);
    return p.basenameWithoutExtension(font.path);
  }
}

// ============================================================= style panel

/// Sticker-wide outlines and shadows + presets.
class StylePanel extends StatelessWidget {
  const StylePanel({super.key, required this.editor, this.presets = StylePreset.builtIns, this.onSavePreset});
  final EditorController editor;
  final List<StylePreset> presets;
  final VoidCallback? onSavePreset;

  StickerStyle get style => editor.document.style;

  void _outlines(List<OutlineSpec> o, {String? coalesce}) =>
      editor.setStyle(style.copyWith(outlines: o), coalesce: coalesce);
  void _shadows(List<ShadowSpec> s, {String? coalesce}) =>
      editor.setStyle(style.copyWith(shadows: s), coalesce: coalesce);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: editor,
      builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader('Presets',
            trailing: onSavePreset == null
                ? null
                : TextButton.icon(
                    onPressed: onSavePreset,
                    icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                    label: const Text('Save current'))),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final p in presets) ActionChip(label: Text(p.name), onPressed: () => editor.applyPreset(p)),
        ]),
        SectionHeader('Outlines',
            trailing: IconButton(
              tooltip: 'Add outline',
              icon: const Icon(Icons.add, size: 18),
              onPressed: () => _outlines([
                ...style.outlines,
                OutlineSpec(width: 6, color: style.outlines.isEmpty ? Rgba.white : Rgba.black)
              ]),
            )),
        if (style.outlines.isEmpty)
          Text('No outline. Add one to make the sticker pop on any chat background.',
              style: TextStyle(color: context.sx.textMuted, fontSize: 12)),
        for (final (i, o) in style.outlines.indexed)
          _OutlineEditor(
            key: ValueKey('outline$i'),
            index: i,
            spec: o,
            onChanged: (n) => _outlines([...style.outlines]..[i] = n, coalesce: 'outline$i'),
            onRemove: () => _outlines([...style.outlines]..removeAt(i)),
          ),
        SectionHeader('Shadows & glow',
            trailing: PopupMenuButton<ShadowKind>(
              tooltip: 'Add effect',
              icon: const Icon(Icons.add, size: 18),
              onSelected: (k) => _shadows([
                ...style.shadows,
                ShadowSpec(
                  kind: k,
                  offset: k == ShadowKind.drop || k == ShadowKind.inner ? const Vec2(0, 6) : Vec2.zero,
                  color: k == ShadowKind.outerGlow || k == ShadowKind.innerGlow
                      ? const Rgba(0xFF, 0xC5, 0x3D)
                      : Rgba.black,
                  opacity: k == ShadowKind.outerGlow ? 0.8 : 0.35,
                  blur: 10,
                )
              ]),
              itemBuilder: (_) => const [
                PopupMenuItem(value: ShadowKind.drop, child: Text('Drop shadow')),
                PopupMenuItem(value: ShadowKind.outerGlow, child: Text('Outer glow')),
                PopupMenuItem(value: ShadowKind.inner, child: Text('Inner shadow')),
                PopupMenuItem(value: ShadowKind.innerGlow, child: Text('Inner glow')),
              ],
            )),
        for (final (i, s) in style.shadows.indexed)
          _ShadowEditor(
            key: ValueKey('shadow$i'),
            spec: s,
            onChanged: (n) => _shadows([...style.shadows]..[i] = n, coalesce: 'shadow$i'),
            onRemove: () => _shadows([...style.shadows]..removeAt(i)),
          ),
      ]),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children, this.onRemove, this.leading});
  final String title;
  final List<Widget> children;
  final VoidCallback? onRemove;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: SxSpace.s),
        child: Material(
          color: context.sx.surfaceAlt,
          borderRadius: BorderRadius.circular(SxRadius.button),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(SxSpace.m, SxSpace.xs, SxSpace.xs, SxSpace.s),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                if (leading != null) leading!,
                Expanded(child: Text(title, style: Theme.of(context).textTheme.labelLarge)),
                if (onRemove != null)
                  IconButton(tooltip: 'Remove', icon: const Icon(Icons.close, size: 16), onPressed: onRemove),
              ]),
              Padding(
                padding: const EdgeInsets.only(right: SxSpace.s),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
              ),
            ]),
          ),
        ),
      );
}

class _OutlineEditor extends StatelessWidget {
  const _OutlineEditor(
      {super.key, required this.index, required this.spec, required this.onChanged, required this.onRemove});
  final int index;
  final OutlineSpec spec;
  final ValueChanged<OutlineSpec> onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final o = spec;
    return _Card(
      title: 'Outline ${index + 1}',
      leading: Checkbox(value: o.enabled, onChanged: (v) => onChanged(o.copyWith(enabled: v))),
      onRemove: onRemove,
      children: [
        SegmentedButton<OutlinePlacement>(
          segments: const [
            ButtonSegment(value: OutlinePlacement.outer, label: Text('Outer')),
            ButtonSegment(value: OutlinePlacement.inner, label: Text('Inner')),
          ],
          selected: {o.placement},
          onSelectionChanged: (s) => onChanged(o.copyWith(placement: s.first)),
        ),
        SliderRow(
            label: 'Thickness',
            value: o.width,
            min: 1,
            max: 40,
            defaultValue: 8,
            format: (v) => '${v.round()} px',
            onChanged: (v) => onChanged(o.copyWith(width: v))),
        SliderRow(
            label: 'Corner smoothness',
            value: o.smoothness,
            min: 0,
            max: 1,
            defaultValue: 0.5,
            format: (v) => '${(v * 100).round()}%',
            onChanged: (v) => onChanged(o.copyWith(smoothness: v))),
        SliderRow(
            label: 'Opacity',
            value: o.opacity,
            min: 0,
            max: 1,
            defaultValue: 1,
            format: (v) => '${(v * 100).round()}%',
            onChanged: (v) => onChanged(o.copyWith(opacity: v))),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Gradient'),
          value: o.gradient != null,
          onChanged: (v) => onChanged(v
              ? o.copyWith(
                  gradient: const GradientSpec(colors: [Rgba(0xFF, 0x5C, 0x7A), Rgba(0x5B, 0x3D, 0xF5)]))
              : o.copyWith(clearGradient: true)),
        ),
        if (o.gradient == null)
          ColorRow(value: o.color, onChanged: (c) => onChanged(o.copyWith(color: c)))
        else ...[
          for (final (i, c) in o.gradient!.colors.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ColorRow(
                label: 'Stop ${i + 1}',
                value: c,
                onChanged: (nc) => onChanged(o.copyWith(
                    gradient:
                        GradientSpec(colors: [...o.gradient!.colors]..[i] = nc, angle: o.gradient!.angle))),
              ),
            ),
          SliderRow(
              label: 'Angle',
              value: o.gradient!.angle * 180 / math.pi,
              min: 0,
              max: 360,
              format: (v) => '${v.round()}°',
              onChanged: (v) => onChanged(
                  o.copyWith(gradient: GradientSpec(colors: o.gradient!.colors, angle: v * math.pi / 180)))),
        ],
      ],
    );
  }
}

class _ShadowEditor extends StatelessWidget {
  const _ShadowEditor({super.key, required this.spec, required this.onChanged, required this.onRemove});
  final ShadowSpec spec;
  final ValueChanged<ShadowSpec> onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final s = spec;
    final hasOffset = s.kind == ShadowKind.drop || s.kind == ShadowKind.inner;
    return _Card(
      title: switch (s.kind) {
        ShadowKind.drop => 'Drop shadow',
        ShadowKind.inner => 'Inner shadow',
        ShadowKind.outerGlow => 'Outer glow',
        ShadowKind.innerGlow => 'Inner glow',
      },
      leading: Checkbox(value: s.enabled, onChanged: (v) => onChanged(s.copyWith(enabled: v))),
      onRemove: onRemove,
      children: [
        ColorRow(value: s.color, onChanged: (c) => onChanged(s.copyWith(color: c))),
        SliderRow(
            label: 'Opacity',
            value: s.opacity,
            min: 0,
            max: 1,
            format: (v) => '${(v * 100).round()}%',
            onChanged: (v) => onChanged(s.copyWith(opacity: v))),
        SliderRow(
            label: 'Blur',
            value: s.blur,
            min: 0,
            max: 40,
            format: (v) => '${v.round()} px',
            onChanged: (v) => onChanged(s.copyWith(blur: v))),
        SliderRow(
            label: 'Spread',
            value: s.spread,
            min: -10,
            max: 20,
            format: (v) => '${v.round()} px',
            onChanged: (v) => onChanged(s.copyWith(spread: v))),
        if (hasOffset) ...[
          SliderRow(
              label: 'Offset X',
              value: s.offset.x,
              min: -30,
              max: 30,
              format: (v) => '${v.round()}',
              onChanged: (v) => onChanged(s.copyWith(offset: Vec2(v, s.offset.y)))),
          SliderRow(
              label: 'Offset Y',
              value: s.offset.y,
              min: -30,
              max: 30,
              format: (v) => '${v.round()}',
              onChanged: (v) => onChanged(s.copyWith(offset: Vec2(s.offset.x, v)))),
        ],
      ],
    );
  }
}

// ======================================================= layer properties

class LayerPropertiesPanel extends StatelessWidget {
  const LayerPropertiesPanel({super.key, required this.editor});
  final EditorController editor;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: editor,
      builder: (context, _) {
        final l = editor.selectedLayer;
        if (l == null) {
          return Padding(
            padding: const EdgeInsets.all(SxSpace.l),
            child:
                Text('Select a layer to edit its properties.', style: TextStyle(color: context.sx.textMuted)),
          );
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ..._transform(context, l),
          ...switch (l) {
            ImageLayer() => _image(context, l),
            TextLayer() => _text(context, l),
            ShapeLayer() => _shape(context, l),
            DrawingLayer() => _drawing(context, l),
          },
        ]);
      },
    );
  }

  List<Widget> _transform(BuildContext context, Layer l) {
    final t = l.transform;
    void set(LayerTransform n) => editor.setTransform(l.id, n);
    return [
      const SectionHeader('Arrange'),
      Wrap(spacing: 4, children: [
        IconButton(
            tooltip: 'Centre',
            icon: const Icon(Icons.center_focus_strong_outlined),
            onPressed: editor.centerSelected),
        IconButton(
            tooltip: 'Rotate 90°',
            icon: const Icon(Icons.rotate_90_degrees_cw_outlined),
            onPressed: () => set(t.copyWith(rotation: t.rotation + math.pi / 2))),
        IconButton(
            tooltip: 'Flip horizontally',
            icon: const Icon(Icons.flip),
            onPressed: () => set(t.copyWith(flipX: !t.flipX))),
        IconButton(
            tooltip: 'Flip vertically',
            icon: const RotatedBox(quarterTurns: 1, child: Icon(Icons.flip)),
            onPressed: () => set(t.copyWith(flipY: !t.flipY))),
        IconButton(
            tooltip: 'Reset rotation',
            icon: const Icon(Icons.restart_alt),
            onPressed: () => set(t.copyWith(rotation: 0))),
      ]),
      SliderRow(
          label: 'Scale',
          value: t.scale,
          min: 0.02,
          max: math.max(4, t.scale),
          defaultValue: 1,
          format: (v) => '${(v * 100).round()}%',
          onChanged: (v) => set(t.copyWith(scale: v))),
      SliderRow(
          label: 'Rotation',
          value: ((t.rotation * 180 / math.pi) + 180) % 360 - 180,
          min: -180,
          max: 180,
          defaultValue: 0,
          format: (v) => '${v.round()}°',
          onChanged: (v) => set(t.copyWith(rotation: v * math.pi / 180))),
      SliderRow(
          label: 'Opacity',
          value: l.opacity,
          min: 0,
          max: 1,
          defaultValue: 1,
          format: (v) => '${(v * 100).round()}%',
          onChanged: (v) => editor.setOpacity(l.id, v)),
    ];
  }

  List<Widget> _image(BuildContext context, ImageLayer l) {
    final a = l.adjustments;
    void adj(Adjustments n) => editor.updateLayer(l.copyWith(adjustments: n), coalesce: 'adjust:${l.id}');
    return [
      const SectionHeader('Crop'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        ChoiceChip(
            label: const Text('Free'),
            selected: l.crop == null && l.cropShape == CropShape.rectangle,
            onSelected: (_) =>
                editor.updateLayer(l.copyWith(clearCrop: true, cropShape: CropShape.rectangle))),
        ActionChip(
            label: const Text('Square'),
            onPressed: () => editor.apply(StickerOps.aspectCrop(editor.document, l.id, aspect: 1))),
        ActionChip(
            label: const Text('Circle'),
            onPressed: () => editor
                .apply(StickerOps.aspectCrop(editor.document, l.id, aspect: 1, shape: CropShape.circle))),
        ActionChip(
            label: const Text('Rounded'),
            onPressed: () => editor.updateLayer(l.copyWith(
                cropShape: CropShape.roundedRectangle,
                cornerRadius: math.min(l.effectiveCrop.width, l.effectiveCrop.height) * 0.12))),
        ActionChip(
            label: const Text('4:3'),
            onPressed: () => editor.apply(StickerOps.aspectCrop(editor.document, l.id, aspect: 4 / 3))),
        ActionChip(
            label: const Text('16:9'),
            onPressed: () => editor.apply(StickerOps.aspectCrop(editor.document, l.id, aspect: 16 / 9))),
        ActionChip(
            avatar: const Icon(Icons.crop_free, size: 16),
            label: const Text('Trim empty space'),
            onPressed: editor.autoCropSelected),
      ]),
      if (l.crop != null) ..._cropSliders(l),
      const SectionHeader('Adjust'),
      SliderRow(
          label: 'Brightness',
          value: a.brightness,
          min: -1,
          max: 1,
          defaultValue: 0,
          format: _pct,
          onChanged: (v) => adj(a.copyWith(brightness: v))),
      SliderRow(
          label: 'Contrast',
          value: a.contrast,
          min: -1,
          max: 1,
          defaultValue: 0,
          format: _pct,
          onChanged: (v) => adj(a.copyWith(contrast: v))),
      SliderRow(
          label: 'Saturation',
          value: a.saturation,
          min: -1,
          max: 1,
          defaultValue: 0,
          format: _pct,
          onChanged: (v) => adj(a.copyWith(saturation: v))),
      SliderRow(
          label: 'Hue',
          value: a.hue,
          min: -180,
          max: 180,
          defaultValue: 0,
          format: (v) => '${v.round()}°',
          onChanged: (v) => adj(a.copyWith(hue: v))),
      SliderRow(
          label: 'Grayscale',
          value: a.grayscale,
          min: 0,
          max: 1,
          defaultValue: 0,
          format: _pct,
          onChanged: (v) => adj(a.copyWith(grayscale: v))),
      SliderRow(
          label: 'Sepia',
          value: a.sepia,
          min: 0,
          max: 1,
          defaultValue: 0,
          format: _pct,
          onChanged: (v) => adj(a.copyWith(sepia: v))),
      SliderRow(
          label: 'Blur',
          value: a.blur,
          min: 0,
          max: 20,
          defaultValue: 0,
          format: (v) => '${v.toStringAsFixed(1)} px',
          onChanged: (v) => adj(a.copyWith(blur: v))),
      SliderRow(
          label: 'Tint amount',
          value: a.tintAmount,
          min: 0,
          max: 1,
          defaultValue: 0,
          format: _pct,
          onChanged: (v) => adj(a.copyWith(tintAmount: v, tint: a.tint ?? const Rgba(0x5B, 0x3D, 0xF5)))),
      if (a.tintAmount > 0)
        ColorRow(value: a.tint ?? const Rgba(0x5B, 0x3D, 0xF5), onChanged: (c) => adj(a.copyWith(tint: c))),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(onPressed: () => adj(Adjustments.neutral), child: const Text('Reset adjustments')),
      ),
    ];
  }

  List<Widget> _cropSliders(ImageLayer l) {
    final c = l.effectiveCrop;
    final sw = l.sourceWidth.toDouble(), sh = l.sourceHeight.toDouble();
    void set(Rect2 r) => editor.updateLayer(l.copyWith(crop: r), coalesce: 'crop:${l.id}');
    return [
      SliderRow(
          label: 'Left',
          value: c.left,
          min: 0,
          max: sw - 1,
          format: (v) => '${v.round()}',
          onChanged: (v) => set(Rect2(v, c.top, (c.right - v).clamp(1, sw), c.height))),
      SliderRow(
          label: 'Top',
          value: c.top,
          min: 0,
          max: sh - 1,
          format: (v) => '${v.round()}',
          onChanged: (v) => set(Rect2(c.left, v, c.width, (c.bottom - v).clamp(1, sh)))),
      SliderRow(
          label: 'Width',
          value: c.width,
          min: 1,
          max: sw - c.left,
          format: (v) => '${v.round()}',
          onChanged: (v) => set(Rect2(c.left, c.top, v, c.height))),
      SliderRow(
          label: 'Height',
          value: c.height,
          min: 1,
          max: sh - c.top,
          format: (v) => '${v.round()}',
          onChanged: (v) => set(Rect2(c.left, c.top, c.width, v))),
    ];
  }

  List<Widget> _text(BuildContext context, TextLayer l) {
    final s = l.style;
    void set(TextStyleSpec n) => editor.updateLayer(l.copyWith(style: n), coalesce: 'text:${l.id}');
    final families = FontRegistry.instance.allFamilies;
    return [
      const SectionHeader('Text'),
      TextFormField(
        key: ValueKey('text-${l.id}'),
        initialValue: l.text,
        minLines: 1,
        maxLines: 4,
        decoration: const InputDecoration(hintText: 'Type something… 😀'),
        onChanged: (v) =>
            editor.updateLayer(l.copyWith(text: v, name: v.isEmpty ? 'Text' : v), coalesce: 'text:${l.id}'),
      ),
      const SizedBox(height: SxSpace.s),
      DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: families.contains(s.fontFamily) ? s.fontFamily : null,
        decoration: const InputDecoration(labelText: 'Font'),
        items: [
          for (final f in families)
            DropdownMenuItem(value: f, child: Text(f, style: TextStyle(fontFamily: f)))
        ],
        onChanged: (f) => f == null ? null : set(s.copyWith(fontFamily: f)),
      ),
      SliderRow(
          label: 'Size',
          value: s.fontSize,
          min: 12,
          max: 200,
          defaultValue: 56,
          format: (v) => '${v.round()}',
          onChanged: (v) => set(s.copyWith(fontSize: v))),
      Wrap(spacing: 4, children: [
        _Toggle(
            icon: Icons.format_bold,
            tooltip: 'Bold',
            on: s.bold,
            onTap: () => set(s.copyWith(bold: !s.bold))),
        _Toggle(
            icon: Icons.format_italic,
            tooltip: 'Italic',
            on: s.italic,
            onTap: () => set(s.copyWith(italic: !s.italic))),
        _Toggle(
            icon: Icons.format_underline,
            tooltip: 'Underline',
            on: s.underline,
            onTap: () => set(s.copyWith(underline: !s.underline))),
        const SizedBox(width: 8),
        for (final (a, icon) in [
          (TextAlign2.left, Icons.format_align_left),
          (TextAlign2.center, Icons.format_align_center),
          (TextAlign2.right, Icons.format_align_right),
        ])
          _Toggle(
              icon: icon,
              tooltip: 'Align ${a.name}',
              on: s.align == a,
              onTap: () => set(s.copyWith(align: a))),
      ]),
      ColorRow(label: 'Fill', value: s.color, onChanged: (c) => set(s.copyWith(color: c))),
      const SizedBox(height: SxSpace.s),
      SliderRow(
          label: 'Outline',
          value: s.strokeWidth,
          min: 0,
          max: 20,
          defaultValue: 6,
          format: (v) => '${v.round()} px',
          onChanged: (v) => set(s.copyWith(strokeWidth: v))),
      if (s.strokeWidth > 0)
        ColorRow(value: s.strokeColor, onChanged: (c) => set(s.copyWith(strokeColor: c))),
      SliderRow(
          label: 'Letter spacing',
          value: s.letterSpacing,
          min: -5,
          max: 30,
          defaultValue: 0,
          onChanged: (v) => set(s.copyWith(letterSpacing: v))),
      SliderRow(
          label: 'Line spacing',
          value: s.lineHeight,
          min: 0.7,
          max: 2.5,
          defaultValue: 1.1,
          onChanged: (v) => set(s.copyWith(lineHeight: v))),
      SliderRow(
          label: 'Curve',
          value: s.curve,
          min: -300,
          max: 300,
          defaultValue: 0,
          format: (v) => '${v.round()}°',
          onChanged: (v) => set(s.copyWith(curve: v))),
      SwitchListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: const Text('Text shadow'),
        value: s.shadow != null,
        onChanged: (v) => set(v
            ? s.copyWith(shadow: const ShadowSpec(opacity: 0.5, offset: Vec2(0, 3), blur: 4))
            : s.copyWith(clearShadow: true)),
      ),
      const SectionHeader('Background'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final k in TextBackgroundKind.values)
          ChoiceChip(
            label: Text(switch (k) {
              TextBackgroundKind.none => 'None',
              TextBackgroundKind.box => 'Box',
              TextBackgroundKind.rounded => 'Rounded',
              TextBackgroundKind.pill => 'Pill',
              TextBackgroundKind.speechBubble => 'Speech bubble',
            }),
            selected: s.backgroundKind == k,
            onSelected: (_) => set(s.copyWith(backgroundKind: k)),
          ),
      ]),
      if (s.backgroundKind != TextBackgroundKind.none) ...[
        const SizedBox(height: SxSpace.s),
        ColorRow(value: s.backgroundColor, onChanged: (c) => set(s.copyWith(backgroundColor: c))),
        SliderRow(
            label: 'Padding',
            value: s.backgroundPadding,
            min: 0,
            max: 48,
            defaultValue: 12,
            onChanged: (v) => set(s.copyWith(backgroundPadding: v))),
      ],
    ];
  }

  List<Widget> _shape(BuildContext context, ShapeLayer l) {
    void set(ShapeLayer n) => editor.updateLayer(n, coalesce: 'shape:${l.id}');
    return [
      const SectionHeader('Shape'),
      DropdownButtonFormField<ShapeKind>(
        isExpanded: true,
        initialValue: l.shape,
        items: [for (final k in ShapeKind.values) DropdownMenuItem(value: k, child: Text(shapeLabel(k)))],
        onChanged: (k) => k == null ? null : set(l.copyWith(shape: k, name: shapeLabel(k))),
      ),
      SliderRow(
          label: 'Width',
          value: l.width,
          min: 8,
          max: 512,
          format: (v) => '${v.round()}',
          onChanged: (v) => set(l.copyWith(width: v))),
      SliderRow(
          label: 'Height',
          value: l.height,
          min: 8,
          max: 512,
          format: (v) => '${v.round()}',
          onChanged: (v) => set(l.copyWith(height: v))),
      if (l.shape == ShapeKind.star || l.shape == ShapeKind.burst)
        SliderRow(
            label: 'Points',
            value: l.points.toDouble(),
            min: 3,
            max: 16,
            format: (v) => '${v.round()}',
            onChanged: (v) => set(l.copyWith(points: v.round()))),
      if (l.shape == ShapeKind.roundedRectangle)
        SliderRow(
            label: 'Corner radius',
            value: l.cornerRadius,
            min: 0,
            max: 120,
            onChanged: (v) => set(l.copyWith(cornerRadius: v))),
      ColorRow(label: 'Fill', value: l.fill, onChanged: (c) => set(l.copyWith(fill: c, clearGradient: true))),
      const SizedBox(height: SxSpace.s),
      SliderRow(
          label: 'Stroke',
          value: l.strokeWidth,
          min: 0,
          max: 20,
          format: (v) => '${v.round()} px',
          onChanged: (v) => set(l.copyWith(strokeWidth: v))),
      if (l.strokeWidth > 0)
        ColorRow(value: l.strokeColor, onChanged: (c) => set(l.copyWith(strokeColor: c))),
    ];
  }

  List<Widget> _drawing(BuildContext context, DrawingLayer l) => [
        const SectionHeader('Drawing'),
        Text('${l.strokes.length} stroke${l.strokes.length == 1 ? '' : 's'}. Use the Draw tool to add more.'),
        TextButton(
          onPressed: l.strokes.isEmpty
              ? null
              : () => editor.updateLayer(l.copyWith(strokes: l.strokes.sublist(0, l.strokes.length - 1))),
          child: const Text('Remove last stroke'),
        ),
      ];
}

String _pct(double v) => '${(v * 100).round()}%';

String shapeLabel(ShapeKind k) => switch (k) {
      ShapeKind.rectangle => 'Rectangle',
      ShapeKind.roundedRectangle => 'Rounded rectangle',
      ShapeKind.ellipse => 'Circle',
      ShapeKind.star => 'Star',
      ShapeKind.heart => 'Heart',
      ShapeKind.arrow => 'Arrow',
      ShapeKind.speechBubble => 'Speech bubble',
      ShapeKind.thoughtBubble => 'Thought bubble',
      ShapeKind.burst => 'Burst',
      ShapeKind.sparkle => 'Sparkle',
      ShapeKind.line => 'Line',
    };

class _Toggle extends StatelessWidget {
  const _Toggle({required this.icon, required this.tooltip, required this.on, required this.onTap});
  final IconData icon;
  final String tooltip;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        isSelected: on,
        icon: Icon(icon),
        style: IconButton.styleFrom(
          backgroundColor: on ? context.sx.violet.withValues(alpha: 0.16) : null,
          foregroundColor: on ? context.sx.violet : null,
        ),
        onPressed: onTap,
      );
}

// ============================================================ cut-out panel

/// Background-removal tools. [autoRemove] is null when no optional model is
/// installed; the panel then explains how to enable it.
class CutoutPanel extends StatelessWidget {
  const CutoutPanel({super.key, required this.editor, this.autoRemove, this.onManageModels});
  final EditorController editor;
  final Future<void> Function()? autoRemove;
  final VoidCallback? onManageModels;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: editor,
      builder: (context, _) {
        final t = editor.tool;
        final hasImage = editor.maskTarget != null;
        if (!hasImage) {
          return Padding(
            padding: const EdgeInsets.all(SxSpace.l),
            child: Text('Add a photo layer to remove its background.',
                style: TextStyle(color: context.sx.textMuted)),
          );
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHeader('Quick'),
          FilledButton.icon(
            icon: const Icon(Icons.auto_fix_high),
            label: const Text('Remove plain background'),
            onPressed: () async {
              final ok = await editor.removePlainBackground();
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('The background is too busy for automatic plain-background removal. '
                        'Try Mark keep / Mark remove, the magic wand, or the eraser.')));
              }
            },
          ),
          const SizedBox(height: SxSpace.s),
          OutlinedButton.icon(
            icon: const Icon(Icons.psychology_alt_outlined),
            label:
                Text(autoRemove == null ? 'AI subject cut-out (model not installed)' : 'AI subject cut-out'),
            onPressed: autoRemove ?? onManageModels,
          ),
          const SectionHeader('Tools'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final tool in const [
              EditorTool.erase,
              EditorTool.restore,
              EditorTool.magicWand,
              EditorTool.colorKey,
              EditorTool.keepScribble,
              EditorTool.removeScribble,
            ])
              ChoiceChip(
                avatar: Icon(_toolIcon(tool), size: 16),
                label: Text(tool.label),
                selected: t == tool,
                onSelected: (_) => editor.tool = tool,
              ),
          ]),
          if (t.paintsMask) ...[
            SliderRow(
                label: 'Brush size',
                value: editor.brush.size,
                min: 2,
                max: 200,
                defaultValue: 36,
                format: (v) => '${v.round()} px',
                onChanged: (v) {
                  editor.brush = BrushSpec(size: v, hardness: editor.brush.hardness);
                  editor.tool = t;
                }),
            SliderRow(
                label: 'Hardness',
                value: editor.brush.hardness,
                min: 0,
                max: 1,
                defaultValue: 0.7,
                format: _pct,
                onChanged: (v) {
                  editor.brush = BrushSpec(size: editor.brush.size, hardness: v);
                  editor.tool = t;
                }),
          ],
          if (t == EditorTool.magicWand) ...[
            SliderRow(
                label: 'Tolerance',
                value: editor.wandTolerance,
                min: 1,
                max: 100,
                defaultValue: 22,
                format: (v) => '${v.round()}',
                onChanged: (v) {
                  editor.wandTolerance = v;
                  editor.tool = t;
                }),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Contiguous'),
              value: editor.wandContiguous,
              onChanged: (v) {
                editor.wandContiguous = v;
                editor.tool = t;
              },
            ),
            Text('Click/tap an area to remove it.',
                style: TextStyle(color: context.sx.textMuted, fontSize: 12)),
          ],
          if (t == EditorTool.colorKey) ...[
            SliderRow(
                label: 'Tolerance',
                value: editor.colorKeyTolerance,
                min: 1,
                max: 100,
                defaultValue: 20,
                format: (v) => '${v.round()}',
                onChanged: (v) {
                  editor.colorKeyTolerance = v;
                  editor.tool = t;
                }),
            Text('Click/tap a colour to remove it everywhere.',
                style: TextStyle(color: context.sx.textMuted, fontSize: 12)),
          ],
          if (t.isScribble) ...[
            Text('Paint green marks on what to keep and red marks on what to remove, then apply.',
                style: TextStyle(color: context.sx.textMuted, fontSize: 12)),
            const SizedBox(height: SxSpace.s),
            FilledButton(
              onPressed: editor.scribbleKeep.isNotEmpty && editor.scribbleRemove.isNotEmpty
                  ? editor.applyScribbles
                  : null,
              child: const Text('Apply marks'),
            ),
          ],
          const SectionHeader('Refine edges'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            ActionChip(label: const Text('Smooth edges'), onPressed: () => editor.refineMask()),
            ActionChip(
                label: const Text('Shrink 1 px'), onPressed: () => editor.refineMask(grow: -1, feather: 0.6)),
            ActionChip(
                label: const Text('Grow 1 px'), onPressed: () => editor.refineMask(grow: 1, feather: 0.6)),
            ActionChip(label: const Text('Feather'), onPressed: () => editor.refineMask(feather: 2.5)),
            ActionChip(label: const Text('Invert'), onPressed: editor.invertMask),
            ActionChip(label: const Text('Reset cut-out'), onPressed: editor.resetMask),
          ]),
        ]);
      },
    );
  }
}

IconData _toolIcon(EditorTool t) => switch (t) {
      EditorTool.move => Icons.open_with,
      EditorTool.erase => Icons.auto_fix_off_outlined,
      EditorTool.restore => Icons.brush_outlined,
      EditorTool.magicWand => Icons.auto_awesome_outlined,
      EditorTool.colorKey => Icons.colorize_outlined,
      EditorTool.keepScribble => Icons.add_circle_outline,
      EditorTool.removeScribble => Icons.remove_circle_outline,
      EditorTool.draw => Icons.gesture,
    };

IconData toolIcon(EditorTool t) => _toolIcon(t);

// ============================================================== layers

class LayersPanel extends StatelessWidget {
  const LayersPanel({super.key, required this.editor, this.dense = true});
  final EditorController editor;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: editor,
      builder: (context, _) {
        final layers = editor.document.layers.reversed.toList(); // top first
        final sx = context.sx;
        return ReorderableListView.builder(
          shrinkWrap: true,
          buildDefaultDragHandles: false,
          physics: const ClampingScrollPhysics(),
          itemCount: layers.length,
          onReorderItem: (oldIndex, newIndex) {
            final id = layers[oldIndex].id;
            // UI index 0 is the top; model index 0 is the bottom.
            editor.moveLayer(id, layers.length - 1 - newIndex);
          },
          itemBuilder: (context, i) {
            final l = layers[i];
            final selected = l.id == editor.selectedLayerId;
            return Material(
              key: ValueKey(l.id),
              color: selected ? sx.violet.withValues(alpha: 0.12) : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              child: ListTile(
                dense: dense,
                visualDensity: dense ? VisualDensity.compact : null,
                contentPadding: const EdgeInsets.only(left: 4, right: 0),
                leading: ReorderableDragStartListener(
                  index: i,
                  child: Icon(
                      switch (l) {
                        ImageLayer() => Icons.image_outlined,
                        TextLayer() => Icons.title,
                        ShapeLayer() => Icons.category_outlined,
                        DrawingLayer() => Icons.gesture,
                      },
                      size: 18),
                ),
                title: Text(l.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: l.visible ? sx.text : sx.textMuted)),
                onTap: () => editor.select(l.id),
                onLongPress: () => _menu(context, l),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    tooltip: l.visible ? 'Hide' : 'Show',
                    icon:
                        Icon(l.visible ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                    onPressed: () => editor.toggleVisible(l.id),
                  ),
                  IconButton(
                    tooltip: l.locked ? 'Unlock' : 'Lock',
                    icon: Icon(l.locked ? Icons.lock : Icons.lock_open_outlined, size: 18),
                    onPressed: () => editor.toggleLocked(l.id),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'More',
                    icon: const Icon(Icons.more_vert, size: 18),
                    onSelected: (v) => _action(context, l, v),
                    itemBuilder: (_) => _items(l),
                  ),
                ]),
              ),
            );
          },
        );
      },
    );
  }

  List<PopupMenuEntry<String>> _items(Layer l) => const [
        PopupMenuItem(value: 'rename', child: Text('Rename…')),
        PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
        PopupMenuItem(value: 'front', child: Text('Bring to front')),
        PopupMenuItem(value: 'back', child: Text('Send to back')),
        PopupMenuDivider(),
        PopupMenuItem(value: 'delete', child: Text('Delete')),
      ];

  Future<void> _menu(BuildContext context, Layer l) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (v, label, icon) in const [
            ('rename', 'Rename', Icons.drive_file_rename_outline),
            ('duplicate', 'Duplicate', Icons.copy_all_outlined),
            ('front', 'Bring to front', Icons.flip_to_front),
            ('back', 'Send to back', Icons.flip_to_back),
            ('delete', 'Delete', Icons.delete_outline),
          ])
            ListTile(leading: Icon(icon), title: Text(label), onTap: () => Navigator.pop(c, v)),
        ]),
      ),
    );
    if (v != null && context.mounted) await _action(context, l, v);
  }

  Future<void> _action(BuildContext context, Layer l, String v) async {
    editor.select(l.id);
    switch (v) {
      case 'rename':
        final name = await promptText(context, title: 'Rename layer', initial: l.name);
        if (name != null && name.trim().isNotEmpty) editor.rename(l.id, name.trim());
      case 'duplicate':
        editor.duplicateSelected();
      case 'front':
        editor.moveLayer(l.id, editor.document.layers.length - 1);
      case 'back':
        editor.moveLayer(l.id, 0);
      case 'delete':
        if (l.locked) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Unlock the layer before deleting it.')));
        } else {
          editor.deleteSelected();
        }
    }
  }
}

/// Simple text prompt dialog.
Future<String?> promptText(BuildContext context,
    {required String title, String initial = '', String? hint, String action = 'Save'}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(c, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: Text(action)),
      ],
    ),
  );
}

// ========================================================= add elements

const decorEmojis = [
  '😀',
  '😂',
  '🥹',
  '😍',
  '😎',
  '🤔',
  '😭',
  '🔥',
  '❤️',
  '👍',
  '🙏',
  '🎉',
  '✨',
  '💯',
  '👀',
  '🥳'
];

/// Factory for new elements so both editions add identical layers.
abstract final class Elements {
  static TextLayer text(String text, {double canvas = 512}) => TextLayer(
        id: Ids.next(),
        name: text,
        text: text,
        transform: LayerTransform(position: Vec2(canvas / 2, canvas * 0.82)),
      );

  static TextLayer caption(String text, {double canvas = 512}) => TextLayer(
        id: Ids.next(),
        name: text,
        text: text,
        style: const TextStyleSpec(
            fontSize: 44,
            color: Rgba.black,
            strokeWidth: 0,
            backgroundKind: TextBackgroundKind.pill,
            backgroundColor: Rgba.white),
        transform: LayerTransform(position: Vec2(canvas / 2, canvas * 0.86)),
      );

  static TextLayer speech(String text, {double canvas = 512}) => TextLayer(
        id: Ids.next(),
        name: text,
        text: text,
        style: const TextStyleSpec(
            fontSize: 40,
            color: Rgba.black,
            strokeWidth: 0,
            backgroundKind: TextBackgroundKind.speechBubble,
            backgroundColor: Rgba.white),
        transform: LayerTransform(position: Vec2(canvas * 0.68, canvas * 0.2)),
      );

  static TextLayer emoji(String e, {double canvas = 512}) => TextLayer(
        id: Ids.next(),
        name: e,
        text: e,
        style: const TextStyleSpec(fontSize: 96, strokeWidth: 0, bold: false),
        transform: LayerTransform(position: Vec2(canvas * 0.78, canvas * 0.22)),
      );

  static ShapeLayer shape(ShapeKind k, {double canvas = 512}) => ShapeLayer(
        id: Ids.next(),
        name: shapeLabel(k),
        shape: k,
        width: k == ShapeKind.arrow || k == ShapeKind.line ? 180 : 140,
        height: k == ShapeKind.arrow ? 90 : (k == ShapeKind.line ? 24 : 140),
        fill: switch (k) {
          ShapeKind.heart => const Rgba(0xFF, 0x3B, 0x6B),
          ShapeKind.star || ShapeKind.sparkle || ShapeKind.burst => const Rgba(0xFF, 0xC5, 0x3D),
          ShapeKind.speechBubble || ShapeKind.thoughtBubble => Rgba.white,
          _ => const Rgba(0x5B, 0x3D, 0xF5),
        },
        strokeColor: k == ShapeKind.speechBubble || k == ShapeKind.thoughtBubble ? Rgba.black : Rgba.white,
        strokeWidth: k == ShapeKind.line ? 0 : 5,
        transform: LayerTransform(position: Vec2(canvas * 0.25, canvas * 0.22)),
      );
}
