import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import 'screens/home.dart';
import 'services/app_services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Boot());
}

/// Shows a branded splash while the local library opens.
class _Boot extends StatefulWidget {
  const _Boot();

  @override
  State<_Boot> createState() => _BootState();
}

class _BootState extends State<_Boot> {
  AppServices? _services;
  Object? _error;

  @override
  void initState() {
    super.initState();
    AppServices.start().then((s) => setState(() => _services = s),
        onError: (Object e) => setState(() => _error = e));
  }

  @override
  Widget build(BuildContext context) {
    final s = _services;
    if (s == null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildSxTheme(Brightness.light, compact: false),
        darkTheme: buildSxTheme(Brightness.dark, compact: false),
        home: Scaffold(
          body: Center(
            child: _error == null
                ? const SxLogo(size: 56)
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('StickerX could not open its library.\n\n$_error', textAlign: TextAlign.center),
                  ),
          ),
        ),
      );
    }
    return StickerXMobileApp(services: s);
  }
}

class StickerXMobileApp extends StatelessWidget {
  const StickerXMobileApp({super.key, required this.services});
  final AppServices services;

  @override
  Widget build(BuildContext context) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    return ListenableBuilder(
      listenable: services.settings,
      builder: (context, _) => MaterialApp(
        title: 'StickerX',
        debugShowCheckedModeBanner: false,
        theme: buildSxTheme(Brightness.light, compact: false),
        darkTheme: buildSxTheme(Brightness.dark, compact: false),
        themeMode: switch (services.settings.themeMode) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        },
        home: HomeScreen(services: services),
      ),
    );
  }
}
