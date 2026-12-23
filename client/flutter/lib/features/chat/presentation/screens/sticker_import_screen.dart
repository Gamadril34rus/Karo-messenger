// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../../i18n/localizations_delegate.dart';
import '../../../../shared/widgets/charo_widgets.dart';
import '../../data/sticker_import_service.dart';

/// Управление стикерами и эмодзи: встроенные наборы (с превью),
/// импортированные паки (удаление), импорт из ZIP (WhatsApp) и папки.
class StickerImportScreen extends StatefulWidget {
  const StickerImportScreen({super.key});

  @override
  State<StickerImportScreen> createState() => _StickerImportScreenState();
}

class _StickerImportScreenState extends State<StickerImportScreen> {
  final _service = StickerImportService();
  List<BuiltInStickerPack> _builtIn = [];
  List<_ImportedPackInfo> _imported = [];
  bool _loading = true;
  bool _importing = false;

  static const _imageExtensions = [
    '.webp',
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.avif',
    '.bmp',
    '.svg',
  ];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final builtIn = await _service.loadBuiltInPacks();
      final imported = await _scanImported();
      if (!mounted) return;
      setState(() {
        _builtIn = builtIn;
        _imported = imported;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Импортированные паки — папки в <documents>/stickers/<packId>.
  Future<List<_ImportedPackInfo>> _scanImported() async {
    final result = <_ImportedPackInfo>[];
    try {
      final docs = await getApplicationDocumentsDirectory();
      final stickersRoot = Directory('${docs.path}/stickers');
      if (!await stickersRoot.exists()) return result;
      await for (final dir in stickersRoot.list()) {
        if (dir is! Directory) continue;
        var count = 0;
        await for (final f in dir.list()) {
          if (f is File) {
            final lower = f.path.toLowerCase();
            if (_imageExtensions.any(lower.endsWith)) count++;
          }
        }
        if (count > 0) {
          final id = dir.path.split(Platform.pathSeparator).last;
          result.add(
            _ImportedPackInfo(id: id, dirPath: dir.path, stickerCount: count),
          );
        }
      }
    } catch (_) {}
    return result;
  }

  Future<void> _importFromZip() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
        allowMultiple: false,
      );
      final path = result?.files.single.path;
      if (path == null) return;
      final import = await _service.importFromLocalZip(zipPath: path);
      if (!mounted) return;
      if (import.error != null || import.stickers.isEmpty) {
        _showError(import.error ?? 'В архиве не найдено изображений');
      } else {
        await _reload();
      }
    } catch (e) {
      _showError('$e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _importFromFolder() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final path = await FilePicker.platform.getDirectoryPath();
      if (path == null) return;
      final name = path.split(Platform.pathSeparator).last;
      final import = await _service.importFromLocalFolder(
        folderPath: path,
        packName: name,
      );
      if (!mounted) return;
      if (import.error != null || import.stickers.isEmpty) {
        _showError(import.error ?? 'В папке не найдено изображений');
      } else {
        await _reload();
      }
    } catch (e) {
      _showError('$e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _deleteImported(_ImportedPackInfo pack) async {
    final l10n = CharoLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${l10n['delete']} «${pack.id}»?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n['cancel']),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n['delete']),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await Directory(pack.dirPath).delete(recursive: true);
      await _reload();
    } catch (e) {
      _showError('$e');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: context.colors.error),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = CharoLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n['stickers_and_emoji'])),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                // ── Импорт ────────────────────────────────────────
                CharoSection(
                  title: l10n['sticker_packs'],
                  children: [
                    if (_importing)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    CharoTile(
                      icon: Icons.archive_outlined,
                      iconColor: context.colors.primary,
                      title: l10n['import_from_zip'],
                      subtitle: StickerImportService.supportedFormats.join(
                        ', ',
                      ),
                      onTap: _importing ? null : _importFromZip,
                    ),
                    CharoTile(
                      icon: Icons.folder_outlined,
                      iconColor: const Color(0xFF10B981),
                      title: l10n['import_from_folder'],
                      onTap: _importing ? null : _importFromFolder,
                    ),
                  ],
                ),

                // ── Импортированные наборы ────────────────────────
                CharoSection(
                  title: l10n['imported_packs'],
                  children: _imported.isEmpty
                      ? [
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              l10n['no_imported_packs'],
                              style: context.typography.bodySmall?.copyWith(
                                color: context.colors.onSurface.withOpacity(
                                  0.6,
                                ),
                              ),
                            ),
                          ),
                        ]
                      : [
                          for (final pack in _imported)
                            CharoTile(
                              icon: Icons.emoji_emotions_outlined,
                              iconColor: const Color(0xFFF59E0B),
                              title: pack.id,
                              subtitle:
                                  '${pack.stickerCount} × ${l10n['stickers']}',
                              trailing: IconButton(
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _deleteImported(pack),
                              ),
                            ),
                        ],
                ),

                // ── Встроенные наборы ─────────────────────────────
                CharoSection(
                  title: l10n['built_in_packs'],
                  children: [
                    for (final pack in _builtIn)
                      CharoTile(
                        icon: Icons.stars_outlined,
                        iconColor: context.colors.primary,
                        title: pack.name,
                        subtitle: '${pack.stickerCount} × ${l10n['stickers']}',
                        onTap: () => _showPackPreview(pack),
                      ),
                  ],
                ),
              ],
            ),
    );
  }

  /// Превью стикеров встроенного пака (AssetManifest).
  void _showPackPreview(BuiltInStickerPack pack) {
    HapticService.instance.light();
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(child: _PackPreviewBody(pack: pack)),
    );
  }
}

/// Тело превью пака: перечисляет ассеты пака через AssetManifest.json.
class _PackPreviewBody extends StatefulWidget {
  final BuiltInStickerPack pack;
  const _PackPreviewBody({required this.pack});

  @override
  State<_PackPreviewBody> createState() => _PackPreviewBodyState();
}

class _PackPreviewBodyState extends State<_PackPreviewBody> {
  List<String> _stickerAssets = [];
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _loadAssets();
  }

  Future<void> _loadAssets() async {
    try {
      final raw = await rootBundle.loadString('AssetManifest.json');
      final Map<String, dynamic> data = jsonDecode(raw) as Map<String, dynamic>;
      final assets = <String>[];
      data.forEach((key, _) {
        if (key.startsWith('${widget.pack.assetPrefix}/')) {
          assets.add(key);
        }
      });
      assets.sort();
      if (mounted) setState(() => _stickerAssets = assets);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = CharoLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.pack.name,
            style: context.typography.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${widget.pack.stickerCount} × ${l10n['stickers']}',
            style: context.typography.bodySmall,
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 240,
            child: _failed
                ? Center(child: Text(l10n['no_results']))
                : _stickerAssets.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : GridView.count(
                    crossAxisCount: 4,
                    children: [
                      for (final asset in _stickerAssets)
                        Padding(
                          padding: const EdgeInsets.all(4),
                          child: Image.asset(asset, fit: BoxFit.contain),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _ImportedPackInfo {
  final String id;
  final String dirPath;
  final int stickerCount;
  const _ImportedPackInfo({
    required this.id,
    required this.dirPath,
    required this.stickerCount,
  });
}
