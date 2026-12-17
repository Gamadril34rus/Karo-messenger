// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';

import '../../../../core/network/network_quality_monitor.dart';
import '../../../../core/services/emergency_mode_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/charo_widgets.dart';

/// Экран «Режим ЧС» — экстремальный режим связи.
///
/// При беспилотной опасности операторы режут мобильную сеть до H/Edge.
/// Режим включается сам (NetworkQualityMonitor видит это по RTT и полосе)
/// или вручную: приложение переходит на экономное потребление батареи
/// и трафика, оставаясь на связи — как аська на диал-апе.
class SettingsEmergencyScreen extends StatefulWidget {
  const SettingsEmergencyScreen({super.key});

  @override
  State<SettingsEmergencyScreen> createState() => _SettingsEmergencyScreenState();
}

class _SettingsEmergencyScreenState extends State<SettingsEmergencyScreen> {
  @override
  void initState() {
    super.initState();
    final emergency = EmergencyModeService.instance;
    final monitor = NetworkQualityMonitor.instance;
    emergency.enabled.addListener(_onChange);
    emergency.textOnly.addListener(_onChange);
    emergency.autoDetect.addListener(_onChange);
    emergency.source.addListener(_onChange);
    monitor.linkClass.addListener(_onChange);
    monitor.lastSnapshot.addListener(_onChange);
  }

  @override
  void dispose() {
    final emergency = EmergencyModeService.instance;
    final monitor = NetworkQualityMonitor.instance;
    emergency.enabled.removeListener(_onChange);
    emergency.textOnly.removeListener(_onChange);
    emergency.autoDetect.removeListener(_onChange);
    emergency.source.removeListener(_onChange);
    monitor.linkClass.removeListener(_onChange);
    monitor.lastSnapshot.removeListener(_onChange);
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
    final autoDetect = emergency.autoDetect.value;
    final source = emergency.source.value;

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
                        'При беспилотной опасности оператор оставляет только H или Edge — '
                        'и даже на такой сети мессенджер продолжает работать: '
                        'сообщения доходят, батарея и трафик экономятся.',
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

          // ─── Автодетекция «резаной» сети ─────────────────────────
          CharoSection(
            title: 'Автодетекция сети',
            children: [
              CharoSwitchTile(
                icon: Icons.network_check,
                iconColor: autoDetect
                    ? context.colors.primary
                    : context.colors.onSurface.withOpacity(0.5),
                title: 'Реагировать на деградацию сети',
                subtitle: 'Оператор режет 4G/5G до H или Edge — режим включится сам',
                value: autoDetect,
                onChanged: (v) => emergency.setAutoDetect(v),
              ),
              _buildLinkStatusTile(),
            ],
          ),

          // ─── Главный переключатель ──────────────────────────────
          CharoSection(
            title: 'Управление',
            children: [
              CharoSwitchTile(
                icon: Icons.battery_saver,
                iconColor: enabled ? const Color(0xFFE31937) : context.colors.onSurface.withOpacity(0.5),
                title: 'Режим ЧС',
                subtitle: _mainSwitchSubtitle(enabled, source, autoDetect),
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
                subtitle: '30 сек → 60 сек (H) / 2 мин (Edge)',
                active: enabled,
              ),
              _EffectTile(
                icon: Icons.cloud_sync_outlined,
                title: 'Опрос сервера',
                subtitle: 'Доп. пауза 15 сек (H) / 35 сек (Edge) между циклами',
                active: enabled,
              ),
              _EffectTile(
                icon: Icons.swap_horiz_outlined,
                title: 'Файлы — напрямую',
                subtitle: 'Передача P2P устройство↔устройство, сервер — только сигнал',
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
              'Класс сети определяется по задержке и скорости: H — это задержка '
              '350–900 мс, Edge — выше 900 мс или скорость ниже 150 Кбит/с. '
              'Сообщения и звонки работают через любой канал: WebSocket, '
              'long-polling или прокси. E2E-шифрование не отключается '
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

  String _mainSwitchSubtitle(
    bool enabled,
    EmergencySource source,
    bool autoDetect,
  ) {
    if (enabled && source == EmergencySource.automatic) {
      return 'Включён автоматически — сеть H/Edge';
    }
    if (enabled) {
      return 'Включён вручную — экономия батареи и трафика';
    }
    if (autoDetect) {
      return 'Выключен — включится сам при деградации сети';
    }
    return 'Выключен — обычный режим работы';
  }

  Widget _buildLinkStatusTile() {
    final monitor = NetworkQualityMonitor.instance;
    final cls = monitor.linkClass.value;
    final snap = monitor.lastSnapshot.value;

    IconData icon;
    Color color;
    switch (cls) {
      case LinkClass.broadband:
        icon = Icons.signal_cellular_4_bar;
        color = const Color(0xFF16A34A);
      case LinkClass.h:
        icon = Icons.signal_cellular_alt_2_bar;
        color = const Color(0xFFF59E0B);
      case LinkClass.edge:
        icon = Icons.signal_cellular_connected_no_internet_4_bar;
        color = const Color(0xFFE31937);
      case LinkClass.offline:
        icon = Icons.signal_cellular_null;
        color = Colors.grey;
    }

    return CharoTile(
      icon: icon,
      iconColor: color,
      title: 'Сеть сейчас: ${cls.label}',
      subtitle: _linkDetails(snap),
    );
  }

  String _linkDetails(NetworkQualitySnapshot? snap) {
    if (snap == null) return 'Измеряем…';
    if (!snap.cellular) return 'Канал быстрый — ограничений не видно';
    final parts = <String>['RTT ${snap.rttMs} мс'];
    if (snap.bandwidthKbps > 0) parts.add('~${snap.bandwidthKbps} Кбит/с');
    return parts.join(' · ');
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
