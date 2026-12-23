// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import '../../core/haptic/haptic_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/chat_opener.dart';
import '../../core/utils/online_status.dart';
import '../../features/calls/presentation/bloc/calls_bloc.dart';

/// Карточка контакта — как в привычных мессенджерах: длинный тап по
/// человеку в любом списке показывает профиль с быстрыми действиями
/// («Написать», «Позвонить», «Профиль»).
///
/// [userId] — серверный UUID или «nostr:<ЧАРО-ID>»; [npub] — ЧАРО-ID
/// напрямую; [phone] — номер из телефонной книги, если он известен.
Future<void> showCharoContactCard(
  BuildContext context, {
  required String name,
  String? username,
  String? phone,
  String? avatarUrl,
  String? userId,
  String? npub,
  bool isOnline = false,
  DateTime? lastSeen,
}) {
  HapticService.instance.light();
  final isServerUser = userId != null && userId.isNotEmpty && !userId.startsWith('nostr:');
  final charoId = npub ??
      ((userId != null && userId.startsWith('nostr:'))
          ? userId.replaceFirst('nostr:', '')
          : null);

  return showModalBottomSheet(
    context: context,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Ручка листа
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(
                color: Colors.grey.withOpacity(0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),

            // Аватар с индикатором «в сети»
            Stack(
              children: [
                avatarUrl != null && avatarUrl.isNotEmpty
                    ? CircleAvatar(
                        radius: 44,
                        backgroundImage: NetworkImage(avatarUrl),
                      )
                    : CircleAvatar(
                        radius: 44,
                        backgroundColor: context.colors.primary,
                        child: Text(
                          name.trim().isEmpty
                              ? '?'
                              : name.trim().substring(0, 1).toUpperCase(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 30,
                          ),
                        ),
                      ),
                if (isOnline)
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Theme.of(ctx).scaffoldBackgroundColor,
                          width: 3,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              name,
              style: ctx.typography.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              OnlineStatus.format(isOnline: isOnline, lastSeen: lastSeen),
              style: ctx.typography.bodyMedium?.copyWith(
                color: isOnline ? const Color(0xFF10B981) : Colors.grey,
              ),
            ),

            // Информация: @username, номер, ЧАРО-ID
            if ((username != null && username.isNotEmpty) ||
                (phone != null && phone.isNotEmpty) ||
                (charoId != null && charoId.isNotEmpty)) ...[
              const SizedBox(height: 16),
              if (username != null && username.isNotEmpty)
                _CardInfoRow(
                  icon: Icons.alternate_email,
                  text: '@$username',
                ),
              if (phone != null && phone.isNotEmpty)
                _CardInfoRow(icon: Icons.phone_outlined, text: phone),
              if (charoId != null && charoId.isNotEmpty)
                _CardInfoRow(
                  icon: Icons.vpn_key_outlined,
                  text: 'ЧАРО-ID: ${charoId.substring(0, charoId.length > 20 ? 20 : charoId.length)}…',
                ),
            ],

            const SizedBox(height: 20),

            // Действия
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.chat_bubble_outline, size: 20),
                    label: const Text('Написать'),
                    onPressed: () {
                      Navigator.pop(ctx);
                      ChatOpener.openPrivateChat(
                        context,
                        userId: userId,
                        npub: npub,
                        name: name,
                      );
                    },
                  ),
                ),
                if (isServerUser) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.call_outlined, size: 20),
                      label: const Text('Позвонить'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        HapticService.instance.medium();
                        GetIt.instance<CallsBloc>().add(
                          CallsCallInitiated(
                            targetUserId: userId!,
                            isVideo: false,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),

            // Полная страница профиля — для пользователей сервера
            if (isServerUser) ...[
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.person_outline,
                  color: context.colors.primary,
                ),
                title: const Text('Открыть профиль'),
                trailing: Icon(
                  Icons.chevron_right,
                  color: context.colors.onSurface.withOpacity(0.35),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  context.push('/profile/$userId');
                },
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Строка информации в карточке: иконка + текст
class _CardInfoRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _CardInfoRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 18, color: context.colors.onSurface.withOpacity(0.55)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: context.typography.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}
