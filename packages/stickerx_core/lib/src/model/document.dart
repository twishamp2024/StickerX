import 'dart:math' as math;

import 'package:meta/meta.dart';

import '../geometry/affine.dart';
import 'color.dart';
import 'layers.dart';
import 'style.dart';

/// Generates collision-resistant ids without network or platform services.
class Ids {
  Ids._();
  static final _rng = math.Random.secure();

  /// 16 lowercase base-36 characters (~82 bits).
  static String next() {
    const alphabet = '0123456789abcdefghijklmnopqrstuvwxyz';
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final rand = List.generate(16 - ts.length.clamp(0, 10),
        (_) => alphabet[_rng.nextInt(alphabet.length)]).join();
    return '${ts.substring(math.max(0, ts.length - 10))}$rand';
  }
}

enum BackgroundKind { transparent, solid, gradient }

/// Optional canvas background. Messaging stickers are normally transparent;
/// a background makes the sticker a filled tile.
@immutable
class BackgroundSpec {
  const BackgroundSpec({
    this.kind = BackgroundKind.transparent,
    this.color = Rgba.white,
    this.gradient,
    this.cornerRadius = 48,
  });

  static const transparent = BackgroundSpec();

  final BackgroundKind kind;
  final Rgba color;
  final GradientSpec? gradient;
  final double cornerRadius;

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'color': color.toJson(),
        if (gradient != null) 'gradient': gradient!.toJson(),
        'radius': cornerRadius,
      };

  static BackgroundSpec fromJson(Object? json) {
    if (json == null) return transparent;
    final m = json as Map<String, Object?>;
    return BackgroundSpec(
      kind: BackgroundKind.values.byName(m['kind'] as String),
      color: Rgba.fromJson(m['color']),
      gradient:
          m['gradient'] == null ? null : GradientSpec.fromJson(m['gradient']),
      cornerRadius: (m['radius'] as num?)?.toDouble() ?? 48,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BackgroundSpec &&
      other.kind == kind &&
      other.color == color &&
      other.gradient == gradient &&
      other.cornerRadius == cornerRadius;

  @override
  int get hashCode => Object.hash(kind, color, gradient, cornerRadius);
}

/// The editable, platform-independent representation of one sticker.
///
/// Nothing here is specific to WhatsApp: export targets translate a document
/// into their own format.
@immutable
class StickerDocument {
  const StickerDocument({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.canvasSize = 512,
    this.safeMargin = 16,
    this.layers = const [],
    this.style = StickerStyle.classic,
    this.background = BackgroundSpec.transparent,
    this.emojis = const [],
    this.accessibilityText = '',
    this.tags = const [],
    this.favorite = false,
  });

  static const schemaVersion = 1;

  factory StickerDocument.create({String name = 'Untitled sticker'}) {
    final now = DateTime.now().toUtc();
    return StickerDocument(
        id: Ids.next(), name: name, createdAt: now, updatedAt: now);
  }

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Square canvas edge in pixels.
  final int canvasSize;

  /// Recommended empty border so outlines are not clipped.
  final double safeMargin;

  /// Bottom → top.
  final List<Layer> layers;
  final StickerStyle style;
  final BackgroundSpec background;

  /// Emoji tags used by messaging apps for sticker search.
  final List<String> emojis;
  final String accessibilityText;
  final List<String> tags;
  final bool favorite;

  Layer? layerById(String id) {
    for (final l in layers) {
      if (l.id == id) return l;
    }
    return null;
  }

  int indexOfLayer(String id) => layers.indexWhere((l) => l.id == id);

  Set<String> get referencedAssetIds => {
        for (final l in layers)
          if (l is ImageLayer) ...[l.assetId, if (l.maskId != null) l.maskId!],
      };

  StickerDocument copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? canvasSize,
    double? safeMargin,
    List<Layer>? layers,
    StickerStyle? style,
    BackgroundSpec? background,
    List<String>? emojis,
    String? accessibilityText,
    List<String>? tags,
    bool? favorite,
  }) =>
      StickerDocument(
        id: id ?? this.id,
        name: name ?? this.name,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        canvasSize: canvasSize ?? this.canvasSize,
        safeMargin: safeMargin ?? this.safeMargin,
        layers: layers ?? this.layers,
        style: style ?? this.style,
        background: background ?? this.background,
        emojis: emojis ?? this.emojis,
        accessibilityText: accessibilityText ?? this.accessibilityText,
        tags: tags ?? this.tags,
        favorite: favorite ?? this.favorite,
      );

  // ---- Layer operations (pure; return a new document) -------------------

  StickerDocument addLayer(Layer layer, {int? index}) {
    final next = [...layers];
    next.insert((index ?? next.length).clamp(0, next.length), layer);
    return _touch(layers: next);
  }

  StickerDocument replaceLayer(Layer layer) {
    final i = indexOfLayer(layer.id);
    if (i < 0) throw StateError('No layer ${layer.id}');
    final next = [...layers]..[i] = layer;
    return _touch(layers: next);
  }

  StickerDocument removeLayer(String id) =>
      _touch(layers: [for (final l in layers) if (l.id != id) l]);

  StickerDocument duplicateLayer(String id, {required String newId}) {
    final i = indexOfLayer(id);
    if (i < 0) throw StateError('No layer $id');
    final src = layers[i];
    final t = src.transform;
    final copy = src.copyBase(
      id: newId,
      name: '${src.name} copy',
      locked: false,
      transform: t.copyWith(
          position: t.position + const Vec2(12, 12)),
    );
    return addLayer(copy, index: i + 1);
  }

  /// Moves layer [id] to [newIndex] (0 = bottom).
  StickerDocument moveLayer(String id, int newIndex) {
    final i = indexOfLayer(id);
    if (i < 0) throw StateError('No layer $id');
    final next = [...layers];
    final l = next.removeAt(i);
    next.insert(newIndex.clamp(0, next.length), l);
    return _touch(layers: next);
  }

  StickerDocument _touch({List<Layer>? layers}) =>
      copyWith(layers: layers, updatedAt: DateTime.now().toUtc());

  Map<String, Object?> toJson() => {
        'schema': schemaVersion,
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'canvas': canvasSize,
        'safeMargin': safeMargin,
        'layers': [for (final l in layers) l.toJson()],
        'style': style.toJson(),
        'background': background.toJson(),
        'emojis': emojis,
        'a11y': accessibilityText,
        'tags': tags,
        'favorite': favorite,
      };

  static StickerDocument fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    final schema = m['schema'] as int? ?? 1;
    if (schema > schemaVersion) {
      throw FormatException(
          'Sticker was saved by a newer StickerX (schema $schema).');
    }
    return StickerDocument(
      id: m['id'] as String,
      name: m['name'] as String,
      createdAt: DateTime.parse(m['createdAt'] as String),
      updatedAt: DateTime.parse(m['updatedAt'] as String),
      canvasSize: m['canvas'] as int? ?? 512,
      safeMargin: (m['safeMargin'] as num?)?.toDouble() ?? 16,
      layers: [for (final l in m['layers'] as List<Object?>) Layer.fromJson(l)],
      style: StickerStyle.fromJson(m['style']),
      background: BackgroundSpec.fromJson(m['background']),
      emojis: (m['emojis'] as List<Object?>? ?? const []).cast<String>(),
      accessibilityText: m['a11y'] as String? ?? '',
      tags: (m['tags'] as List<Object?>? ?? const []).cast<String>(),
      favorite: m['favorite'] as bool? ?? false,
    );
  }
}
