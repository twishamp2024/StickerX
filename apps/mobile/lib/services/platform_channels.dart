import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

/// Result of asking WhatsApp to add a pack.
class AddToWhatsAppResult {
  AddToWhatsAppResult({required this.ok, this.cancelled = false, this.error});
  final bool ok;
  final bool cancelled;
  final String? error;
}

/// Bridge to the native WhatsApp integration (official public flows only):
/// Android — sticker ContentProvider + ENABLE_STICKER_PACK intent;
/// iOS — pasteboard + whatsapp://stickerPack.
class WhatsAppBridge {
  static const _ch = MethodChannel('app.stickerx/whatsapp');

  Future<Map<String, bool>> status(String identifier) async {
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('status', {'identifier': identifier});
      return {for (final e in (m ?? {}).entries) e.key: e.value == true};
    } on MissingPluginException {
      return {};
    }
  }

  /// Publishes [bundle] and opens WhatsApp's own confirmation screen.
  Future<AddToWhatsAppResult> add(WhatsAppPackBundle bundle, {String? target}) async {
    try {
      if (Platform.isAndroid) {
        final dir = await _ch.invokeMethod<String>('packsDirectory');
        if (dir == null) return AddToWhatsAppResult(ok: false, error: 'Sticker folder unavailable.');
        final root = Directory(dir);
        await root.create(recursive: true);
        final existing = await root
            .list()
            .where((e) => e is Directory && !e.path.endsWith('.partial'))
            .map((e) => p.basename(e.path))
            .toList();
        if (!existing.contains(bundle.identifier) &&
            existing.length >= WhatsAppRules.maxPacksPerAndroidApp) {
          return AddToWhatsAppResult(
              ok: false,
              error: 'WhatsApp allows ${WhatsAppRules.maxPacksPerAndroidApp} packs per app. '
                  'Remove one in Settings › Packs shared with WhatsApp first.');
        }
        await LibraryController.writeBundleFolder(bundle, Directory(p.join(dir, bundle.identifier)));
        await _ch.invokeMethod('notifyChanged');
        final r = await _ch.invokeMapMethod<String, Object?>('addPack', {
          'identifier': bundle.identifier,
          'name': bundle.name,
          if (target != null) 'target': target,
        });
        return AddToWhatsAppResult(
          ok: r?['ok'] == true,
          cancelled: r?['cancelled'] == true,
          error: r?['validationError'] as String?,
        );
      }
      if (Platform.isIOS) {
        final json = Uint8List.fromList(utf8.encode(jsonEncode(bundle.iosPasteboardJson())));
        final r = await _ch.invokeMapMethod<String, Object?>('sendToWhatsApp', {'json': json});
        return AddToWhatsAppResult(ok: r?['ok'] == true);
      }
      return AddToWhatsAppResult(ok: false, error: 'Not supported on this platform.');
    } on PlatformException catch (e) {
      return AddToWhatsAppResult(ok: false, error: e.message ?? e.code);
    }
  }

  /// Packs currently published to the Android provider.
  Future<List<String>> publishedPacks() async {
    if (!Platform.isAndroid) return [];
    final dir = await _ch.invokeMethod<String>('packsDirectory');
    if (dir == null || !await Directory(dir).exists()) return [];
    return Directory(dir)
        .list()
        .where((e) => e is Directory && !e.path.endsWith('.partial'))
        .map((e) => p.basename(e.path))
        .toList();
  }

  Future<void> unpublish(String identifier) async {
    if (!Platform.isAndroid) return;
    final dir = await _ch.invokeMethod<String>('packsDirectory');
    if (dir == null) return;
    final d = Directory(p.join(dir, identifier));
    if (await d.exists()) await d.delete(recursive: true);
    await _ch.invokeMethod('notifyChanged');
  }
}

/// Images shared into StickerX from other apps (Android share sheet).
class ShareInBridge {
  ShareInBridge(this.onShared) {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'sharedAvailable') await drain();
    });
  }
  static const _ch = MethodChannel('app.stickerx/share_in');
  /// [skipped] counts shared items that could not be used: unreadable
  /// (e.g. the sending app granted no access) or not an image.
  final Future<void> Function(List<File> files, int skipped) onShared;

  Future<void> drain() async {
    if (!Platform.isAndroid) return;
    try {
      final r = await _ch.invokeMapMethod<String, Object?>('takeShared') ?? const {};
      final paths = (r['paths'] as List?)?.cast<String>() ?? const <String>[];
      final skipped = ((r['unreadable'] as int?) ?? 0) + ((r['unsupported'] as int?) ?? 0);
      if (paths.isNotEmpty || skipped > 0) await onShared([for (final x in paths) File(x)], skipped);
    } on MissingPluginException {
      // Not available (tests).
    }
  }
}
