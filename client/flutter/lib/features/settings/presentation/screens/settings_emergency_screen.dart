// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';

import '../../../../core/services/emergency_mode_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/charo_widgets.dart';

/// Экран «Режим ЧС» — экстремальный режим связи.
///
/// Включается при беспилотной опасности, блэкаутах и нестабильной
/// сети: приложение переходит на экономное потребление батареи
/// и трафика, оставаясь на связи.
class SettingsEmergencyScreen extends StatefulWidget {
  const SettingsEmergencyScreen({super.key});

  @override
  State<SettingsEmergencyScreen> createState() => _SettingsEmergencyScreenState();
}

class _SettingsEmergencyScreenState extends State<SettingsEmergencyScreen> {
  @override
  void initState() {
    super.initState();
    EmergencyModeService.instance.enabled.addListener(_onChange);
    EmergencyModeService.instance.textOnly.addListener(_onChange);
  }

  @override
  void dispose() {
    EmergencyModeService.instance.enabled.removeListener(_onChange);
    EmergencyModeService.instance.textOnly.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final emergency = EmergencyModeService.instance;
    final enabled = emergency.enabled.value;
    final textOnly = emergency.textOnly.value;

    return Scaffold(
      appBar: AppBar(title: const Text('Режим ЧС')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          // ─── Что это такое ───────────────────────────────────────
          CharoCard(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: enabled
                        ? const Color(0xFFE31937).withOpacity(0.15)
                        : context.colors.outlineVariant,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.warning_amber_rounded,
                    color: enabled ? const Color(0xFFE31937) : context.colors.onSurface.withOpacity(0.6),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Экстремальный режим связи',
                        style: context.typography.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'При беспилотной опасности и отключениях света мессенджер '
                        'переходит на экономное потребление батареи и трафика, '
                        'но продолжает работать: сообщения доходят, связь не теряется.',
                        style: context.typography.bodyMedium?.copyWith(
                          color: context.colors.onSurface.withOpacity(0.7),
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ─── Главный переключатель ──────────────────────────────
          CharoSection(
            title: 'Управление',
            children: [
              CharoSwitchTile(
                icon: Icons.battery_saver,
                iconColor: enabled ? const Color(0xFFE31937) : context.colors.onSurface.withOpacity(0.5),
                title: 'Режим ЧС',
                subtitle: enabled
                    ? 'Включён — экономия батареи и трафика'
                    : 'Выключен — обычный режим работы',
                value: enabled,
                onChanged: (v) => emergency.setEnabled(v),
              ),
              if (enabled)
                CharoSwitchTile(
                  icon: Icons.notes_outlined,
                  iconColor: context.colors.primary,
                  title: 'Только текст',
                  subtitle: 'Не загружать медиа вообще — максимум экономии трафика',
                  value: textOnly,
                  onChanged: (v) => emergency.setTextOnly(v),
                ),
            ],
          ),

          // ─── Что меняется ──────────────────────────────────────
          CharoSection(
            title: 'Что меняется в режиме ЧС',
            children: [
              _EffectTile(
                icon: Icons.monitor_heart_outlined,
                title: 'Пульс соединения',
                subtitle: 'Проверка связи каждые 30 сек → каждые 2 мин',
                active: enabled,
              ),
              _EffectTile(
                icon: Icons.cloud_sync_outlined,
                title: 'Опрос сервера',
                subtitle: 'Пауза 35 сек между циклами обновлений',
                active: enabled,
              ),
              _EffectTile(
                icon: Icons.photo_size_select_small_outlined,
                title: 'Медиа',
                subtitle: 'Фото и видео сжимаются до «Эконом» (640 px, 60%)',
                active: enabled,
              ),
              _EffectTile(
                icon: Icons.download_outlined,
                title: 'Автоскачивание',
                subtitle: 'Отключено — медиа грузятся только по нажатию',
                active: enabled,
              ),
              if (enabled && textOnly)
                _EffectTile(
                  icon: Icons.text_fields,
                  title: 'Только текст',
                  subtitle: 'Медиа в чатах заменяются заглушками',
                  active: true,
                ),
            ],
          ),

          // ─── Подсказка ──────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text(
              'Сообщения и звонки продолжают работать через любой доступный канал: '
              'WebSocket, long-polling или прокси. E2E-шифрование не отключается '
              'ни в каком режиме.',
              style: context.typography.bodySmall?.copyWith(
                color: context.colors.onSurface.withOpacity(0.5),
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Строка «что изменится» с индикатором активности
class _EffectTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool active;

  const _EffectTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    return CharoTile(
      icon: icon,
      iconColor: active ? context.colors.primary : context.colors.onSurface.withOpacity(0.4),
      title: title,
      subtitle: subtitle,
    );
  }
}
