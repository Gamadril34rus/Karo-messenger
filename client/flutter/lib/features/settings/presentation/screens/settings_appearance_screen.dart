// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/services/app_icon_service.dart';
import '../../../../core/services/chat_wallpaper_store.dart';
import '../../../../shared/widgets/charo_widgets.dart';
import '../../../../i18n/localizations_delegate.dart';
import '../bloc/settings_bloc.dart';

/// Настройки внешнего вида — премиальный grouped layout.
///
/// Тема, акцент и размер текста подключены к SettingsBloc — изменения
/// применяются мгновенно и переживают перезапуск.
class SettingsAppearanceScreen extends StatefulWidget {
  const SettingsAppearanceScreen({super.key});

  @override
  State<SettingsAppearanceScreen> createState() =>
      _SettingsAppearanceScreenState();
}

class _SettingsAppearanceScreenState extends State<SettingsAppearanceScreen> {
  // Косметические опции (не влияют на ThemeData)
  String _chatBubbleStyle = 'rounded';

  /// Выбранная иконка приложения (Android activity-alias)
  String _appIcon = 'default';
  bool _iconBusy = false;

  @override
  void initState() {
    super.initState();
    _loadAppIcon();
  }

  Future<void> _loadAppIcon() async {
    final icon = await AppIconService.instance.getCurrentIcon();
    if (mounted) setState(() => _appIcon = icon);
  }

  Future<void> _selectAppIcon(String icon) async {
    if (_iconBusy || icon == _appIcon) return;
    setState(() => _iconBusy = true);
    final ok = await AppIconService.instance.setIcon(icon);
    if (!mounted) return;
    setState(() {
      _iconBusy = false;
      if (ok) _appIcon = icon;
    });
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(CharoLocalizations.of(context)['icon_changed'])),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = CharoLocalizations.of(context);
    // Значения из состояния блока — обновляются сразу после загрузки
    final settings = context.watch<SettingsBloc>().state;
    final themeMode = settings.themeMode;
    final accentColor = settings.themeAccent;
    final textScale = settings.textScale;

    return Scaffold(
      appBar: AppBar(title: Text(CharoLocalizations.of(context)['appearance'])),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          // ── Theme gallery: 7 готовых тем (в духе Telegram) ─────
          CharoSection(
            title: 'Тема оформления',
            children: [
              SwitchListTile(
                title: Text(
                  'Как в системе',
                  style: context.typography.bodyLarge,
                ),
                subtitle: Text(
                  'Светлая или тёмная — по настройкам устройства',
                  style: context.typography.bodySmall,
                ),
                value: themeMode == 'system',
                onChanged: (v) => context.read<SettingsBloc>().add(
                  SettingsThemeChanged(themeMode: v ? 'system' : 'light'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: AppConstants.themePresets.map((preset) {
                    return _ThemePresetCard(
                      preset: preset,
                      isSelected:
                          themeMode == preset['mode'] &&
                          accentColor == preset['accent'],
                      onTap: () {
                        context.read<SettingsBloc>().add(
                          SettingsThemeChanged(themeMode: preset['mode']!),
                        );
                        context.read<SettingsBloc>().add(
                          SettingsAccentChanged(accent: preset['accent']!),
                        );
                      },
                    );
                  }).toList(),
                ),
              ),
            ],
          ),

          // ── Text scale ────────────────────────────────────────
          CharoSection(
            title: 'Размер текста',
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('А', style: context.typography.bodySmall),
                        Text(
                          _textScaleLabel(textScale),
                          style: context.typography.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: context.colors.primary,
                          ),
                        ),
                        Text('А', style: context.typography.headlineLarge),
                      ],
                    ),
                    Slider(
                      value: textScale,
                      min: AppConstants.textScaleMin,
                      max: AppConstants.textScaleMax,
                      divisions: 10,
                      onChanged: (v) => context.read<SettingsBloc>().add(
                        SettingsTextScaleChanged(textScale: v),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: context.colors.outlineVariant,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'Пример текста сообщения с текущим размером',
                        style: TextStyle(
                          fontSize: 14 * textScale,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // ── Chat decoration ───────────────────────────────────
          CharoSection(
            title: l10n['chat_settings'],
            children: [
              CharoTile(
                icon: Icons.chat_bubble_outline,
                iconColor: context.colors.primary,
                title: l10n['appearance'],
                subtitle: _bubbleStyleLabel(_chatBubbleStyle),
                onTap: () => _showBubbleStylePicker(),
              ),
              // Глобальный фон чатов — сохраняется и применяется во всех чатах
              _GlobalWallpaperTile(
                title: l10n['chat_background'],
                onChanged: () => setState(() {}),
              ),
            ],
          ),

          // ── App icon ──────────────────────────────────────
          CharoSection(
            title: CharoLocalizations.of(context)['app_icon'],
            children: [
              if (!AppIconService.instance.isSupported)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    CharoLocalizations.of(context)['app_icon_android_only'],
                    style: context.typography.bodySmall?.copyWith(
                      color: context.colors.onSurface.withOpacity(0.6),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    _AppIconOption(
                      asset: AppIconService.availableIcons['default'],
                      isSelected: _appIcon == 'default',
                      label: 'ЧАРО',
                      enabled:
                          AppIconService.instance.isSupported && !_iconBusy,
                      onTap: () => _selectAppIcon('default'),
                    ),
                    const SizedBox(width: 12),
                    _AppIconOption(
                      asset: AppIconService.availableIcons['dynamic'],
                      isSelected: _appIcon == 'dynamic',
                      label: CharoLocalizations.of(context)['app_icon_dynamic'],
                      enabled:
                          AppIconService.instance.isSupported && !_iconBusy,
                      onTap: () => _selectAppIcon('dynamic'),
                    ),
                    const SizedBox(width: 12),
                    _AppIconOption(
                      asset: AppIconService.availableIcons['premium'],
                      isSelected: _appIcon == 'premium',
                      label: CharoLocalizations.of(context)['app_icon_premium'],
                      enabled:
                          AppIconService.instance.isSupported && !_iconBusy,
                      onTap: () => _selectAppIcon('premium'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _textScaleLabel(double scale) {
    if (scale <= 0.85) return 'Крошечный';
    if (scale <= 0.95) return 'Маленький';
    if (scale <= 1.05) return 'Нормальный';
    if (scale <= 1.25) return 'Большой';
    if (scale <= 1.5) return 'Очень большой';
    return 'Огромный';
  }

  String _bubbleStyleLabel(String style) {
    switch (style) {
      case 'rounded':
        return 'Скруглённые';
      case 'modern':
        return 'Современные';
      case 'minimal':
        return 'Минималистичные';
      default:
        return 'Скруглённые';
    }
  }

  void _showBubbleStylePicker() {
    showModalBottomSheet(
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
                'Стиль пузырьков',
                style: context.typography.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              CharoTile(
                title: 'Скруглённые',
                trailing: _chatBubbleStyle == 'rounded'
                    ? Icon(Icons.check_circle, color: context.colors.primary)
                    : null,
                onTap: () {
                  setState(() => _chatBubbleStyle = 'rounded');
                  Navigator.pop(ctx);
                },
              ),
              CharoTile(
                title: 'Современные',
                trailing: _chatBubbleStyle == 'modern'
                    ? Icon(Icons.check_circle, color: context.colors.primary)
                    : null,
                onTap: () {
                  setState(() => _chatBubbleStyle = 'modern');
                  Navigator.pop(ctx);
                },
              ),
              CharoTile(
                title: 'Минималистичные',
                trailing: _chatBubbleStyle == 'minimal'
                    ? Icon(Icons.check_circle, color: context.colors.primary)
                    : null,
                onTap: () {
                  setState(() => _chatBubbleStyle = 'minimal');
                  Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Карточка готовой темы с мини-превью чата (в духе Telegram)
class _ThemePresetCard extends StatelessWidget {
  final Map<String, String> preset;
  final bool isSelected;
  final VoidCallback onTap;

  const _ThemePresetCard({
    required this.preset,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = AppTheme.accentFromKey(preset['accent']);
    final palette = AppTheme.palettes[accent]!;
    final isDarkBg = preset['mode'] != 'light';
    final bubbleColor = isDarkBg ? palette.primaryDark : palette.primaryLight;

    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          AnimatedContainer(
            duration: AppConstants.animationDurationMedium,
            width: 76,
            height: 96,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: preset['mode'] == 'amoled'
                  ? Colors.black
                  : isDarkBg
                  ? const Color(0xFF17181C)
                  : const Color(0xFFFAFAFA),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isSelected ? bubbleColor : context.colors.outline,
                width: isSelected ? 3 : 1,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // «Входящее» сообщение — нейтральный пузырь
                Container(
                  width: 40,
                  height: 12,
                  decoration: BoxDecoration(
                    color: isDarkBg
                        ? const Color(0xFF2C2D33)
                        : const Color(0xFFE8E8EC),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                // «Исходящее» сообщение — пузырь в цвете акцента
                Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    width: 44,
                    height: 16,
                    decoration: BoxDecoration(
                      color: bubbleColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
                // Строка ввода
                Container(
                  width: double.infinity,
                  height: 10,
                  decoration: BoxDecoration(
                    color: isDarkBg
                        ? const Color(0xFF232429)
                        : const Color(0xFFF0F0F4),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isSelected) ...[
                Icon(Icons.check_circle, size: 16, color: bubbleColor),
                const SizedBox(width: 4),
              ],
              Text(
                preset['label']!,
                style: context.typography.bodySmall?.copyWith(
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// App icon option — превью иконки с выбором
class _AppIconOption extends StatelessWidget {
  final String? asset;
  final bool isSelected;
  final bool enabled;
  final String label;
  final VoidCallback? onTap;

  const _AppIconOption({
    this.asset,
    required this.isSelected,
    required this.label,
    this.enabled = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: AppConstants.animationDurationShort,
          width: 64,
          height: 84,
          decoration: BoxDecoration(
            color: context.colors.outlineVariant,
            borderRadius: BorderRadius.circular(20),
            border: isSelected
                ? Border.all(color: context.colors.primary, width: 2.5)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.15),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: asset != null
                      ? Image.asset(
                          asset!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(Icons.bolt),
                        )
                      : const Icon(Icons.bolt),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: context.typography.bodySmall?.copyWith(
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Глобальный фон чатов: читает ChatWallpaperStore, открывает выбор
/// пресетов и своей картинки, сохраняет через store.
class _GlobalWallpaperTile extends StatelessWidget {
  final String title;
  final VoidCallback onChanged;

  const _GlobalWallpaperTile({required this.title, required this.onChanged});

  Future<String> _currentId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('wallpaper_default') ?? 'default';
    } catch (_) {
      return 'default';
    }
  }

  String _presetName(String id) {
    if (id.startsWith('custom:')) return 'Своя картинка';
    for (final p in ChatWallpaperStore.presets) {
      if (p.id == id) return p.name;
    }
    return 'По умолчанию';
  }

  void _openPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: context.typography.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 320,
                child: GridView.count(
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  children: [
                    for (final p in ChatWallpaperStore.presets)
                      _WallpaperCell(
                        name: p.name,
                        decoration: p.id == 'default'
                            ? null
                            : LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: p.colors,
                              ),
                        onTap: () async {
                          await ChatWallpaperStore.instance.setGlobal(p.id);
                          if (ctx.mounted) Navigator.pop(ctx);
                          onChanged();
                        },
                      ),
                    _WallpaperCell(
                      name: 'Своя',
                      decoration: null,
                      icon: Icons.add_photo_alternate_outlined,
                      onTap: () async {
                        try {
                          final result = await FilePicker.platform.pickFiles(
                            type: FileType.image,
                            allowMultiple: false,
                          );
                          final path = result?.files.single.path;
                          if (path == null) return;
                          final id = await ChatWallpaperStore.instance
                              .importCustomImage(path);
                          await ChatWallpaperStore.instance.setGlobal(id);
                        } catch (_) {}
                        if (ctx.mounted) Navigator.pop(ctx);
                        onChanged();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _currentId(),
      builder: (context, snapshot) {
        final id = snapshot.data ?? 'default';
        return CharoTile(
          icon: Icons.wallpaper_outlined,
          iconColor: const Color(0xFF10B981),
          title: title,
          subtitle: _presetName(id),
          onTap: () => _openPicker(context),
        );
      },
    );
  }
}

class _WallpaperCell extends StatelessWidget {
  final String name;
  final Gradient? decoration;
  final IconData? icon;
  final VoidCallback onTap;

  const _WallpaperCell({
    required this.name,
    this.decoration,
    this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 80,
        decoration: BoxDecoration(
          gradient: decoration,
          color: decoration == null ? context.colors.outlineVariant : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null)
              Icon(icon, color: context.colors.primary, size: 24),
            const SizedBox(height: 4),
            Text(
              name,
              style: context.typography.bodySmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
