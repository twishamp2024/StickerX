import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:stickerx_core/stickerx_core.dart';
import 'package:stickerx_ui/stickerx_ui.dart';

import '../services/app_services.dart';
import '../services/platform_channels.dart';
import 'home.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.services});
  final AppServices services;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  StorageUsage? _usage;
  List<String> _published = [];
  bool _busy = false;

  AppServices get s => widget.services;
  LibraryStore get store => s.library.store;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final u = await store.usage();
    final pub = await WhatsAppBridge().publishedPacks();
    if (mounted) {
      setState(() {
        _usage = u;
        _published = pub;
      });
    }
  }

  Future<void> _run(String done, Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = s.settings;
    final sx = context.sx;
    return ListenableBuilder(
      listenable: st,
      builder: (context, _) => CustomScrollView(slivers: [
        const SliverAppBar(floating: true, title: Text('Settings')),
        SliverList.list(children: [
          if (_busy) const LinearProgressIndicator(),
          const _Header('Appearance'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'system', label: Text('System')),
                ButtonSegment(value: 'light', label: Text('Light')),
                ButtonSegment(value: 'dark', label: Text('Dark')),
              ],
              selected: {st.themeMode},
              onSelectionChanged: (v) => st.update((x) => x.themeMode = v.first),
            ),
          ),
          const _Header('Creating'),
          SwitchListTile(
            title: const Text('Remove plain backgrounds on import'),
            subtitle: const Text('Works on photos with a simple, even background'),
            value: st.autoRemovePlainBackground,
            onChanged: (v) => st.update((x) => x.autoRemovePlainBackground = v),
          ),
          ListTile(
            title: const Text('Default author'),
            subtitle: Text(st.defaultAuthor.isEmpty ? 'Not set' : st.defaultAuthor),
            onTap: () async {
              final v = await promptText(context, title: 'Default author', initial: st.defaultAuthor);
              if (v != null) await st.update((x) => x.defaultAuthor = v.trim());
            },
          ),
          ListTile(
            title: const Text('Import a font'),
            subtitle: Text(FontRegistry.instance.customFamilies.isEmpty
                ? '.ttf or .otf files you own'
                : FontRegistry.instance.customFamilies.join(', ')),
            trailing: const Icon(Icons.font_download_outlined),
            onTap: () async {
              final f = await openFile(acceptedTypeGroups: const [
                XTypeGroup(label: 'Fonts', extensions: ['ttf', 'otf'], uniformTypeIdentifiers: ['public.font']),
              ]);
              if (f == null) return;
              await _run('Font added', () async {
                await FontRegistry.instance.import(File(f.path), Directory(p.join(store.root.path, 'fonts')));
              });
            },
          ),
          const _Header('Library'),
          ListTile(
            title: const Text('Storage used'),
            subtitle: Text(_usage == null
                ? '…'
                : '${_mb(_usage!.total)} · '
                    '${_usage!.byCategory.entries.where((e) => e.value > 0).map((e) => '${e.key} ${_mb(e.value)}').join(', ')}'),
          ),
          ListTile(
            title: const Text('Clean up unused files'),
            subtitle: const Text('Removes images and cut-outs no sticker uses'),
            trailing: const Icon(Icons.cleaning_services_outlined),
            onTap: () => _run('Cleaned up', () async {
              final n = await store.collectGarbage();
              debugPrint('Removed $n files');
            }),
          ),
          ListTile(
            title: const Text('Back up library'),
            subtitle: const Text('Creates one file you can save anywhere you like'),
            trailing: const Icon(Icons.save_alt),
            onTap: () => _run('Backup created', () async {
              final dir = await getTemporaryDirectory();
              final stamp = DateTime.now().toIso8601String().substring(0, 10);
              final f = File(p.join(dir.path, 'StickerX-backup-$stamp.zip'));
              await store.backupTo(f);
              await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/zip')]));
            }),
          ),
          ListTile(
            title: const Text('Restore from backup'),
            subtitle: const Text('Replaces the current library'),
            trailing: const Icon(Icons.restore),
            onTap: () async {
              final f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'Backup', extensions: ['zip'])]);
              if (f == null || !context.mounted) return;
              if (!await confirm(context, 'Restore this backup?', 'Your current stickers and packs will be replaced.',
                  action: 'Restore')) {
                return;
              }
              await _run('Library restored', () async {
                await store.restoreFrom(File(f.path));
                await s.library.reload();
                await s.library.renderMissing(s.worker, rasterizer: s.rasterizer);
              });
            },
          ),
          ListTile(
            title: const Text('Open a .stickerx file'),
            subtitle: const Text('Adds stickers and packs shared by someone'),
            trailing: const Icon(Icons.file_open_outlined),
            onTap: () async {
              final f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'StickerX', extensions: ['stickerx', 'zip'])]);
              if (f == null) return;
              await _run('Imported', () async {
                final r = await store.importProject(await File(f.path).readAsBytes());
                await s.library.reload();
                await s.library.renderMissing(s.worker,
                    docs: r.documents.map(s.library.sticker).whereType<StickerDocument>(), rasterizer: s.rasterizer);
              });
            },
          ),
          if (Platform.isAndroid) ...[
            _Header('Packs shared with WhatsApp (${_published.length}/${WhatsAppRules.maxPacksPerAndroidApp})'),
            if (_published.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text('None yet.', style: TextStyle(color: sx.textMuted)),
              ),
            for (final id in _published)
              ListTile(
                title: Text(_packName(id)),
                subtitle: Text(id),
                trailing: IconButton(
                  tooltip: 'Stop sharing with WhatsApp',
                  icon: const Icon(Icons.link_off),
                  onPressed: () => _run('Removed', () => WhatsAppBridge().unpublish(id)),
                ),
              ),
          ],
          const _Header('Privacy'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              'StickerX works entirely on this device. No account, no cloud processing, no analytics, '
              'no tracking. Photos are only read when you choose them. WhatsApp receives a pack only '
              'when you tap “Add to WhatsApp”.',
              style: TextStyle(color: sx.textMuted),
            ),
          ),
          const AboutListTile(
            icon: Icon(Icons.info_outline),
            applicationName: 'StickerX',
            applicationVersion: '0.1.0',
            applicationLegalese: 'Create. Customize. Stick.\nNot affiliated with WhatsApp or Meta.',
          ),
          const SizedBox(height: 120),
        ]),
      ]),
    );
  }

  String _packName(String identifier) {
    for (final pk in s.library.packs) {
      if (WhatsAppExporter.identifierFor(pk) == identifier) return pk.name;
    }
    return 'Deleted pack';
  }

  static String _mb(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).toStringAsFixed(0)} KB'
      : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
        child: Text(text.toUpperCase(),
            style: TextStyle(fontSize: 12, letterSpacing: 0.8, fontWeight: FontWeight.w700, color: context.sx.violet)),
      );
}
