import 'dart:convert';
import 'dart:typed_data';

import '../export/sticker_encoder.dart';
import '../imaging/decode.dart';
import '../imaging/raster.dart';
import '../model/document.dart';
import '../model/pack.dart';
import 'validation.dart';

/// WhatsApp third-party sticker requirements, from the official
/// github.com/WhatsApp/stickers Android and iOS READMEs (verified
/// 2026-12-04). See docs/WHATSAPP_INTEGRATION.md.
abstract final class WhatsAppRules {
  static const stickerSize = 512;
  static const maxStaticStickerBytes = 100 * 1024;
  static const maxAnimatedStickerBytes = 500 * 1024;
  static const traySize = 96;
  static const maxTrayBytes = 50 * 1024;
  static const minStickers = 3;
  static const maxStickers = 30;
  static const maxEmojis = 3;
  static const maxNameLength = 128;
  static const maxPublisherLength = 128;
  static const maxIdentifierLength = 128;
  static const maxStaticAccessibilityLength = 125;
  static const maxAnimatedAccessibilityLength = 255;

  /// Android: an app may expose 1..10 packs.
  static const maxPacksPerAndroidApp = 10;

  /// Recommended white stroke for legibility on any chat background.
  static const recommendedStrokePx = 8;

  static final identifierPattern = RegExp(r'^[a-zA-Z0-9_\-. ]+$');

  /// Fallback emoji when the user tagged none (Android requires ≥ 1).
  static const defaultEmoji = '🙂';

  static bool isValidUrl(String s) =>
      s.isEmpty || s.startsWith('http://') || s.startsWith('https://');
}

/// Counts user-perceived emoji (grapheme-ish: joins ZWJ/VS16 sequences).
List<String> splitEmojis(String s) {
  final out = <String>[];
  final runes = s.runes.toList();
  var i = 0;
  while (i < runes.length) {
    final buf = StringBuffer()..writeCharCode(runes[i]);
    i++;
    while (i < runes.length &&
        (runes[i] == 0x200D ||
            runes[i] == 0xFE0F ||
            (runes[i] >= 0x1F3FB && runes[i] <= 0x1F3FF) ||
            (i > 0 && runes[i - 1] == 0x200D))) {
      buf.writeCharCode(runes[i]);
      i++;
    }
    final g = buf.toString().trim();
    if (g.isNotEmpty) out.add(g);
  }
  return out;
}

/// A sticker after rendering and encoding, ready for any WhatsApp transport.
class WhatsAppSticker {
  WhatsAppSticker({
    required this.stickerId,
    required this.fileName,
    required this.webp,
    required this.emojis,
    required this.accessibilityText,
    required this.strategy,
  });
  final String stickerId;
  final String fileName;
  final Uint8List webp;
  final List<String> emojis;
  final String accessibilityText;
  final String strategy;
}

/// A fully encoded pack: the single input to the Android ContentProvider,
/// the iOS pasteboard payload and desktop "export folder".
class WhatsAppPackBundle {
  WhatsAppPackBundle({
    required this.identifier,
    required this.name,
    required this.publisher,
    required this.trayPng,
    required this.stickers,
    required this.imageDataVersion,
    this.publisherWebsite = '',
    this.privacyPolicyWebsite = '',
    this.licenseAgreementWebsite = '',
  });

  final String identifier;
  final String name;
  final String publisher;
  final Uint8List trayPng;
  final List<WhatsAppSticker> stickers;
  final String imageDataVersion;
  final String publisherWebsite;
  final String privacyPolicyWebsite;
  final String licenseAgreementWebsite;

  static const trayFileName = 'tray.png';

  /// One entry of the Android `contents.json` `sticker_packs` array.
  Map<String, Object?> androidPackJson() => {
        'identifier': identifier,
        'name': name,
        'publisher': publisher,
        'tray_image_file': trayFileName,
        'image_data_version': imageDataVersion,
        'avoid_cache': false,
        'publisher_email': '',
        'publisher_website': publisherWebsite,
        'privacy_policy_website': privacyPolicyWebsite,
        'license_agreement_website': licenseAgreementWebsite,
        'animated_sticker_pack': false,
        'stickers': [
          for (final s in stickers)
            {
              'image_file': s.fileName,
              'emojis': s.emojis,
              'accessibility_text': s.accessibilityText,
            }
        ],
      };

  /// JSON placed on the iOS pasteboard before opening
  /// `whatsapp://stickerPack` (images are Base64; tray is PNG).
  Map<String, Object?> iosPasteboardJson() => {
        'ios_app_store_link': '',
        'android_play_store_link': '',
        'identifier': identifier,
        'name': name,
        'publisher': publisher,
        'tray_image': base64Encode(trayPng),
        if (publisherWebsite.isNotEmpty) 'publisher_website': publisherWebsite,
        if (privacyPolicyWebsite.isNotEmpty)
          'privacy_policy_website': privacyPolicyWebsite,
        if (licenseAgreementWebsite.isNotEmpty)
          'license_agreement_website': licenseAgreementWebsite,
        'stickers': [
          for (final s in stickers)
            {
              'image_data': base64Encode(s.webp),
              'emojis': s.emojis,
              if (s.accessibilityText.isNotEmpty)
                'accessibility_text': s.accessibilityText,
            }
        ],
      };

  /// Files for a self-contained export folder / provider directory.
  Map<String, Uint8List> files() => {
        trayFileName: trayPng,
        for (final s in stickers) s.fileName: s.webp,
        'contents.json': Uint8List.fromList(utf8.encode(
            const JsonEncoder.withIndent('  ').convert({
          'sticker_packs': [androidPackJson()]
        }))),
      };
}

/// Validates and builds WhatsApp bundles from platform-neutral packs.
class WhatsAppExporter {
  const WhatsAppExporter({this.encoder = const StickerEncoder()});
  final StickerEncoder encoder;

  /// Stable WhatsApp identifier for a pack (our ids are already a safe
  /// subset of the allowed charset).
  static String identifierFor(StickerPack p) => 'stickerx.${p.id}';

  /// Metadata/content validation that needs no rendering. Fast; run it live
  /// in the pack editor.
  ValidationReport validatePack(
      StickerPack pack, Map<String, StickerDocument> docs) {
    final issues = <ValidationIssue>[];
    void err(String code, String msg, [String? id]) =>
        issues.add(ValidationIssue(IssueSeverity.error, code, msg, stickerId: id));
    void warn(String code, String msg, [String? id]) => issues
        .add(ValidationIssue(IssueSeverity.warning, code, msg, stickerId: id));

    final name = pack.name.trim();
    if (name.isEmpty) err('missing_name', 'Give the pack a name.');
    if (name.length > WhatsAppRules.maxNameLength) {
      err('name_too_long',
          'Pack name must be at most ${WhatsAppRules.maxNameLength} characters.');
    }
    final author = pack.author.trim();
    if (author.isEmpty) err('missing_publisher', 'Add an author name.');
    if (author.length > WhatsAppRules.maxPublisherLength) {
      err('publisher_too_long',
          'Author must be at most ${WhatsAppRules.maxPublisherLength} characters.');
    }
    final ident = identifierFor(pack);
    if (ident.length >= WhatsAppRules.maxIdentifierLength ||
        !WhatsAppRules.identifierPattern.hasMatch(ident)) {
      err('bad_identifier', 'Internal pack identifier is invalid.');
    }
    for (final (field, url) in [
      ('publisher website', pack.publisherWebsite),
      ('privacy policy', pack.privacyPolicyWebsite),
      ('licence agreement', pack.licenseAgreementWebsite),
    ]) {
      if (!WhatsAppRules.isValidUrl(url)) {
        err('bad_url', 'The $field link must start with http:// or https://.');
      }
    }

    final n = pack.stickerIds.length;
    if (n == 0) {
      err('empty_pack', 'This pack has no stickers yet.');
    } else if (n < WhatsAppRules.minStickers) {
      err('too_few_stickers',
          'WhatsApp needs at least ${WhatsAppRules.minStickers} stickers (this pack has $n).');
    }
    if (n > WhatsAppRules.maxStickers) {
      err('too_many_stickers',
          'WhatsApp allows at most ${WhatsAppRules.maxStickers} stickers per pack (this pack has $n). Split it into two packs.');
    }
    if (pack.iconAssetId == null && pack.effectiveIconStickerId == null) {
      err('missing_icon', 'Choose a tray icon.');
    }

    for (final id in pack.stickerIds) {
      final d = docs[id];
      if (d == null) {
        err('missing_sticker', 'A sticker in this pack no longer exists.', id);
        continue;
      }
      if (d.layers.where((l) => l.visible).isEmpty) {
        err('blank_sticker', '"${d.name}" is empty.', id);
      }
      final emojis = d.emojis.expand(splitEmojis).toList();
      if (emojis.isEmpty) {
        warn('no_emoji',
            '"${d.name}" has no emoji tag; ${WhatsAppRules.defaultEmoji} will be used.', id);
      } else if (emojis.length > WhatsAppRules.maxEmojis) {
        err('too_many_emojis',
            '"${d.name}" has ${emojis.length} emoji; the maximum is ${WhatsAppRules.maxEmojis}.', id);
      }
      if (d.accessibilityText.length >
          WhatsAppRules.maxStaticAccessibilityLength) {
        err('a11y_too_long',
            'Accessibility text for "${d.name}" must be at most ${WhatsAppRules.maxStaticAccessibilityLength} characters.', id);
      }
      if (d.background.kind != BackgroundKind.transparent) {
        issues.add(ValidationIssue(IssueSeverity.info, 'opaque_background',
            '"${d.name}" has a filled background; stickers usually look best transparent.',
            stickerId: id));
      }
    }
    return ValidationReport(issues);
  }

  /// Checks one encoded sticker file exactly as WhatsApp would.
  static List<ValidationIssue> validateStickerFile(
      Uint8List bytes, String stickerId) {
    final issues = <ValidationIssue>[];
    if (ImageDecoder.sniff(bytes) != SourceFormat.webp) {
      issues.add(ValidationIssue(IssueSeverity.error, 'bad_format',
          'Sticker file is not WebP.', stickerId: stickerId));
      return issues;
    }
    if (bytes.length > WhatsAppRules.maxStaticStickerBytes) {
      issues.add(ValidationIssue(IssueSeverity.error, 'file_too_large',
          'Sticker is ${(bytes.length / 1024).toStringAsFixed(1)} KB; the limit is 100 KB.',
          stickerId: stickerId));
    }
    try {
      final d = const ImageDecoder(workingMaxEdge: 4096).decode(bytes);
      if (d.originalWidth != WhatsAppRules.stickerSize ||
          d.originalHeight != WhatsAppRules.stickerSize) {
        issues.add(ValidationIssue(IssueSeverity.error, 'bad_dimensions',
            'Sticker is ${d.originalWidth}×${d.originalHeight}; it must be 512×512.',
            stickerId: stickerId));
      }
      if (!d.raster.hasTransparency) {
        issues.add(ValidationIssue(IssueSeverity.warning, 'no_transparency',
            'Sticker has no transparent pixels.', stickerId: stickerId));
      }
    } on ImportException {
      issues.add(ValidationIssue(IssueSeverity.error, 'corrupt_output',
          'Encoded sticker could not be decoded.', stickerId: stickerId));
    }
    return issues;
  }

  /// Renders, encodes and verifies a pack. [render] must return the
  /// document rendered at 512×512 (and at 96×96 for the tray when asked).
  ///
  /// Throws [PackExportException] with the full report when anything fails;
  /// nothing partial is returned.
  WhatsAppPackBundle build({
    required StickerPack pack,
    required Map<String, StickerDocument> docs,
    required Raster Function(StickerDocument doc, int size) render,
    Raster? customTray,
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) {
    final pre = validatePack(pack, docs);
    if (!pre.canExport) throw PackExportException(pre);

    final issues = <ValidationIssue>[...pre.issues];
    final stickers = <WhatsAppSticker>[];
    final total = pack.stickerIds.length + 1;
    var done = 0;
    for (final (i, id) in pack.stickerIds.indexed) {
      if (isCancelled?.call() ?? false) throw const ExportCancelled();
      final doc = docs[id]!;
      final raster = render(doc, WhatsAppRules.stickerSize);
      final b = raster.opaqueBounds(threshold: 8);
      if (b == null) {
        issues.add(ValidationIssue(IssueSeverity.error, 'blank_sticker',
            '"${doc.name}" renders as fully transparent.', stickerId: id));
      } else if (b.left == 0 ||
          b.top == 0 ||
          b.right == raster.width - 1 ||
          b.bottom == raster.height - 1) {
        issues.add(ValidationIssue(IssueSeverity.warning, 'touches_edge',
            '"${doc.name}" touches the edge of the canvas, so its outline may look cut off.',
            stickerId: id));
      }
      try {
        final enc = encoder.encodeWebp(raster,
            maxBytes: WhatsAppRules.maxStaticStickerBytes);
        issues.addAll(validateStickerFile(enc.bytes, id));
        var emojis = doc.emojis.expand(splitEmojis).take(3).toList();
        if (emojis.isEmpty) emojis = [WhatsAppRules.defaultEmoji];
        stickers.add(WhatsAppSticker(
          stickerId: id,
          fileName: '${(i + 1).toString().padLeft(2, '0')}_$id.webp',
          webp: enc.bytes,
          emojis: emojis,
          accessibilityText: doc.accessibilityText,
          strategy: enc.strategy,
        ));
      } on EncodeBudgetException catch (e) {
        issues.add(ValidationIssue(IssueSeverity.error, 'file_too_large',
            '"${doc.name}": ${e.message}', stickerId: id));
      }
      onProgress?.call(++done, total);
    }

    Uint8List? tray;
    try {
      final trayRaster = customTray?.resize(
              WhatsAppRules.traySize, WhatsAppRules.traySize) ??
          render(docs[pack.effectiveIconStickerId]!, WhatsAppRules.traySize);
      tray = encoder
          .encodePng(trayRaster, maxBytes: WhatsAppRules.maxTrayBytes)
          .bytes;
    } on EncodeBudgetException catch (e) {
      issues.add(ValidationIssue(
          IssueSeverity.error, 'tray_too_large', 'Tray icon: ${e.message}'));
    }
    onProgress?.call(++done, total);

    final report = ValidationReport(issues);
    if (!report.canExport || tray == null) throw PackExportException(report);
    return WhatsAppPackBundle(
      identifier: identifierFor(pack),
      name: pack.name.trim(),
      publisher: pack.author.trim(),
      trayPng: tray,
      stickers: stickers,
      imageDataVersion: '${pack.contentVersion}',
      publisherWebsite: pack.publisherWebsite,
      privacyPolicyWebsite: pack.privacyPolicyWebsite,
      licenseAgreementWebsite: pack.licenseAgreementWebsite,
    );
  }
}

class PackExportException implements Exception {
  PackExportException(this.report);
  final ValidationReport report;
  @override
  String toString() =>
      'Pack cannot be exported:\n${report.errors.map((e) => ' • ${e.message}').join('\n')}';
}

class ExportCancelled implements Exception {
  const ExportCancelled();
}
