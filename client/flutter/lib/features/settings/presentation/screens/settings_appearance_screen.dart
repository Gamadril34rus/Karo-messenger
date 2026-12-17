// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../shared/widgets/charo_widgets.dart';
import '../bloc/settings_bloc.dart';

/// Настройки внешнего вида — премиальный grouped layout.
///
/// Тема, акцент и размер текста подключены к SettingsBloc — изменения
/// применяются мгновенно и переживают перезапуск.
class SettingsAppearanceScreen extends StatefulWidget {
  const SettingsAppearanceScreen({super.key});

  @override
  State<SettingsAppearanceScreen> createState() => _SettingsAppearanceScreenState();
}

class _SettingsAppearanceScreenState extends State<SettingsAppearanceScreen> {
  // Косметические опции (не влияют на ThemeData)
  String _chatBubbleStyle = 'rounded';
  String _chatBackground = 'default';

  @override
  Widget build(BuildContext context) {
    // Значения из состояния блока — обновляются сразу после загрузки
    final settings = context.watch<SettingsBloc>().state;
    final themeMode = settings.themeMode;
    final accentColor = settings.themeAccent;
    final textScale = settings.textScale;

    return Scaffold(
      appBar: AppBar(title: const Text('Оформление')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          // ── Theme gallery: 7 готовых тем (в духе Telegram) ─────
          CharoSection(
            title: 'Тема оформления',
            children: [
              SwitchListTile(
                title: Text('Как в системе',
                    style: context.typography.bodyLarge),
                subtitle: Text('Светлая или тёмная — по настройкам устройства',
                    style: context.typography.bodySmall),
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
                      isSelected: themeMode == preset['mode'] &&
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
                        Text(_textScaleLabel(textScale), style: context.typography.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: context.colors.primary,
                        )),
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
                        style: TextStyle(fontSize: 14 * textScale, height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // ── Chat decoration ───────────────────────────────────
          CharoSection(
            title: 'Оформление чатов',
            children: [
              CharoTile(
                icon: Icons.chat_bubble_outline,
                iconColor: context.colors.primary,
                title: 'Стиль пузырьков',
                subtitle: _bubbleStyleLabel(_chatBubbleStyle),
                onTap: () => _showBubbleStylePicker(),
              ),
              CharoTile(
                icon: Icons.wallpaper_outlined,
                iconColor: const Color(0xFF10B981),
                title: 'Фон чатов',
                subtitle: 'По умолчанию',
                onTap: () => _showWallpaperPicker(),
              ),
            ],
          ),

          // ── App icon ──────────────────────────────────────
          CharoSection(
            title: 'Иконка приложения',
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    _AppIconOption(icon: Icons.bolt, isSelected: true, label: 'Базовая'),
                    const SizedBox(width: 12),
                    _AppIconOption(icon: Icons.flash_on, isSelected: false, label: 'Динамичная'),
                    const SizedBox(width: 12),
                    _AppIconOption(icon: Icons.auto_awesome, isSelected: false, label: 'Премиум'),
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
      case 'rounded': return 'Скруглённые';
      case 'modern': return 'Современные';
      case 'minimal': return 'Минималистичные';
      default: return 'Скруглённые';
    }
  }

  void _showBubbleStylePicker() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Стиль пузырьков', style: context.typography.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              CharoTile(
                title: 'Скруглённые',
                trailing: _chatBubbleStyle == 'rounded' ? Icon(Icons.check_circle, color: context.colors.primary) : null,
                onTap: () { setState(() => _chatBubbleStyle = 'rounded'); Navigator.pop(ctx); },
              ),
              CharoTile(
                title: 'Современные',
                trailing: _chatBubbleStyle == 'modern' ? Icon(Icons.check_circle, color: context.colors.primary) : null,
                onTap: () { setState(() => _chatBubbleStyle = 'modern'); Navigator.pop(ctx); },
              ),
              CharoTile(
                title: 'Минималистичные',
                trailing: _chatBubbleStyle == 'minimal' ? Icon(Icons.check_circle, color: context.colors.primary) : null,
                onTap: () { setState(() => _chatBubbleStyle = 'minimal'); Navigator.pop(ctx); },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showWallpaperPicker() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Фон чатов', style: context.typography.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 16),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: [
                  _WallpaperOption(label: 'По умолчанию', color: context.colors.outlineVariant, isSelected: _chatBackground == 'default'),
                  _WallpaperOption(label: 'Тёмный', color: const Color(0xFF1A1A2E), isSelected: _chatBackground == 'dark'),
                  _WallpaperOption(label: 'Градиент', color: context.colors.primary.withOpacity(0.2), isSelected: _chatBackground == 'gradient'),
                  _WallpaperOption(label: 'Ночной', color: const Color(0xFF0F172A), isSelected: _chatBackground == 'night'),
                  _WallpaperOption(label: 'Бумага', color: const Color(0xFFF5F5DC), isSelected: _chatBackground == 'paper'),
                  _WallpaperOption(label: 'Свой', color: context.colors.outlineVariant, icon: Icons.add_photo_alternate_outlined, isSelected: false),
                ],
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

/// App icon option
class _AppIconOption extends StatelessWidget {
  final IconData icon;
  final bool isSelected;
  final String label;

  const _AppIconOption({required this.icon, required this.isSelected, required this.label});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: AppConstants.animationDurationShort,
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        color: isSelected ? context.colors.primary : context.colors.outlineVariant,
        borderRadius: BorderRadius.circular(20),
        border: isSelected ? Border.all(color: context.colors.onSurface, width: 2) : null,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: isSelected ? Colors.white : context.colors.onSurface, size: 24),
          const SizedBox(height: 2),
          Text(label, style: context.typography.bodySmall?.copyWith(
            color: isSelected ? Colors.white : context.colors.onSurface.withOpacity(0.6),
            fontWeight: FontWeight.w500,
            fontSize: 9,
          )),
        ],
      ),
    );
  }
}

/// Wallpaper option
class _WallpaperOption extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;
  final bool isSelected;

  const _WallpaperOption({
    required this.label,
    required this.color,
    this.icon,
    required this.isSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 80,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
        border: isSelected ? Border.all(color: context.colors.primary, width: 2.5) : null,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null)
            Icon(icon!, color: context.colors.primary, size: 24)
          else if (isSelected)
            Icon(Icons.check_circle, color: context.colors.primary, size: 20),
          const SizedBox(height: 4),
          Text(label, style: context.typography.bodySmall?.copyWith(fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}
