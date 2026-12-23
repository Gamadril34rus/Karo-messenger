// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../bloc/settings_bloc.dart';

/// Главный экран настроек — как в привычных мессенджерах: профиль
/// сверху, ниже — группы с круглыми цветными иконками, у каждого
/// пункта подзаголовок.
class SettingsMainScreen extends StatelessWidget {
  const SettingsMainScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocListener<AuthBloc, AuthState>(
      listener: (context, state) {
        if (state is AuthAccountDeleted) {
          _showRecoveryCodeDialog(context, state.accountId, state.recoveryCode);
        } else if (state is AuthError) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.message),
              backgroundColor: context.colors.error,
            ),
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Настройки')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            // ── Профиль ────────────────────────────────────────────
            FutureBuilder<Map<String, String>>(
              future: _profile(),
              builder: (context, snap) {
                final name = snap.data?['name'] ?? 'Пользователь';
                final phone = snap.data?['phone'] ?? '';
                final username = snap.data?['username'] ?? '';
                final subtitle = username.isEmpty
                    ? (phone.isEmpty ? 'Аккаунт ЧАРО' : _formatPhone(phone))
                    : '${phone.isEmpty ? '' : '${_formatPhone(phone)} · '}${'@$username'}';
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Material(
                    color: context.colors.primary.withOpacity(0.07),
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      onTap: () {
                        HapticService.instance.light();
                        context.push('/settings/account');
                      },
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 30,
                              backgroundColor: context.colors.primary,
                              child: Text(
                                name.trim().isEmpty
                                    ? '?'
                                    : name.trim().substring(0, 1).toUpperCase(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 22,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.typography.titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    subtitle,
                                    style: context.typography.bodyMedium
                                        ?.copyWith(
                                          color: context.colors.onSurface
                                              .withOpacity(0.6),
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              size: 24,
                              color: context.colors.onSurface.withOpacity(0.4),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),

            // ── Основные группы ────────────────────────────────────
            _SettingsTile(
              icon: Icons.manage_accounts,
              color: const Color(0xFF3B82F6),
              title: 'Аккаунт',
              subtitle: 'Номер, имя пользователя, «О себе»',
              onTap: () => context.push('/settings/account'),
            ),
            _SettingsTile(
              icon: Icons.chat_bubble_outline,
              color: const Color(0xFFF59E0B),
              title: 'Настройки чатов',
              subtitle: 'Обои, ночной режим, анимации',
              onTap: () => context.push('/settings/appearance'),
            ),
            _SettingsTile(
              icon: Icons.lock_outline,
              color: const Color(0xFF10B981),
              title: 'Конфиденциальность',
              subtitle: 'Время захода, устройства, ключи доступа',
              onTap: () => context.push('/settings/privacy'),
            ),
            _SettingsTile(
              icon: Icons.notifications_outlined,
              color: const Color(0xFFEF4444),
              title: 'Уведомления',
              subtitle: 'Звуки, звонки, счётчик сообщений',
              onTap: () => context.push('/settings/notifications'),
            ),
            _SettingsTile(
              icon: Icons.storage_outlined,
              color: const Color(0xFF3B82F6),
              title: 'Данные и память',
              subtitle: 'Настройки загрузки медиафайлов',
              onTap: () => context.push('/settings/storage'),
            ),
            _SettingsTile(
              icon: Icons.emoji_emotions_outlined,
              color: const Color(0xFFF59E0B),
              title: 'Стикеры и эмодзи',
              subtitle: 'Наборы, импорт, избранное',
              // Раньше вело на /chats — «вылетало на главную»
              onTap: () => context.push('/sticker-import'),
            ),
            _SettingsTile(
              icon: Icons.battery_charging_full,
              color: const Color(0xFFF59E0B),
              title: 'Энергосбережение',
              subtitle: 'Экономия энергии при низком заряде',
              onTap: () => context.push('/settings/energy'),
            ),
            _SettingsTile(
              icon: Icons.language,
              color: const Color(0xFF3B82F6),
              title: 'Язык',
              // Название выбранного языка, а не захардкоженное «Русский»
              subtitle: _currentLanguageName(context),
              onTap: () => context.push('/settings/language'),
            ),

            const SizedBox(height: 12),

            // ── Помощь ────────────────────────────────────────────
            const _GroupLabel('Помощь'),
            _SettingsTile(
              icon: Icons.help_outline,
              color: const Color(0xFF06B6D4),
              title: 'Задать вопрос',
              subtitle: 'Написать разработчику',
              onTap: () => _askQuestion(context),
            ),
            _SettingsTile(
              icon: Icons.privacy_tip_outlined,
              color: const Color(0xFF8B5CF6),
              title: 'Политика конфиденциальности',
              subtitle: 'Как ЧАРО обращается с данными',
              onTap: () => context.push('/settings/privacy-policy'),
            ),
            _SettingsTile(
              icon: Icons.info_outline,
              color: context.colors.primary,
              title: 'О ЧАРО',
              subtitle: 'Версия ${AppConstants.appVersion}',
              onTap: () => context.push('/settings/about'),
            ),

            // ── Удалить аккаунт ───────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              child: OutlinedButton.icon(
                onPressed: () => _showDeleteAccountDialog(context),
                icon: const Icon(Icons.delete_forever, color: Colors.red),
                label: const Text(
                  'Удалить аккаунт',
                  style: TextStyle(color: Colors.red),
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
      ),
    );
  }

  /// Название выбранного языка для подзаголовка пункта «Язык».
  static String _currentLanguageName(BuildContext context) {
    final language = context.watch<SettingsBloc>().state.language;
    if (language == 'system' || language.isEmpty) return 'Системный';
    return AppConstants.supportedLanguages[language] ?? 'Системный';
  }

  static Future<Map<String, String>> _profile() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return {
        'name': prefs.getString('profile_name') ?? 'Пользователь',
        'phone': prefs.getString('profile_phone') ?? '',
        'username': prefs.getString('profile_username') ?? '',
      };
    } catch (_) {
      return {'name': 'Пользователь', 'phone': '', 'username': ''};
    }
  }

  static String _formatPhone(String digits) {
    if (digits.length == 11) {
      return '+${digits[0]} (${digits.substring(1, 4)}) ${digits.substring(4, 7)}-'
          '${digits.substring(7, 9)}-${digits.substring(9)}';
    }
    return digits;
  }

  void _askQuestion(BuildContext context) {
    HapticService.instance.light();
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Задать вопрос',
                style: context.typography.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Напишите разработчику на butaev.example@charo.chat — '
                'ответим в течение 1–2 дней.',
                style: context.typography.bodyMedium?.copyWith(
                  color: context.colors.onSurface.withOpacity(0.7),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  void _showDeleteAccountDialog(BuildContext context) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber, color: Colors.red, size: 28),
            SizedBox(width: 12),
            Text('Удалить аккаунт?'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Это действие можно отменить в течение 30 дней с помощью '
              'кода восстановления.\n\n'
              'Что будет удалено:\n'
              '• Все сообщения\n'
              '• Все медиа-файлы\n'
              '• Контакты и настройки\n'
              '• Ключи шифрования\n\n'
              'Введите DELETE для подтверждения:',
            ),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              decoration: const InputDecoration(hintText: 'DELETE'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text == 'DELETE') {
                Navigator.pop(ctx);
                context.read<AuthBloc>().add(
                  AuthDeleteAccountRequested(confirmation: 'DELETE'),
                );
              }
            },
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Удалить навсегда'),
          ),
        ],
      ),
    );
  }

  void _showRecoveryCodeDialog(
    BuildContext context,
    String accountId,
    String recoveryCode,
  ) {
    HapticService.instance.heavy();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.restore, color: Color(0xFF10B981), size: 28),
            SizedBox(width: 12),
            Text('Аккаунт удалён'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Ваш аккаунт был удалён. Для восстановления используйте код ниже:',
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                border: Border.all(
                  color: context.success.withOpacity(0.4),
                  width: 2,
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Text(
                    'Код восстановления',
                    style: context.typography.labelMedium?.copyWith(
                      color: context.success,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    recoveryCode,
                    style: context.typography.headlineLarge?.copyWith(
                      letterSpacing: 4,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '• Код действителен 30 дней\n'
              '• Сохраните его в безопасном месте\n'
              '• Для восстановления: Войти → Восстановить аккаунт',
              style: context.typography.bodySmall?.copyWith(
                color: context.colors.onSurface.withOpacity(0.6),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              context.go('/login');
            },
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }
}

/// Серый маленький заголовок группы.
class _GroupLabel extends StatelessWidget {
  final String text;
  const _GroupLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Text(
        text,
        style: context.typography.labelLarge?.copyWith(
          color: context.colors.onSurface.withOpacity(0.5),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Пункт настроек: круглая цветная иконка, заголовок, подзаголовок.
class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SettingsTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticService.instance.light();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: Icon(icon, color: Colors.white, size: 21),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: context.typography.titleMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.typography.bodySmall?.copyWith(
                        color: context.colors.onSurface.withOpacity(0.55),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                size: 22,
                color: context.colors.onSurface.withOpacity(0.35),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
