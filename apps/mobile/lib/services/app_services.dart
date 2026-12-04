import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import 'json.dart';

/// App-wide services, created once at start-up. Everything lives in the
/// app's private storage; nothing is uploaded anywhere.
class AppServices {
  AppServices._(this.library, this.worker, this.rasterizer, this.settings);

  final LibraryController library;
  final RenderWorker worker;
  final VectorLayerRasterizer rasterizer;
  final AppSettings settings;

  static Future<AppServices> start() async {
    final support = await getApplicationSupportDirectory();
    final store = LibraryStore(Directory(p.join(support.path, 'library')));
    final library = LibraryController(store);
    await library.load();
    await FontRegistry.instance.loadFrom(Directory(p.join(store.root.path, 'fonts')));
    final worker = await RenderWorker.spawn();
    final settings = AppSettings(File(p.join(support.path, 'settings.json')));
    await settings.load();
    return AppServices._(library, worker, VectorLayerRasterizer(), settings);
  }
}

/// Small persisted preferences (JSON file, local only).
class AppSettings extends ChangeNotifier {
  AppSettings(this.file);
  final File file;

  String themeMode = 'system'; // system | light | dark
  String defaultAuthor = '';
  bool autoRemovePlainBackground = true;

  Future<void> load() async {
    try {
      if (!await file.exists()) return;
      final j = jsonDecodeMap(await file.readAsString());
      themeMode = j['themeMode'] as String? ?? themeMode;
      defaultAuthor = j['defaultAuthor'] as String? ?? '';
      autoRemovePlainBackground = j['autoRemovePlainBackground'] as bool? ?? true;
    } catch (_) {
      // Corrupt settings fall back to defaults.
    }
  }

  Future<void> update(void Function(AppSettings s) f) async {
    f(this);
    notifyListeners();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncodeMap({
      'themeMode': themeMode,
      'defaultAuthor': defaultAuthor,
      'autoRemovePlainBackground': autoRemovePlainBackground,
    }));
    await tmp.rename(file.path);
  }
}
