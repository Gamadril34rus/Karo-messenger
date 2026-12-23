// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../../i18n/localizations_delegate.dart';
import '../../../../shared/widgets/charo_widgets.dart';

/// Настройки хранилища — РЕАЛЬНЫЕ размеры файлов приложения:
/// кэш (временная папка), медиа и файлы (документы + p2p),
/// голосовые, стикеры. Очистка действительно удаляет файлы.
class SettingsStorageScreen extends StatefulWidget {
  const SettingsStorageScreen({super.key});

  @override
  State<SettingsStorageScreen> createState() => _SettingsStorageScreenState();
}

class _SettingsStorageScreenState extends State<SettingsStorageScreen> {
  static const _imageExt = [
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.bmp',
    '.heic',
  ];
  static const _videoExt = ['.mp4', '.mov', '.mkv', '.webm', '.avi', '.3gp'];
  static const _audioExt = ['.m4a', '.aac', '.mp3', '.ogg', '.opus', '.wav'];

  bool _calculating = true;
  double _cacheBytes = 0;
  double _photosBytes = 0;
  double _videosBytes = 0;
  double _filesBytes = 0;
  double _voiceBytes = 0;
  double _stickersBytes = 0;

  bool _autoDownloadPhotos = true;
  bool _autoDownloadVoice = true;
  bool _autoDownloadVideos = false;
  int _autoDownloadWifiLimitMB = AppConstants.autoDownloadWifiMaxMB;
  int _autoDownloadMobileLimitMB = AppConstants.autoDownloadMobileMaxMB;
  int _keepMediaDays = 30;

  double get _totalUsed =>
      _cacheBytes +
      _photosBytes +
      _videosBytes +
      _filesBytes +
      _voiceBytes +
      _stickersBytes;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _recalculate();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _autoDownloadPhotos = prefs.getBool('auto_dl_photos') ?? true;
        _autoDownloadVoice = prefs.getBool('auto_dl_voice') ?? true;
        _autoDownloadVideos = prefs.getBool('auto_dl_videos') ?? false;
        _autoDownloadWifiLimitMB =
            prefs.getInt('auto_dl_wifi_limit') ??
            AppConstants.autoDownloadWifiMaxMB;
        _autoDownloadMobileLimitMB =
            prefs.getInt('auto_dl_mobile_limit') ??
            AppConstants.autoDownloadMobileMaxMB;
        _keepMediaDays = prefs.getInt('keep_media_days') ?? 30;
      });
    } catch (_) {}
  }

  Future<void> _persistToggle(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {}
  }

  Future<void> _persistInt(String key, int value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(key, value);
    } catch (_) {}
  }

  /// Рекурсивный размер каталога в байтах.
  Future<int> _dirSize(Directory dir) async {
    var total = 0;
    try {
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list(
        recursive: false,
        followLinks: false,
      )) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        } else if (entity is Directory) {
          total += await _dirSize(entity);
        }
      }
    } catch (_) {}
    return total;
  }

  /// Размеры файлов в каталоге по категориям расширений.
  Future<Map<String, int>> _dirSizesByType(Directory dir) async {
    final sizes = {'photos': 0, 'videos': 0, 'files': 0, 'voice': 0};
    try {
      if (!await dir.exists()) return sizes;
      await for (final entity in dir.list(
        recursive: false,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final lower = entity.path.toLowerCase();
        int len;
        try {
          len = await entity.length();
        } catch (_) {
          continue;
        }
        if (_imageExt.any(lower.endsWith)) {
          sizes['photos'] = sizes['photos']! + len;
        } else if (_videoExt.any(lower.endsWith)) {
          sizes['videos'] = sizes['videos']! + len;
        } else if (_audioExt.any(lower.endsWith)) {
          sizes['voice'] = sizes['voice']! + len;
        } else if (lower.endsWith('.zip') ||
            lower.endsWith('.apk') ||
            lower.endsWith('.pdf') ||
            lower.endsWith('.doc') ||
            lower.endsWith('.docx') ||
            lower.endsWith('.txt')) {
          sizes['files'] = sizes['files']! + len;
        } else {
          sizes['files'] = sizes['files']! + len;
        }
      }
    } catch (_) {}
    return sizes;
  }

  Future<void> _recalculate() async {
    setState(() => _calculating = true);
    try {
      final temp = await getTemporaryDirectory();
      final docs = await getApplicationDocumentsDirectory();
      final support = await getApplicationSupportDirectory();

      // Кэш — вся временная папка
      final cache = await _dirSize(temp);

      // Медиа и файлы: документы (корень) + p2p
      final docsByType = await _dirSizesByType(docs);
      final p2pByType = await _dirSizesByType(Directory('${docs.path}/p2p'));

      // Стикеры и эмодзи: документы/stickers + документы/emoji + обои
      var stickers = await _dirSize(Directory('${docs.path}/stickers'));
      stickers += await _dirSize(Directory('${docs.path}/emoji'));
      stickers += await _dirSize(Directory('${support.path}/wallpapers'));

      if (!mounted) return;
      setState(() {
        _cacheBytes = cache.toDouble();
        _photosBytes = (docsByType['photos']! + p2pByType['photos']!)
            .toDouble();
        _videosBytes = (docsByType['videos']! + p2pByType['videos']!)
            .toDouble();
        _filesBytes = (docsByType['files']! + p2pByType['files']!).toDouble();
        _voiceBytes = (docsByType['voice']! + p2pByType['voice']!).toDouble();
        _stickersBytes = stickers.toDouble();
        _calculating = false;
      });
    } catch (_) {
      if (mounted) setState(() => _calculating = false);
    }
  }

  /// Удалить всё содержимое каталога (без самого каталога).
  Future<void> _wipeDir(Directory dir) async {
    try {
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        try {
          if (entity is File) {
            await entity.delete();
          } else if (entity is Directory) {
            await entity.delete(recursive: true);
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _clearCache() async {
    HapticService.instance.medium();
    final temp = await getTemporaryDirectory();
    await _wipeDir(temp);
    await _recalculate();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(CharoLocalizations.of(context)['clear_cache_done']),
      ),
    );
  }

  Future<void> _clearMedia() async {
    final l10n = CharoLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n['clear_media']),
        content: Text(l10n['clear_media_confirm']),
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
    HapticService.instance.medium();
    final docs = await getApplicationDocumentsDirectory();
    // Удаляем только МЕДИА-файлы в корне документов и в p2p,
    // не трогаем базу данных и стикеры.
    await _deleteMediaOnly(docs);
    await _deleteMediaOnly(Directory('${docs.path}/p2p'));
    await _recalculate();
  }

  Future<void> _deleteMediaOnly(Directory dir) async {
    try {
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final lower = entity.path.toLowerCase();
        final isMedia =
            _imageExt.any(lower.endsWith) ||
            _videoExt.any(lower.endsWith) ||
            _audioExt.any(lower.endsWith) ||
            lower.endsWith('.zip') ||
            lower.endsWith('.pdf') ||
            lower.endsWith('.doc') ||
            lower.endsWith('.docx');
        if (isMedia) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  String _formatBytes(double bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} ГБ';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} КБ';
    }
    return '${bytes.toStringAsFixed(0)} Б';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = CharoLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n['storage'])),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          // ── Реальное использование ─────────────────────────────
          CharoCard(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            padding: const EdgeInsets.all(24),
            radius: 20,
            gradientColors: [
              context.colors.primary.withOpacity(0.06),
              context.colors.outlineVariant,
            ],
            child: Column(
              children: [
                CharoProgressRing(
                  value: _totalUsed / (1024 * 1024 * 1024), // доля от 1 ГБ
                  max: 1,
                  centerLabel: _calculating
                      ? l10n['calculating']
                      : _formatBytes(_totalUsed),
                  centerSublabel: l10n['storage_used'],
                  progressColor: context.colors.primary,
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _StorageBar(
                      label: l10n['photos'],
                      size: _photosBytes,
                      color: Colors.blue,
                    ),
                    _StorageBar(
                      label: l10n['videos'],
                      size: _videosBytes,
                      color: Colors.red,
                    ),
                    _StorageBar(
                      label: l10n['files'],
                      size: _filesBytes,
                      color: Colors.purple,
                    ),
                    _StorageBar(
                      label: l10n['voice'],
                      size: _voiceBytes,
                      color: Colors.orange,
                    ),
                    _StorageBar(
                      label: l10n['cache'],
                      size: _cacheBytes,
                      color: Colors.grey,
                    ),
                    _StorageBar(
                      label: l10n['stickers_storage'],
                      size: _stickersBytes,
                      color: Colors.green,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      onPressed: _recalculate,
                      icon: const Icon(Icons.refresh),
                      tooltip: l10n['retry'],
                    ),
                  ],
                ),
              ],
            ),
          ),

          // ── Auto-download ────────────────────────────────────
          CharoSection(
            title: l10n['auto_download'],
            children: [
              CharoSwitchTile(
                icon: Icons.photo_outlined,
                iconColor: Colors.blue,
                title: l10n['photos'],
                subtitle: l10n['auto_download'],
                value: _autoDownloadPhotos,
                onChanged: (v) {
                  setState(() => _autoDownloadPhotos = v);
                  _persistToggle('auto_dl_photos', v);
                },
              ),
              CharoSwitchTile(
                icon: Icons.headphones_outlined,
                iconColor: Colors.orange,
                title: l10n['voice'],
                value: _autoDownloadVoice,
                onChanged: (v) {
                  setState(() => _autoDownloadVoice = v);
                  _persistToggle('auto_dl_voice', v);
                },
              ),
              CharoSwitchTile(
                icon: Icons.videocam_outlined,
                iconColor: Colors.red,
                title: l10n['videos'],
                value: _autoDownloadVideos,
                onChanged: (v) {
                  setState(() => _autoDownloadVideos = v);
                  _persistToggle('auto_dl_videos', v);
                },
              ),
            ],
          ),

          // ── Limits ───────────────────────────────────────────
          CharoSection(
            title: l10n['auto_download_limits'],
            children: [
              CharoTile(
                icon: Icons.wifi_outlined,
                iconColor: const Color(0xFF10B981),
                title: l10n['on_wifi'],
                subtitle: '$_autoDownloadWifiLimitMB МБ',
                onTap: _pickWifiLimit,
              ),
              CharoTile(
                icon: Icons.signal_cellular_alt_outlined,
                iconColor: const Color(0xFFF59E0B),
                title: l10n['on_mobile'],
                subtitle: '$_autoDownloadMobileLimitMB МБ',
                onTap: _pickMobileLimit,
              ),
            ],
          ),

          // ── Media retention ─────────────────────────────────
          CharoSection(
            title: l10n['media_retention'],
            children: [
              CharoTile(
                icon: Icons.auto_delete_outlined,
                iconColor: context.colors.primary,
                title: l10n['keep_media'],
                subtitle: _keepMediaDays == 0
                    ? l10n['always']
                    : '$_keepMediaDays ${l10n['days_short']}',
                onTap: _pickKeepDays,
              ),
            ],
          ),

          // ── Очистка ───────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: FilledButton.icon(
              onPressed: _calculating ? null : _clearCache,
              icon: const Icon(Icons.cleaning_services_outlined),
              label: Text(
                '${l10n['clear_cache']} (${_formatBytes(_cacheBytes)})',
              ),
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                minimumSize: const Size(double.infinity, 52),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: OutlinedButton.icon(
              onPressed: _calculating ? null : _clearMedia,
              icon: const Icon(Icons.delete_sweep_outlined, color: Colors.red),
              label: Text(
                l10n['clear_media'],
                style: const TextStyle(color: Colors.red),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.red, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                minimumSize: const Size(double.infinity, 52),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _pickWifiLimit() => _pickLimit(
    titleKey: 'auto_download_limits',
    values: const [5, 10, 25, 50, 100],
    current: _autoDownloadWifiLimitMB,
    onPick: (v) {
      setState(() => _autoDownloadWifiLimitMB = v);
      _persistInt('auto_dl_wifi_limit', v);
    },
  );

  void _pickMobileLimit() => _pickLimit(
    titleKey: 'auto_download_limits',
    values: const [1, 5, 10, 25],
    current: _autoDownloadMobileLimitMB,
    onPick: (v) {
      setState(() => _autoDownloadMobileLimitMB = v);
      _persistInt('auto_dl_mobile_limit', v);
    },
  );

  void _pickLimit({
    required String titleKey,
    required List<int> values,
    required int current,
    required ValueChanged<int> onPick,
  }) {
    final l10n = CharoLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n[titleKey],
                style: context.typography.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              ...values.map(
                (v) => CharoTile(
                  title: '$v МБ',
                  trailing: current == v
                      ? Icon(Icons.check_circle, color: context.colors.primary)
                      : null,
                  onTap: () {
                    onPick(v);
                    Navigator.pop(ctx);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _pickKeepDays() {
    final l10n = CharoLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n['media_retention'],
                style: context.typography.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              ...[
                (0, l10n['always']),
                (7, '7 ${l10n['days_short']}'),
                (30, '30 ${l10n['days_short']}'),
                (90, '90 ${l10n['days_short']}'),
              ].map(
                (e) => CharoTile(
                  title: e.$2,
                  trailing: _keepMediaDays == e.$1
                      ? Icon(Icons.check_circle, color: context.colors.primary)
                      : null,
                  onTap: () {
                    setState(() => _keepMediaDays = e.$1);
                    _persistInt('keep_media_days', e.$1);
                    Navigator.pop(ctx);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Storage bar indicator — реальные байты
class _StorageBar extends StatelessWidget {
  final String label;
  final double size;
  final Color color;

  const _StorageBar({
    required this.label,
    required this.size,
    required this.color,
  });

  String get _formatted {
    if (size >= 1024 * 1024 * 1024) {
      return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(1)} Г';
    }
    if (size >= 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(0)} М';
    }
    if (size >= 1024) return '${(size / 1024).toStringAsFixed(0)} К';
    return '${size.toStringAsFixed(0)}';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 8,
          height: 32,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _formatted,
          style: context.typography.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(label, style: context.typography.bodySmall),
      ],
    );
  }
}
