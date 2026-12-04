import 'package:meta/meta.dart';

import '../geometry/affine.dart';
import 'color.dart';
import 'document.dart';
import 'layers.dart';
import 'style.dart';

/// A reusable bundle of editing settings ("style preset").
///
/// Presets carry only *style*, never content, so they can be applied to any
/// sticker or batch of stickers.
@immutable
class StylePreset {
  const StylePreset({
    required this.id,
    required this.name,
    this.style = StickerStyle.none,
    this.adjustments,
    this.textStyle,
    this.background,
    this.builtIn = false,
  });

  final String id;
  final String name;
  final StickerStyle style;

  /// Applied to every image layer when set.
  final Adjustments? adjustments;

  /// Default for new text layers when set.
  final TextStyleSpec? textStyle;
  final BackgroundSpec? background;
  final bool builtIn;

  StickerDocument applyTo(StickerDocument d) {
    return d.copyWith(
      style: style,
      background: background ?? d.background,
      updatedAt: DateTime.now().toUtc(),
      layers: [
        for (final l in d.layers)
          if (l is ImageLayer && adjustments != null)
            l.copyWith(adjustments: adjustments)
          else if (l is TextLayer && textStyle != null)
            l.copyWith(style: textStyle)
          else
            l
      ],
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'style': style.toJson(),
        if (adjustments != null) 'adjust': adjustments!.toJson(),
        if (textStyle != null) 'text': textStyle!.toJson(),
        if (background != null) 'background': background!.toJson(),
      };

  static StylePreset fromJson(Object? j) {
    final m = j as Map<String, Object?>;
    return StylePreset(
      id: m['id'] as String,
      name: m['name'] as String,
      style: StickerStyle.fromJson(m['style']),
      adjustments: m['adjust'] == null ? null : Adjustments.fromJson(m['adjust']),
      textStyle: m['text'] == null ? null : TextStyleSpec.fromJson(m['text']),
      background:
          m['background'] == null ? null : BackgroundSpec.fromJson(m['background']),
    );
  }

  /// Presets shipped with the app.
  static const builtIns = <StylePreset>[
    StylePreset(id: 'builtin.classic', name: 'Classic white', builtIn: true,
        style: StickerStyle.classic),
    StylePreset(id: 'builtin.none', name: 'Clean cut', builtIn: true),
    StylePreset(
      id: 'builtin.bold-black',
      name: 'Bold black',
      builtIn: true,
      style: StickerStyle(outlines: [OutlineSpec(width: 10, color: Rgba.black)]),
    ),
    StylePreset(
      id: 'builtin.double',
      name: 'Double pop',
      builtIn: true,
      style: StickerStyle(
        outlines: [
          OutlineSpec(width: 6, color: Rgba.white),
          OutlineSpec(width: 5, color: Rgba(0x6C, 0x4D, 0xFF)),
        ],
        shadows: [ShadowSpec(opacity: 0.3, offset: Vec2(0, 4), blur: 6)],
      ),
    ),
    StylePreset(
      id: 'builtin.neon',
      name: 'Neon glow',
      builtIn: true,
      style: StickerStyle(
        outlines: [OutlineSpec(width: 4, color: Rgba(0x00, 0xF0, 0xFF))],
        shadows: [
          ShadowSpec(
              kind: ShadowKind.outerGlow,
              color: Rgba(0x00, 0xF0, 0xFF),
              opacity: 0.8,
              blur: 14,
              spread: 2),
        ],
      ),
    ),
    StylePreset(
      id: 'builtin.rainbow',
      name: 'Rainbow edge',
      builtIn: true,
      style: StickerStyle(outlines: [
        OutlineSpec(width: 4, color: Rgba.white),
        OutlineSpec(
          width: 8,
          gradient: GradientSpec(colors: [
            Rgba(0xFF, 0x3B, 0x6B),
            Rgba(0xFF, 0xB0, 0x20),
            Rgba(0x3D, 0xDC, 0x84),
            Rgba(0x3B, 0x82, 0xF6),
            Rgba(0xA8, 0x55, 0xF7),
          ]),
        ),
      ]),
    ),
    StylePreset(
      id: 'builtin.retro',
      name: 'Retro print',
      builtIn: true,
      style: StickerStyle(outlines: [OutlineSpec(width: 8, color: Rgba(0xFF, 0xF4, 0xE0))]),
      adjustments: Adjustments(sepia: 0.6, contrast: 0.15, saturation: -0.2),
    ),
  ];
}
