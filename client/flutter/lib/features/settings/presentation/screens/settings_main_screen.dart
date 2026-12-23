// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../../i18n/localizations_delegate.dart';
import '../../../../shared/widgets/charo_widgets.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../bloc/settings_bloc.dart';

/// Главный экран настроек — премиальный вид с grouped sections,
/// CharoCard группами, gradient header, и premium tiles.
class SettingsMainScreen extends StatelessWidget {
  const SettingsMainScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = CharoLocalizations.of(context);
    // Подзаголовок языка — название выбранного языка
    final settings = context.watch<SettingsBloc>().state;
    final langSubtitle = settings.language == 'system'
        ? l10n['system_language']
        : (AppConstants.supportedLanguages[settings.language] ??
              l10n['system_language']);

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
        appBar: AppBar(title: Text(l10n['settings'])),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            // ── Profile header card ───────────────────────────────
            CharoCard(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              padding: const EdgeInsets.all(16),
              radius: 20,
              gradientColors: [
                context.colors.primary.withOpacity(0.08),
                context.colors.secondary.withOpacity(0.05),
                context.colors.outlineVariant,
              ],
              child: InkWell(
                onTap: () => context.go('/profile'),
                borderRadius: BorderRadius.circular(20),
                child: Row(
                  children: [
                    CharoAvatar(
                      radius: 32,
                      fallbackText: 'П',
                      showRing: true,
                      ringWidth: 2,
                      ringColors: [
                        context.colors.primary,
                        context.colors.secondary,
                      ],
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n['user'],
                            style: context.typography.titleLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '@username',
                            style: context.typography.bodyMedium?.copyWith(
                              color: context.colors.onSurface.withOpacity(0.6),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: context.colors.outline,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.chevron_right,
                        size: 20,
                        color: context.colors.onSurface.withOpacity(0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Account & privacy ─────────────────────────────────
            CharoSection(
              title: l10n['account_privacy'],
              children: [
                CharoTile(
                  icon: Icons.lock_outline,
                  iconColor: const Color(0xFF8B5CF6),
                  title: l10n['privacy'],
                  subtitle: l10n['privacy_subtitle'],
                  onTap: () => context.go('/settings/privacy'),
                ),
                CharoTile(
                  icon: Icons.notifications_outlined,
                  iconColor: const Color(0xFFF59E0B),
                  title: l10n['notifications'],
                  subtitle: l10n['notifications_subtitle'],
                  onTap: () => context.go('/settings/notifications'),
                ),
                CharoTile(
                  icon: Icons.devices_outlined,
                  iconColor: const Color(0xFF06B6D4),
                  title: l10n['devices'],
                  subtitle: l10n['active_sessions'],
                  onTap: () => context.go('/settings/privacy'),
                ),
                CharoTile(
                  icon: Icons.security_outlined,
                  iconColor: const Color(0xFF10B981),
                  title: l10n['two_fa'],
                  subtitle: l10n['two_fa_subtitle'],
                  onTap: () => context.go('/settings/privacy'),
                ),
              ],
            ),

            // ── Appearance ─────────────────────────────────────────
            CharoSection(
              title: l10n['appearance'],
              children: [
                CharoTile(
                  icon: Icons.palette_outlined,
                  iconColor: const Color(0xFFEC4899),
                  title: l10n['appearance'],
                  subtitle: l10n['appearance_subtitle'],
                  onTap: () => context.go('/settings/appearance'),
                ),
                CharoTile(
                  icon: Icons.text_fields,
                  iconColor: const Color(0xFF3B82F6),
                  title: l10n['font_size'],
                  subtitle: l10n['text_size_subtitle'],
                  onTap: () => context.go('/settings/appearance'),
                ),
                CharoTile(
                  icon: Icons.language,
                  iconColor: const Color(0xFF2563EB),
                  title: l10n['language'],
                  subtitle: langSubtitle,
                  onTap: () => context.go('/settings/language'),
                ),
              ],
            ),

            // ── Chats ──────────────────────────────────────────────
            CharoSection(
              title: l10n['chats'],
              children: [
                CharoTile(
                  icon: Icons.chat_bubble_outline,
                  iconColor: const Color(0xFF2563EB),
                  title: l10n['chat_settings'],
                  subtitle: l10n['chat_settings_subtitle'],
                  onTap: () => context.go('/settings/storage'),
                ),
                CharoTile(
                  icon: Icons.emoji_emotions_outlined,
                  iconColor: const Color(0xFFF59E0B),
                  title: l10n['stickers_and_emoji'],
                  subtitle: l10n['stickers_subtitle'],
                  onTap: () => context.go('/sticker-import'),
                ),
              ],
            ),

            // ── Media & storage ────────────────────────────────────
            CharoSection(
              title: l10n['media_and_storage'],
              children: [
                CharoTile(
                  icon: Icons.photo_size_select_large_outlined,
                  iconColor: const Color(0xFFEF4444),
                  title: l10n['media_quality'],
                  subtitle: l10n['media_quality_subtitle'],
                  onTap: () => context.go('/settings/media-quality'),
                ),
                CharoTile(
                  icon: Icons.storage_outlined,
                  iconColor: const Color(0xFF8B5CF6),
                  title: l10n['storage'],
                  subtitle: l10n['storage_subtitle'],
                  onTap: () => context.go('/settings/storage'),
                ),
              ],
            ),

            // ── Network ────────────────────────────────────────────
            CharoSection(
              title: l10n['network_availability'],
              children: [
                CharoTile(
                  icon: Icons.wifi_outlined,
                  iconColor: const Color(0xFF10B981),
                  title: l10n['network_proxy'],
                  subtitle: l10n['network_proxy_subtitle'],
                  onTap: () => context.go('/settings/network'),
                ),
                CharoTile(
                  icon: Icons.battery_charging_full,
                  iconColor: const Color(0xFFF59E0B),
                  title: l10n['energy'],
                  subtitle: l10n['energy_subtitle'],
                  onTap: () => context.go('/settings/energy'),
                ),
                CharoTile(
                  icon: Icons.visibility_outlined,
                  iconColor: const Color(0xFF06B6D4),
                  title: l10n['accessibility'],
                  subtitle: l10n['accessibility_subtitle'],
                  onTap: () => context.go('/settings/notifications'),
                ),
              ],
            ),

            // ── AI assistant ───────────────────────────────────────
            CharoSection(
              title: l10n['ai_assistant'],
              children: [
                CharoTile(
                  icon: Icons.smart_toy_outlined,
                  iconColor: context.colors.primary,
                  title: l10n['ai_settings'],
                  subtitle: l10n['ai_settings_subtitle'],
                  onTap: () => context.go('/ai'),
                ),
              ],
            ),

            // ── About ──────────────────────────────────────────────
            CharoSection(
              title: l10n['about_charo'],
              children: [
                CharoTile(
                  icon: Icons.info_outline,
                  iconColor: context.colors.primary,
                  title: l10n['about_charo'],
                  subtitle: '${l10n['version']} ${AppConstants.appVersion}',
                  onTap: () => context.go('/settings/about'),
                ),
              ],
            ),

            // ── Delete account ────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              child: OutlinedButton.icon(
                onPressed: () => _showDeleteAccountDialog(context),
                icon: const Icon(Icons.delete_forever, color: Colors.red),
                label: Text(
                  l10n['delete_account'],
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
    showDialog(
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
            CharoCard(
              padding: const EdgeInsets.all(16),
              borderWidth: 2,
              borderColor: context.success.withOpacity(0.4),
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
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              context.go(
                '/auth/recover',
                extra: {'accountId': accountId, 'recoveryCode': recoveryCode},
              );
            },
            child: const Text('Восстановить сейчас'),
          ),
        ],
      ),
    );
  }
}
