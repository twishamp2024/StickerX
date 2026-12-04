import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import 'workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Boot());
}

/// Desktop services: the local library, a render isolate and the vector
/// rasterizer. Everything is stored under the app-support folder.
class DesktopServices {
  DesktopServices(this.library, this.worker, this.rasterizer);
  final LibraryController library;
  final RenderWorker worker;
  final VectorLayerRasterizer rasterizer;

  static Future<DesktopServices> start() async {
    final support = await getApplicationSupportDirectory();
    final store = LibraryStore(Directory(p.join(support.path, 'library')));
    final library = LibraryController(store);
    await library.load();
    await FontRegistry.instance.loadFrom(Directory(p.join(store.root.path, 'fonts')));
    return DesktopServices(library, await RenderWorker.spawn(), VectorLayerRasterizer());
  }
}

class _Boot extends StatefulWidget {
  const _Boot();

  @override
  State<_Boot> createState() => _BootState();
}

class _BootState extends State<_Boot> {
  DesktopServices? _s;
  Object? _error;
  final _themeMode = ValueNotifier(ThemeMode.system);

  @override
  void initState() {
    super.initState();
    DesktopServices.start().then((s) => setState(() => _s = s), onError: (Object e) => setState(() => _error = e));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: _themeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'StickerX',
        debugShowCheckedModeBanner: false,
        theme: buildSxTheme(Brightness.light, compact: true),
        darkTheme: buildSxTheme(Brightness.dark, compact: true),
        themeMode: mode,
        home: _s == null
            ? Scaffold(
                body: Center(
                  child: _error == null
                      ? const SxLogo(size: 48)
                      : Text('StickerX could not open its library.\n\n$_error', textAlign: TextAlign.center),
                ),
              )
            : Workspace(services: _s!, themeMode: _themeMode),
      ),
    );
  }
}
