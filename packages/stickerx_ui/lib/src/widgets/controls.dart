import 'dart:io';

import 'package:flutter/material.dart';
import 'package:stickerx_core/stickerx_core.dart';

import '../theme/tokens.dart';

Color toColor(Rgba c) => Color.fromARGB(c.a, c.r, c.g, c.b);
Rgba toRgba(Color c) => Rgba((c.r * 255).round(), (c.g * 255).round(),
    (c.b * 255).round(), (c.a * 255).round());

/// Uppercase micro header for panel sections.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(0, SxSpace.l, 0, SxSpace.s),
        child: Row(children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title.toUpperCase(),
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: context.sx.textMuted)),
            ),
          ),
          if (trailing != null) trailing!,
        ]),
      );
}

/// Label · value · slider. Double-tap the label to reset.
class SliderRow extends StatelessWidget {
  const SliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.defaultValue,
    this.format,
    this.onChangeEnd,
  });

  final String label;
  final double value, min, max;
  final double? defaultValue;
  final String Function(double)? format;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final v = value.clamp(min, max);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: GestureDetector(
            onDoubleTap: defaultValue == null ? null : () => onChanged(defaultValue!),
            child: Tooltip(
              message: defaultValue == null ? '' : 'Double-click to reset',
              child: Text(label, style: t.labelMedium),
            ),
          ),
        ),
        Text(format?.call(v) ?? v.toStringAsFixed(v.abs() < 10 ? 1 : 0),
            style: t.labelMedium?.copyWith(
                color: context.sx.textMuted,
                fontFeatures: const [FontFeature.tabularFigures()])),
      ]),
      Slider(
        value: v,
        min: min,
        max: max,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
        semanticFormatterCallback: (x) => '$label ${format?.call(x) ?? x.toStringAsFixed(1)}',
      ),
    ]);
  }
}

/// Default StickerX palette for quick colour picks.
const sxQuickPalette = <Rgba>[
  Rgba.white, Rgba.black, Rgba(0x5B, 0x3D, 0xF5), Rgba(0xFF, 0x5C, 0x7A),
  Rgba(0xFF, 0xC5, 0x3D), Rgba(0x1F, 0xB9, 0x8A), Rgba(0x3B, 0x82, 0xF6),
  Rgba(0xF9, 0x73, 0x16), Rgba(0xEC, 0x48, 0x99), Rgba(0x8B, 0x5C, 0xF6),
  Rgba(0x10, 0xB9, 0x81), Rgba(0x6B, 0x72, 0x80),
];

/// Row of swatches plus a custom-colour button (HSV picker dialog).
class ColorRow extends StatelessWidget {
  const ColorRow({
    super.key,
    required this.value,
    required this.onChanged,
    this.palette = sxQuickPalette,
    this.label,
  });

  final Rgba value;
  final ValueChanged<Rgba> onChanged;
  final List<Rgba> palette;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (label != null)
        Padding(
          padding: const EdgeInsets.only(bottom: SxSpace.xs),
          child: Text(label!, style: Theme.of(context).textTheme.labelMedium),
        ),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final c in palette)
          _Swatch(color: c, selected: c.argb32 == value.argb32, onTap: () => onChanged(c)),
        Tooltip(
          message: 'Custom colour',
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () async {
              final picked = await showDialog<Rgba>(
                  context: context, builder: (_) => HsvPickerDialog(initial: value));
              if (picked != null) onChanged(picked);
            },
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: context.sx.border),
                gradient: const SweepGradient(colors: [
                  Colors.red, Colors.yellow, Colors.green, Colors.cyan,
                  Colors.blue, Colors.purple, Colors.red,
                ]),
              ),
            ),
          ),
        ),
      ]),
    ]);
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.selected, required this.onTap});
  final Rgba color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label: 'Colour ${color.hex}',
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: toColor(color),
              shape: BoxShape.circle,
              border: Border.all(
                  color: selected ? context.sx.violet : context.sx.border,
                  width: selected ? 2.5 : 1),
            ),
          ),
        ),
      );
}

/// Simple HSV + alpha colour picker with hex entry.
class HsvPickerDialog extends StatefulWidget {
  const HsvPickerDialog({super.key, required this.initial});
  final Rgba initial;

  @override
  State<HsvPickerDialog> createState() => _HsvPickerDialogState();
}

class _HsvPickerDialogState extends State<HsvPickerDialog> {
  late HSVColor hsv = HSVColor.fromColor(toColor(widget.initial));
  late final hexCtrl = TextEditingController(text: widget.initial.hex);

  Rgba get value => toRgba(hsv.toColor());

  void _set(HSVColor c) => setState(() {
        hsv = c;
        hexCtrl.text = value.hex;
      });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Custom colour'),
      content: SizedBox(
        width: 300,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            height: 48,
            decoration: BoxDecoration(
                color: hsv.toColor(),
                borderRadius: BorderRadius.circular(SxRadius.button),
                border: Border.all(color: context.sx.border)),
          ),
          SliderRow(label: 'Hue', value: hsv.hue, min: 0, max: 360, format: (v) => '${v.round()}°',
              onChanged: (v) => _set(hsv.withHue(v))),
          SliderRow(label: 'Saturation', value: hsv.saturation, min: 0, max: 1,
              format: (v) => '${(v * 100).round()}%', onChanged: (v) => _set(hsv.withSaturation(v))),
          SliderRow(label: 'Brightness', value: hsv.value, min: 0, max: 1,
              format: (v) => '${(v * 100).round()}%', onChanged: (v) => _set(hsv.withValue(v))),
          SliderRow(label: 'Opacity', value: hsv.alpha, min: 0, max: 1,
              format: (v) => '${(v * 100).round()}%', onChanged: (v) => _set(hsv.withAlpha(v))),
          TextField(
            controller: hexCtrl,
            decoration: const InputDecoration(labelText: 'Hex (#RRGGBBAA)'),
            onSubmitted: (t) {
              try {
                setState(() => hsv = HSVColor.fromColor(toColor(Rgba.hex(t))));
              } on FormatException {
                // keep previous value
              }
            },
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, value), child: const Text('Use colour')),
      ],
    );
  }
}

/// Gallery thumbnail of a saved sticker (cached render on disk).
class StickerThumb extends StatelessWidget {
  const StickerThumb({super.key, required this.file, this.size = 96, this.selected = false});
  final File file;
  final double size;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final sx = context.sx;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: sx.surfaceAlt,
        borderRadius: BorderRadius.circular(SxRadius.button),
        border: Border.all(color: selected ? sx.violet : Colors.transparent, width: 2),
      ),
      padding: const EdgeInsets.all(6),
      child: file.existsSync()
          ? Image(
              image: VersionedFileImage(file, file.lastModifiedSync()),
              fit: BoxFit.contain,
              gaplessPlayback: true)
          : Icon(Icons.image_outlined, color: sx.textMuted),
    );
  }
}

/// A [FileImage] whose cache identity includes the file's modification
/// time. Plain [FileImage] is cached by path alone, so a thumbnail that is
/// rewritten in place (after an edit) would keep showing the old pixels.
class VersionedFileImage extends FileImage {
  const VersionedFileImage(super.file, this.modified);
  final DateTime modified;

  @override
  bool operator ==(Object other) =>
      other is VersionedFileImage &&
      other.file.path == file.path &&
      other.modified == modified &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(file.path, modified, scale);
}

/// Export readiness summary for a pack.
class ValidationPill extends StatelessWidget {
  const ValidationPill(this.report, {super.key});
  final ValidationReport report;

  @override
  Widget build(BuildContext context) {
    final sx = context.sx;
    final errors = report.errors.length, warnings = report.warnings.length;
    final (color, text, icon) = errors > 0
        ? (sx.coral, 'Fix $errors issue${errors == 1 ? '' : 's'}', Icons.error_outline)
        : warnings > 0
            ? (sx.warning, '$warnings warning${warnings == 1 ? '' : 's'}', Icons.warning_amber_rounded)
            : (sx.mint, 'Ready to export', Icons.check_circle_outline);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

/// Lists validation issues with icons.
class ValidationList extends StatelessWidget {
  const ValidationList(this.report, {super.key, this.nameOf});
  final ValidationReport report;
  final String Function(String stickerId)? nameOf;

  @override
  Widget build(BuildContext context) {
    final sx = context.sx;
    if (report.issues.isEmpty) {
      return Row(children: [
        Icon(Icons.check_circle, color: sx.mint, size: 18),
        const SizedBox(width: 8),
        const Text('Everything looks good for WhatsApp.'),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final i in report.issues)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(
              switch (i.severity) {
                IssueSeverity.error => Icons.error,
                IssueSeverity.warning => Icons.warning_amber_rounded,
                IssueSeverity.info => Icons.info_outline,
              },
              size: 16,
              color: switch (i.severity) {
                IssueSeverity.error => sx.danger,
                IssueSeverity.warning => sx.warning,
                IssueSeverity.info => sx.textMuted,
              },
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(i.message)),
          ]),
        ),
    ]);
  }
}

/// Shows a sticker as it appears in a chat at WhatsApp's real on-screen size
/// (~ 120–160 logical px), on light and dark chat wallpapers.
class ChatPreview extends StatelessWidget {
  const ChatPreview({super.key, required this.image, this.dark = false, this.stickerSize = 140});
  final ImageProvider image;
  final bool dark;
  final double stickerSize;

  @override
  Widget build(BuildContext context) {
    final bg = dark ? const Color(0xFF0B141A) : const Color(0xFFEFEAE2);
    final bubble = dark ? const Color(0xFF005C4B) : const Color(0xFFD9FDD3);
    final textC = dark ? const Color(0xFFE9EDEF) : const Color(0xFF111B21);
    final other = dark ? const Color(0xFF202C33) : Colors.white;
    return Container(
      color: bg,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: other, borderRadius: BorderRadius.circular(8)),
            child: Text('Look what I made 👀', style: TextStyle(color: textC)),
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: Image(image: image, width: stickerSize, height: stickerSize, filterQuality: FilterQuality.medium),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: bubble, borderRadius: BorderRadius.circular(8)),
            child: Text('Made with StickerX', style: TextStyle(color: textC)),
          ),
        ),
      ]),
    );
  }
}

/// The StickerX mark + wordmark.
class SxLogo extends StatelessWidget {
  const SxLogo({super.key, this.size = 28, this.showWordmark = true, this.markAsset = 'assets/mark.png'});
  final double size;
  final bool showWordmark;
  final String markAsset;

  @override
  Widget build(BuildContext context) {
    final sx = context.sx;
    return Semantics(
      label: 'StickerX',
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Image.asset(markAsset, width: size, height: size),
        if (showWordmark) ...[
          SizedBox(width: size * 0.25),
          Text.rich(
            TextSpan(children: [
              const TextSpan(text: 'Sticker'),
              TextSpan(text: 'X', style: TextStyle(color: sx.coral)),
            ]),
            style: TextStyle(fontSize: size * 0.72, fontWeight: FontWeight.w800, letterSpacing: -0.5, color: sx.text),
          ),
        ],
      ]),
    );
  }
}
