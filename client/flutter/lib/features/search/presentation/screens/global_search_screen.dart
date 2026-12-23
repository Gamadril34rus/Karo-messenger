// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/domain/charo_repository.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/chat_opener.dart';
import '../../../../core/utils/online_status.dart';
import '../../../../shared/widgets/charo_contact_card.dart';
import '../../../chat/data/chat_item.dart';
import '../../../chat/data/message_item.dart';
import '../../../contacts/data/contact_item.dart';

/// Глобальный поиск ЧАРО — как в привычных мессенджерах: с главного
/// экрана можно найти людей (по @username / имени / номеру), чаты,
/// сообщения и контакты одним запросом.
class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({super.key});

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  bool _loading = false;
  String _query = '';

  List<UserSearchResult> _people = const [];
  List<ChatItem> _chats = const [];
  List<MessageItem> _messages = const [];
  List<ContactItem> _contacts = const [];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _query = value;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _search);
    setState(() {});
  }

  Future<void> _search() async {
    final q = _query.trim();
    if (q.length < 2) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _people = const [];
        _chats = const [];
        _messages = const [];
        _contacts = const [];
      });
      return;
    }

    setState(() => _loading = true);
    final repo = GetIt.instance<CharoRepository>();

    // Люди — глобальный поиск по всему ЧАРО
    try {
      final people = await repo.searchUsers(q);
      if (!mounted) return;
      setState(() => _people = people);
    } catch (_) {
      if (mounted) setState(() => _people = const []);
    }

    // Чаты / сообщения / контакты
    try {
      final result = await repo.search(q);
      if (!mounted) return;
      setState(() {
        _chats = result.chats;
        _messages = result.messages;
        _contacts = result.contacts;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final empty = _people.isEmpty &&
        _chats.isEmpty &&
        _messages.isEmpty &&
        _contacts.isEmpty;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Поиск: @username, имя, номер, чаты, сообщения',
            border: InputBorder.none,
          ),
          onChanged: _onChanged,
        ),
        actions: [
          if (_controller.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close),
              onPressed: () {
                _controller.clear();
                _onChanged('');
              },
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : empty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      _query.trim().length < 2
                          ? 'Введите минимум 2 символа — найдём людей, чаты и сообщения'
                          : 'Ничего не найдено. Проверьте написание @username или номера',
                      textAlign: TextAlign.center,
                      style: context.typography.bodyLarge?.copyWith(
                        color: context.colors.onSurface.withOpacity(0.5),
                      ),
                    ),
                  ),
                )
              : ListView(
                  children: [
                    if (_people.isNotEmpty) ...[
                      _header(context, 'Люди в ЧАРО', '${_people.length}'),
                      for (final u in _people)
                        ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 16),
                          leading: Stack(
                            children: [
                              CircleAvatar(
                                radius: 24,
                                backgroundColor:
                                    context.colors.primary.withOpacity(0.15),
                                child: Text(
                                  _initial(u.displayName ?? u.username),
                                  style: TextStyle(
                                    color: context.colors.primary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 18,
                                  ),
                                ),
                              ),
                              if (u.isOnline)
                                Positioned(
                                  right: 0,
                                  bottom: 0,
                                  child: Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Theme.of(context)
                                            .scaffoldBackgroundColor,
                                        width: 2.5,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          title: Text(
                            (u.displayName?.isNotEmpty ?? false)
                                ? u.displayName!
                                : u.username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            OnlineStatus.format(
                              isOnline: u.isOnline,
                              lastSeen: u.lastSeen,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.typography.bodySmall?.copyWith(
                              color: u.isOnline
                                  ? const Color(0xFF10B981)
                                  : null,
                            ),
                          ),
                          trailing: Icon(
                            Icons.chevron_right,
                            size: 22,
                            color: context.colors.onSurface.withOpacity(0.35),
                          ),
                          onTap: () async {
                            await ChatOpener.openPrivateChat(
                              context,
                              userId: u.userId,
                              name: u.displayName ?? u.username,
                            );
                          },
                          onLongPress: () => showCharoContactCard(
                            context,
                            name: (u.displayName?.isNotEmpty ?? false)
                                ? u.displayName!
                                : u.username,
                            username: u.username,
                            avatarUrl: u.avatarUrl,
                            userId: u.userId,
                            isOnline: u.isOnline,
                            lastSeen: u.lastSeen,
                          ),
                        ),
                    ],
                    if (_chats.isNotEmpty) ...[
                      _header(context, 'Чаты', '${_chats.length}'),
                      for (final c in _chats)
                        ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 16),
                          leading: CircleAvatar(
                            radius: 24,
                            backgroundColor:
                                context.colors.onSurface.withOpacity(0.12),
                            child: Icon(
                              c.type == 'private'
                                  ? Icons.person_outline
                                  : Icons.group_outlined,
                              size: 24,
                              color: context.colors.onSurface.withOpacity(0.45),
                            ),
                          ),
                          title: Text(
                            c.title ?? 'Чат',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: c.lastMessage != null
                              ? Text(
                                  c.lastMessage!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.typography.bodySmall,
                                )
                              : null,
                          onTap: () {
                            HapticService.instance.light();
                            context.push('/chat/${c.id}');
                          },
                        ),
                    ],
                    if (_messages.isNotEmpty) ...[
                      _header(context, 'Сообщения', '${_messages.length}'),
                      for (final m in _messages)
                        ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 16),
                          leading: Icon(
                            Icons.chat_bubble_outline,
                            size: 24,
                            color: context.colors.primary,
                          ),
                          title: Text(
                            m.senderName ?? 'Сообщение',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            m.text ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.typography.bodySmall,
                          ),
                          onTap: () {
                            HapticService.instance.light();
                            context.push('/chat/${m.chatId}');
                          },
                        ),
                    ],
                    if (_contacts.isNotEmpty) ...[
                      _header(context, 'Контакты', '${_contacts.length}'),
                      for (final c in _contacts)
                        ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 16),
                          leading: Stack(
                            children: [
                              CircleAvatar(
                                radius: 24,
                                backgroundColor:
                                    context.colors.primary.withOpacity(0.15),
                                child: Text(
                                  _initial(c.displayName),
                                  style: TextStyle(
                                    color: context.colors.primary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 18,
                                  ),
                                ),
                              ),
                              if (c.isOnline)
                                Positioned(
                                  right: 0,
                                  bottom: 0,
                                  child: Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Theme.of(context)
                                            .scaffoldBackgroundColor,
                                        width: 2.5,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          title: Text(
                            c.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            OnlineStatus.format(
                              isOnline: c.isOnline,
                              lastSeen: c.lastSeen,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.typography.bodySmall?.copyWith(
                              color: c.isOnline
                                  ? const Color(0xFF10B981)
                                  : null,
                            ),
                          ),
                          onTap: () async {
                            await ChatOpener.openPrivateChat(
                              context,
                              userId: c.userId,
                              name: c.displayName,
                            );
                          },
                          onLongPress: () => showCharoContactCard(
                            context,
                            name: c.displayName,
                            username: c.username,
                            avatarUrl: c.avatarUrl,
                            userId: c.userId,
                            isOnline: c.isOnline,
                            lastSeen: c.lastSeen,
                          ),
                        ),
                    ],
                  ],
                ),
    );
  }

  String _initial(String s) =>
      s.trim().isEmpty ? '?' : s.trim().substring(0, 1).toUpperCase();

  Widget _header(BuildContext context, String title, String count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: context.typography.labelMedium?.copyWith(
              color: context.colors.primary,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
          const Spacer(),
          Text(
            count,
            style: context.typography.labelMedium?.copyWith(
              color: context.colors.onSurface.withOpacity(0.45),
            ),
          ),
        ],
      ),
    );
  }
}
