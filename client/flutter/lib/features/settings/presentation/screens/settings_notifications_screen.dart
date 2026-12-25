// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/audio/notification_service.dart';
import '../../../../core/domain/charo_repository.dart';
import '../../../../core/utils/logger.dart';
import '../../../../shared/widgets/charo_widgets.dart';
import '../../../../i18n/localizations_delegate.dart';

/// Настройки уведомлений — премиальный grouped layout с серверной синхронизацией
class SettingsNotificationsScreen extends StatefulWidget {
  const SettingsNotificationsScreen({super.key});

  @override
  State<SettingsNotificationsScreen> createState() =>
      _SettingsNotificationsScreenState();
}

class _SettingsNotificationsScreenState
    extends State<SettingsNotificationsScreen> {
  bool _pushEnabled = true;
  bool _soundEnabled = true;
  bool _vibrationEnabled = true;
  bool _previewEnabled = true;
  bool _groupMentions = true;
  String _ringtone = 'По умолчанию';

  /// Ключ выбранной мелодии (файл из assets/sounds, см.
  /// NotificationService.callSounds). Сохраняется локально и
  /// применяется при входящем звонке.
  String _callSoundKey = 'charo_call';
  String _quietHoursStart = '23:00';
  String _quietHoursEnd = '07:00';
  bool _quietHoursEnabled = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    try {
      final repository = GetIt.instance<CharoRepository>();
      final result = await repository.getSettings();
      final push = result.notifications;
      setState(() {
        _pushEnabled =
            push['pushEnabled'] as bool? ??
            push['push_enabled'] as bool? ??
            true;
        _soundEnabled =
            push['soundEnabled'] as bool? ??
            push['sound_enabled'] as bool? ??
            true;
        _vibrationEnabled =
            push['vibrationEnabled'] as bool? ??
            push['vibration_enabled'] as bool? ??
            true;
        _previewEnabled =
            push['previewEnabled'] as bool? ??
            push['preview_enabled'] as bool? ??
            true;
        _groupMentions =
            push['groupMentions'] as bool? ??
            push['group_mentions'] as bool? ??
            true;
        // Мелодия звонка — локальная настройка (NotificationService),
        // не серверная: берём текущую из сервиса
        _callSoundKey = NotificationService.instance.callSoundKey;
        _isLoading = false;
      });
    } catch (e) {
      logger.w('Failed to load push settings: $e');
      setState(() => _isLoading = false);
    }
  }

  Future<void> _saveSettings() async {
    try {
      final repository = GetIt.instance<CharoRepository>();
      await repository.updateNotifications({
        'pushEnabled': _pushEnabled,
        'soundEnabled': _soundEnabled,
        'vibrationEnabled': _vibrationEnabled,
        'previewEnabled': _previewEnabled,
        'groupMentions': _groupMentions,
        'quietHoursEnabled': _quietHoursEnabled,
        'quietHoursStart': _quietHoursStart,
        'quietHoursEnd': _quietHoursEnd,
      });
    } catch (e) {
      logger.e('Failed to save push settings: $e');
    }
  }

  void _onChanged(VoidCallback change) {
    setState(change);
    _saveSettings();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(
          title: Text(CharoLocalizations.of(context)['notifications']),
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(CharoLocalizations.of(context)['notifications']),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          CharoSection(
            title: 'Push-уведомления',
            children: [
              CharoSwitchTile(
                icon: Icons.notifications_active_outlined,
                iconColor: context.colors.primary,
                title: 'Push-уведомления',
                subtitle: 'Получать уведомления о новых сообщениях',
                value: _pushEnabled,
                onChanged: (v) => _onChanged(() => _pushEnabled = v),
              ),
            ],
          ),

          CharoSection(
            title: 'Звук и вибрация',
            children: [
              CharoSwitchTile(
                icon: Icons.volume_up_outlined,
                iconColor: const Color(0xFF10B981),
                title: 'Звук',
                value: _soundEnabled,
                onChanged: (v) => _onChanged(() => _soundEnabled = v),
              ),
              CharoSwitchTile(
                icon: Icons.vibration_outlined,
                iconColor: const Color(0xFF8B5CF6),
                title: 'Вибрация',
                value: _vibrationEnabled,
                onChanged: (v) => _onChanged(() => _vibrationEnabled = v),
              ),
              CharoTile(
                icon: Icons.music_note_outlined,
                iconColor: const Color(0xFFF59E0B),
                title: 'Мелодия звонка',
                subtitle: NotificationService.callSounds[_callSoundKey] ??
                    _ringtone,
                onTap: () => _pickRingtone(),
              ),
            ],
          ),

          CharoSection(
            title: 'Конфиденциальность',
            children: [
              CharoSwitchTile(
                icon: Icons.visibility_off_outlined,
                iconColor: const Color(0xFFEC4899),
                title: 'Предпросмотр',
                subtitle: 'Показывать текст сообщения в уведомлении',
                value: _previewEnabled,
                onChanged: (v) => _onChanged(() => _previewEnabled = v),
              ),
            ],
          ),

          CharoSection(
            title: 'Группы',
            children: [
              CharoSwitchTile(
                icon: Icons.group_outlined,
                iconColor: const Color(0xFF3B82F6),
                title: 'Упоминания в группах',
                subtitle: 'Уведомлять при @упоминании',
                value: _groupMentions,
                onChanged: (v) => _onChanged(() => _groupMentions = v),
              ),
            ],
          ),

          CharoSection(
            title: 'Тихие часы',
            children: [
              CharoSwitchTile(
                icon: Icons.bedtime_outlined,
                iconColor: const Color(0xFF06B6D4),
                title: 'Включить тихие часы',
                subtitle: '$_quietHoursStart — $_quietHoursEnd',
                value: _quietHoursEnabled,
                onChanged: (v) => _onChanged(() => _quietHoursEnabled = v),
              ),
              if (_quietHoursEnabled)
                CharoTile(
                  icon: Icons.schedule_outlined,
                  iconColor: const Color(0xFFF59E0B),
                  title: 'Начало',
                  subtitle: _quietHoursStart,
                  onTap: () => _pickTime(true),
                ),
              if (_quietHoursEnabled)
                CharoTile(
                  icon: Icons.schedule_outlined,
                  iconColor: const Color(0xFFF59E0B),
                  title: 'Конец',
                  subtitle: _quietHoursEnd,
                  onTap: () => _pickTime(false),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Выбор мелодии звонка: настоящие звуки ЧАРО из assets/sounds.
  /// Каждый вариант можно прослушать до выбора (иконка ▶), выбор
  /// применяется сразу и играет как превью — как в привычных мессенджерах.
  void _pickRingtone() {
    final sounds = NotificationService.callSounds;
    String? playingKey;
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          Widget row(String key, String title) => CharoTile(
                icon: playingKey == key
                    ? Icons.graphic_eq
                    : Icons.play_circle_outline,
                iconColor: const Color(0xFFF59E0B),
                title: title,
                trailing: _callSoundKey == key
                    ? Icon(Icons.check_circle, color: ctx.colors.primary)
                    : null,
                onTap: () {
                  // Прослушивание — не выход из шторки: жмём ▶, слушаем,
                  // выбираем отдельной кнопкой «Выбрать» или сразу тапом
                  setSheetState(() => playingKey = key);
                  NotificationService.instance.playPreview(key);
                },
              );
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Мелодия звонка',
                    style: ctx.typography.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final e in sounds.entries) row(e.key, e.value),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Тап по строке = прослушать; кнопка фиксирует выбор
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.check),
                      label: const Text(
                        'Выбрать прослушанную',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: playingKey == null
                          ? null
                          : () async {
                              final key = playingKey!;
                              await NotificationService.instance
                                  .setCallSound(key);
                              if (!mounted) return;
                              setState(() => _callSoundKey = key);
                              Navigator.pop(ctx);
                            },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _pickTime(bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (picked != null) {
      _onChanged(() {
        final str =
            '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
        if (isStart)
          _quietHoursStart = str;
        else
          _quietHoursEnd = str;
      });
    }
  }
}
