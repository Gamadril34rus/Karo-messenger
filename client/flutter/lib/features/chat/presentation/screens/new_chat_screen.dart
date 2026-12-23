// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/haptic/haptic_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/chat_opener.dart';
import '../../../../core/utils/online_status.dart';
import '../../../../shared/widgets/charo_contact_card.dart';
import '../../../calls/presentation/bloc/calls_bloc.dart';
import '../../../contacts/data/contact_item.dart';
import '../../../contacts/presentation/bloc/contacts_bloc.dart';

/// Экран «Новый чат» — как в привычных мессенджерах: кнопка «карандаш»
/// сразу открывает список ВСЕХ людей, которым можно написать, с поиском
/// по всему ЧАРО сверху. Никаких пустых экранов «введите запрос».
class NewChatScreen extends StatefulWidget {
  const NewChatScreen({super.key});

  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends State<NewChatScreen> {
  bool _searchMode = false;
  String _query = '';
  final _searchController = TextEditingController();
  Timer? _searchDebounce;

  /// Звонок выбранному человеку: собственный экземпляр блока звонков
  /// (factory в DI — закрываем при уходе с экрана).
  late final CallsBloc _callsBloc = GetIt.instance<CallsBloc>();

  @override
  void initState() {
    super.initState();
    context.read<ContactsBloc>().add(ContactsLoadRequested());
    context.read<ContactsBloc>().add(PhoneBookRequested());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _callsBloc.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: _searchMode
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Имя, @username или номер телефона',
                  border: InputBorder.none,
                ),
                onChanged: _onQueryChanged,
              )
            : const Text('Новый чат'),
        actions: [
          IconButton(
            icon: Icon(_searchMode ? Icons.close : Icons.search),
            onPressed: () {
              HapticService.instance.light();
              setState(() {
                _searchMode = !_searchMode;
                if (!_searchMode) {
                  _searchController.clear();
                  _onQueryChanged('');
                }
              });
            },
          ),
        ],
      ),
      body: BlocBuilder<ContactsBloc, ContactsState>(
        builder: (context, state) {
          if (state is ContactsLoading) {
            return const Center(child: CircularProgressIndicator());
          }
          final loaded = state is ContactsLoaded ? state : null;
          final contacts = loaded?.contacts ?? <ContactItem>[];
          final phoneBook = loaded?.phoneBook ?? <PhoneBookEntry>[];
          final searchResults = loaded?.searchResults ?? const <PhoneUser>[];

          // Кто уже в ЧАРО: совпадения из телефонной книги + контакты
          final bookInCharo = phoneBook
              .where((e) => e.charoUser != null && _matches(e.name, e.phone))
              .toList();
          final bookUserIds =
              bookInCharo.map((e) => e.charoUser!.userId).toSet();

          final query = _query.trim().toLowerCase();
          bool contactMatches(ContactItem c) {
            if (query.isEmpty) return true;
            return c.displayName.toLowerCase().contains(query) ||
                c.username.toLowerCase().contains(query);
          }

          final nostrContacts = contacts
              .where(
                (c) =>
                    c.userId.startsWith('nostr:') &&
                    !bookUserIds.contains(c.userId) &&
                    contactMatches(c),
              )
              .toList();
          final serverContacts = contacts
              .where(
                (c) =>
                    !c.userId.startsWith('nostr:') &&
                    !bookUserIds.contains(c.userId) &&
                    contactMatches(c),
              )
              .toList();
          final toInvite = phoneBook
              .where((e) => e.charoUser == null && _matches(e.name, e.phone))
              .toList();

          final totalCount = bookInCharo.length +
              nostrContacts.length +
              serverContacts.length;

          return Column(
            children: [
              if (loaded?.phoneBookLookupInProgress ?? false)
                const LinearProgressIndicator(minHeight: 2),
              if (loaded?.searchInProgress ?? false)
                const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: ListView(
                  children: [
                    // ── Действия (как в привычных мессенджерах) ──────
                    _EntryTile(
                      icon: Icons.group_add_outlined,
                      color: const Color(0xFF10B981),
                      title: 'Новая группа',
                      onTap: () =>
                          context.push('/create-chat', extra: {'chatType': 'group'}),
                    ),
                    _EntryTile(
                      icon: Icons.campaign_outlined,
                      color: const Color(0xFF3B82F6),
                      title: 'Новый канал',
                      onTap: () =>
                          context.push('/create-chat', extra: {'chatType': 'channel'}),
                    ),
                    _EntryTile(
                      icon: Icons.enhanced_encryption,
                      color: const Color(0xFF8B5CF6),
                      title: 'Секретный чат',
                      onTap: () =>
                          context.push('/create-chat', extra: {'chatType': 'secret'}),
                    ),
                    _EntryTile(
                      icon: Icons.person_add_outlined,
                      color: context.colors.primary,
                      title: 'Добавить контакт',
                      onTap: () => context.push('/contacts'),
                    ),

                    // ── Контакты в ЧАРО ──────────────────────────────
                    if (totalCount > 0) ...[
                      _SectionHeader('Контакты в ЧАРО', '$totalCount'),
                      for (final e in bookInCharo)
                        _PersonTile(
                          name: e.name,
                          subtitle: e.phone,
                          avatarText: e.name,
                          avatarUrl: e.charoUser?.avatarUrl,
                          username: e.charoUser?.username,
                          phone: e.phone,
                          isOnline: e.charoUser?.isOnline ?? false,
                          lastSeen: e.charoUser?.lastSeen,
                          cardUserId: e.charoUser?.userId,
                          cardNpub: e.charoUser?.nostrNpub,
                          onCall: _isServerUser(e.charoUser!.userId)
                              ? () => _startCall(e.charoUser!.userId)
                              : null,
                          onOpen: () => _openChat(
                            userId: e.charoUser!.userId,
                            npub: e.charoUser!.nostrNpub,
                            name: e.name,
                          ),
                        ),
                      for (final c in serverContacts)
                        _PersonTile(
                          name: c.displayName,
                          subtitle: c.username.isNotEmpty
                              ? '@${c.username}'
                              : 'Пользователь ЧАРО',
                          avatarText: c.displayName,
                          avatarUrl: c.avatarUrl,
                          username: c.username,
                          isOnline: c.isOnline,
                          lastSeen: c.lastSeen,
                          cardUserId: c.userId,
                          onCall: () => _startCall(c.userId),
                          onOpen: () => _openChat(userId: c.userId, name: c.displayName),
                        ),
                      for (final c in nostrContacts)
                        _PersonTile(
                          name: c.displayName,
                          subtitle: 'ЧАРО-ID',
                          avatarText: c.displayName,
                          avatarUrl: c.avatarUrl,
                          cardNpub: c.userId.replaceFirst('nostr:', ''),
                          onOpen: () => _openChat(
                            npub: c.userId.replaceFirst('nostr:', ''),
                            name: c.displayName,
                          ),
                        ),
                    ],

                    // ── Найдены в ЧАРО (глобальный поиск) ─────────────
                    if (_query.trim().isNotEmpty && searchResults.isNotEmpty) ...[
                      _SectionHeader('Найдены в ЧАРО', '${searchResults.length}'),
                      for (final u in searchResults)
                        _PersonTile(
                          name: u.displayName,
                          subtitle: u.username.isNotEmpty
                              ? '@${u.username}'
                              : 'Пользователь ЧАРО',
                          avatarText: u.displayName,
                          avatarUrl: u.avatarUrl,
                          username: u.username,
                          isOnline: u.isOnline,
                          lastSeen: u.lastSeen,
                          cardUserId: u.userId,
                          onCall: () => _startCall(u.userId),
                          onOpen: () => _openChat(userId: u.userId, name: u.displayName),
                        ),
                    ]
                    else if (_query.trim().length >= 2 &&
                        (loaded?.searchInProgress ?? false) == false &&
                        searchResults.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                        child: Text(
                          'Никого не нашли — проверьте написание @username или номера',
                          style: context.typography.bodySmall?.copyWith(
                            color: context.colors.onSurface.withOpacity(0.55),
                          ),
                        ),
                      ),

                    // ── Пригласить в ЧАРО ─────────────────────────────
                    if (toInvite.isNotEmpty) ...[
                      _SectionHeader('Пригласить в ЧАРО', '${toInvite.length}'),
                      for (final e in toInvite)
                        ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 16),
                          leading: CircleAvatar(
                            radius: 24,
                            backgroundColor:
                                context.colors.onSurface.withOpacity(0.12),
                            child: Icon(
                              Icons.person_outline,
                              size: 24,
                              color: context.colors.onSurface.withOpacity(0.45),
                            ),
                          ),
                          title: Text(
                            e.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            e.phone,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.typography.bodySmall,
                          ),
                          trailing: TextButton(
                            onPressed: () => _invite(e.phone),
                            style: TextButton.styleFrom(
                              foregroundColor: context.success,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                            ),
                            child: const Text(
                              'Пригласить',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                    ],

                    // ── Пусто ─────────────────────────────────────────
                    if (totalCount == 0 &&
                        searchResults.isEmpty &&
                        toInvite.isEmpty &&
                        (loaded?.phoneBookError == null ||
                            phoneBook.isEmpty))
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          children: [
                            const Text('👥', style: TextStyle(fontSize: 44)),
                            const SizedBox(height: 12),
                            Text(
                              'Контактов пока нет',
                              style: context.typography.titleMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Найдите человека через поиск по @username или разрешите доступ к телефонной книге',
                              textAlign: TextAlign.center,
                              style: context.typography.bodySmall?.copyWith(
                                color:
                                    context.colors.onSurface.withOpacity(0.6),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ─── Действия ─────────────────────────────────────────────────────

  void _onQueryChanged(String v) {
    setState(() => _query = v);
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      context.read<ContactsBloc>().add(ContactSearchRequested(query: v));
    });
  }

  bool _matches(String name, [String? phone]) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (name.toLowerCase().contains(q)) return true;
    final digits = (phone ?? '').replaceAll(RegExp(r'\D'), '');
    return digits.contains(q.replaceAll(RegExp(r'\D'), '')) &&
        digits.isNotEmpty;
  }

  bool _isServerUser(String userId) =>
      userId.isNotEmpty && !userId.startsWith('nostr:');

  /// Открыть чат: выбранный человек → переписка, «Новый чат» заменяется
  /// экраном чата — назад ведёт в список чатов, как в мессенджерах.
  Future<void> _openChat({
    String? userId,
    String? npub,
    required String name,
  }) async {
    await ChatOpener.openPrivateChat(
      context,
      userId: userId,
      npub: npub,
      name: name,
      replace: true,
    );
  }

  /// Позвонить: WS call.initiate → call.created → экран звонка.
  void _startCall(String targetUserId) {
    if (targetUserId.isEmpty || targetUserId.startsWith('nostr:')) return;
    HapticService.instance.medium();
    _callsBloc.add(
      CallsCallInitiated(targetUserId: targetUserId, isVideo: false),
    );
  }

  void _invite(String phone) {
    HapticService.instance.light();
    Share.share(
      'Привет! Я в ЧАРО — мессенджере, который работает без сервера. '
      'Установи его и напиши мне: https://gamadril34rus.github.io/Karo-messenger/',
      subject: 'Приглашение в ЧАРО',
    );
  }
}

// ─── Виджеты ─────────────────────────────────────────────────────────

/// Пункт действий сверху («Новая группа», «Новый канал»…)
class _EntryTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final VoidCallback onTap;

  const _EntryTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: CircleAvatar(
        radius: 24,
        backgroundColor: color.withOpacity(0.15),
        child: Icon(icon, size: 24, color: color),
      ),
      title: Text(
        title,
        style: context.typography.bodyLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: context.colors.primary,
        ),
      ),
      onTap: onTap,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String count;
  const _SectionHeader(this.title, this.count);

  @override
  Widget build(BuildContext context) {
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

/// Цветной аватар с инициалом (или сетевой аватар); кто в сети —
/// с зелёным индикатором, как в привычных мессенджерах.
class _InitialAvatar extends StatelessWidget {
  final String text;
  final String? avatarUrl;
  final bool isOnline;

  static const _palette = [
    Color(0xFF10B981),
    Color(0xFF3B82F6),
    Color(0xFF8B5CF6),
    Color(0xFFEC4899),
    Color(0xFFF59E0B),
    Color(0xFF06B6D4),
  ];

  const _InitialAvatar(this.text, {this.avatarUrl, this.isOnline = false});

  @override
  Widget build(BuildContext context) {
    final base = avatarUrl != null && avatarUrl!.isNotEmpty
        ? CircleAvatar(radius: 24, backgroundImage: NetworkImage(avatarUrl!))
        : CircleAvatar(
            radius: 24,
            backgroundColor: _palette[text.hashCode.abs() % _palette.length],
            child: Text(
              text.trim().isEmpty
                  ? '?'
                  : text.trim().substring(0, 1).toUpperCase(),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
          );
    if (!isOnline) return base;
    return Stack(
      children: [
        base,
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
                color: Theme.of(context).scaffoldBackgroundColor,
                width: 2.5,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Человек, которому можно написать: тап — чат, трубка — звонок,
/// длинный тап — карточка контакта.
class _PersonTile extends StatelessWidget {
  final String name;
  final String subtitle;
  final String avatarText;
  final String? avatarUrl;
  final VoidCallback onOpen;
  final VoidCallback? onCall;

  /// Данные для карточки контакта (длинный тап)
  final String? username;
  final String? phone;
  final bool isOnline;
  final DateTime? lastSeen;
  final String? cardUserId;
  final String? cardNpub;

  const _PersonTile({
    required this.name,
    required this.subtitle,
    required this.avatarText,
    required this.onOpen,
    this.avatarUrl,
    this.onCall,
    this.username,
    this.phone,
    this.isOnline = false,
    this.lastSeen,
    this.cardUserId,
    this.cardNpub,
  });

  @override
  Widget build(BuildContext context) {
    final subtitleText =
        isOnline ? OnlineStatus.format(isOnline: true) : subtitle;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: _InitialAvatar(
        avatarText,
        avatarUrl: avatarUrl,
        isOnline: isOnline,
      ),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        subtitleText,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.typography.bodySmall?.copyWith(
          color: isOnline ? const Color(0xFF10B981) : null,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onCall != null)
            IconButton(
              icon: const Icon(Icons.call_outlined),
              color: context.colors.primary,
              tooltip: 'Позвонить',
              onPressed: onCall,
            ),
          Icon(
            Icons.chevron_right,
            size: 22,
            color: context.colors.onSurface.withOpacity(0.35),
          ),
        ],
      ),
      onTap: onOpen,
      onLongPress: () => showCharoContactCard(
        context,
        name: name,
        username: username,
        phone: phone,
        avatarUrl: avatarUrl,
        userId: cardUserId,
        npub: cardNpub,
        isOnline: isOnline,
        lastSeen: lastSeen,
      ),
    );
  }
}
