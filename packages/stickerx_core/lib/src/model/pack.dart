import 'package:meta/meta.dart';

import 'document.dart';

/// A platform-independent sticker pack: an ordered collection of sticker
/// documents plus metadata. Export targets (e.g. WhatsApp) map this onto
/// their own formats and limits.
@immutable
class StickerPack {
  const StickerPack({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.author = '',
    this.description = '',
    this.stickerIds = const [],
    this.iconStickerId,
    this.iconAssetId,
    this.publisherWebsite = '',
    this.privacyPolicyWebsite = '',
    this.licenseAgreementWebsite = '',
    this.contentVersion = 1,
  });

  factory StickerPack.create({required String name, String author = ''}) {
    final now = DateTime.now().toUtc();
    return StickerPack(
        id: Ids.next(),
        name: name,
        author: author,
        createdAt: now,
        updatedAt: now);
  }

  final String id;
  final String name;
  final String author;
  final String description;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Ordered sticker document ids. A sticker may belong to several packs.
  final List<String> stickerIds;

  /// Sticker used to derive the tray icon (defaults to the first sticker).
  final String? iconStickerId;

  /// A custom icon image asset; takes precedence over [iconStickerId].
  final String? iconAssetId;

  final String publisherWebsite;
  final String privacyPolicyWebsite;
  final String licenseAgreementWebsite;

  /// Bumped on every content change so messaging apps refresh their cache
  /// (maps to WhatsApp `image_data_version`).
  final int contentVersion;

  int get stickerCount => stickerIds.length;

  StickerPack copyWith({
    String? id,
    String? name,
    String? author,
    String? description,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<String>? stickerIds,
    String? iconStickerId,
    bool clearIconSticker = false,
    String? iconAssetId,
    bool clearIconAsset = false,
    String? publisherWebsite,
    String? privacyPolicyWebsite,
    String? licenseAgreementWebsite,
    int? contentVersion,
  }) =>
      StickerPack(
        id: id ?? this.id,
        name: name ?? this.name,
        author: author ?? this.author,
        description: description ?? this.description,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        stickerIds: stickerIds ?? this.stickerIds,
        iconStickerId:
            clearIconSticker ? null : (iconStickerId ?? this.iconStickerId),
        iconAssetId: clearIconAsset ? null : (iconAssetId ?? this.iconAssetId),
        publisherWebsite: publisherWebsite ?? this.publisherWebsite,
        privacyPolicyWebsite: privacyPolicyWebsite ?? this.privacyPolicyWebsite,
        licenseAgreementWebsite:
            licenseAgreementWebsite ?? this.licenseAgreementWebsite,
        contentVersion: contentVersion ?? this.contentVersion,
      );

  StickerPack _changed(List<String> ids) => copyWith(
      stickerIds: ids,
      contentVersion: contentVersion + 1,
      updatedAt: DateTime.now().toUtc());

  StickerPack addSticker(String stickerId, {int? index}) {
    if (stickerIds.contains(stickerId)) return this;
    final next = [...stickerIds];
    next.insert((index ?? next.length).clamp(0, next.length), stickerId);
    return _changed(next);
  }

  StickerPack removeSticker(String stickerId) {
    final p = _changed([for (final s in stickerIds) if (s != stickerId) s]);
    return p.iconStickerId == stickerId ? p.copyWith(clearIconSticker: true) : p;
  }

  StickerPack moveSticker(String stickerId, int newIndex) {
    final next = [...stickerIds];
    final i = next.indexOf(stickerId);
    if (i < 0) return this;
    next.removeAt(i);
    next.insert(newIndex.clamp(0, next.length), stickerId);
    return _changed(next);
  }

  StickerPack replaceSticker(String oldId, String newId) {
    final next = [for (final s in stickerIds) s == oldId ? newId : s];
    final p = _changed(next);
    return iconStickerId == oldId ? p.copyWith(iconStickerId: newId) : p;
  }

  /// Marks content changed (e.g. a member sticker was re-edited).
  StickerPack bumpVersion() => _changed(stickerIds);

  StickerPack duplicate({required String newName}) {
    final now = DateTime.now().toUtc();
    return copyWith(
        id: Ids.next(),
        name: newName,
        createdAt: now,
        updatedAt: now,
        contentVersion: 1);
  }

  String? get effectiveIconStickerId =>
      iconStickerId ?? (stickerIds.isEmpty ? null : stickerIds.first);

  Map<String, Object?> toJson() => {
        'schema': 1,
        'id': id,
        'name': name,
        'author': author,
        'description': description,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'stickers': stickerIds,
        if (iconStickerId != null) 'iconSticker': iconStickerId,
        if (iconAssetId != null) 'iconAsset': iconAssetId,
        'publisherWebsite': publisherWebsite,
        'privacyPolicyWebsite': privacyPolicyWebsite,
        'licenseAgreementWebsite': licenseAgreementWebsite,
        'version': contentVersion,
      };

  static StickerPack fromJson(Object? json) {
    final m = json as Map<String, Object?>;
    return StickerPack(
      id: m['id'] as String,
      name: m['name'] as String,
      author: m['author'] as String? ?? '',
      description: m['description'] as String? ?? '',
      createdAt: DateTime.parse(m['createdAt'] as String),
      updatedAt: DateTime.parse(m['updatedAt'] as String),
      stickerIds: (m['stickers'] as List<Object?>).cast<String>(),
      iconStickerId: m['iconSticker'] as String?,
      iconAssetId: m['iconAsset'] as String?,
      publisherWebsite: m['publisherWebsite'] as String? ?? '',
      privacyPolicyWebsite: m['privacyPolicyWebsite'] as String? ?? '',
      licenseAgreementWebsite: m['licenseAgreementWebsite'] as String? ?? '',
      contentVersion: m['version'] as int? ?? 1,
    );
  }
}
