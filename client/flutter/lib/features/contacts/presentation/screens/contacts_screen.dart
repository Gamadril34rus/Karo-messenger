// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/domain/charo_repository.dart';
import '../../../../core/storage/local_db.dart' as db;
import '../../../../core/theme/app_theme.dart';
import '../../../../core/accessibility/charo_accessibility.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../../shared/widgets/charo_empty_state.dart';
import '../../../../shared/widgets/charo_widgets.dart';
import '../../data/contact_item.dart';
import '../bloc/contacts_bloc.dart';

/// Экран контактов — поиск, телефонная книга (кто уже в ЧАРО / кого
/// пригласить), поиск человека по номеру телефона, добавление, QR.
class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  bool _searchMode = false;
  String _query = '';
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    context.read<ContactsBloc>().add(ContactsLoadRequested());
    // Телефонная книга грузится сразу: на телефоне — список с метками,
    // в вебе — пояснение, что функция для приложения
    context.read<ContactsBloc>().add(PhoneBookRequested());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(String name, String username, [String? phone]) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) ||
        username.toLowerCase().contains(q) ||
        (phone ?? '').replaceAll(RegExp(r'\D'), '').contains(q.replaceAll(RegExp(r'\D'), ''));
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
                  hintText: 'Поиск по контактам и телефонам',
                  border: InputBorder.none,
                ),
                onChanged: (v) => setState(() => _query = v),
              )
            : const Text('Контакты'),
        actions: [
          IconButton(
            icon: Icon(_searchMode ? Icons.close : Icons.search),
            onPressed: () {
              HapticService.instance.light();
              setState(() {
                _searchMode = !_searchMode;
                if (!_searchMode) {
                  _query = '';
                  _searchController.clear();
                }
              });
            },
          ),
          IconButton(icon: const Icon(Icons.person_add), onPressed: _showAddContact),
          PopupMenuButton(
            itemBuilder: (ctx) => [
              const PopupMenuItem(value: 'sync', child: Text('Синхронизировать')),
              const PopupMenuItem(value: 'phonebook', child: Text('Обновить телефонную книгу')),
              const PopupMenuItem(value: 'invite', child: Text('Пригласить друга')),
              const PopupMenuItem(value: 'qr', child: Text('QR-код')),
            ],
            onSelected: (v) {
              HapticService.instance.light();
              if (v == 'sync') context.read<ContactsBloc>().add(ContactsSyncRequested());
              if (v == 'phonebook') context.read<ContactsBloc>().add(PhoneBookRequested());
              if (v == 'invite') _inviteFriend();
              if (v == 'qr') _showQrCode();
            },
          ),
        ],
      ),
      body: BlocBuilder<ContactsBloc, ContactsState>(
        builder: (context, state) {
          if (state is ContactsLoading) return const Center(child: CircularProgressIndicator());
          if (state is ContactsError) return Center(
            child: CharoCard(
              gradientColors: [context.colors.error.withOpacity(0.08), context.colors.outlineVariant],
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.error_outline, size: 48, color: context.colors.error),
                const SizedBox(height: 16),
                Text(state.message, style: context.typography.bodyLarge),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () {
                    HapticService.instance.light();
                    context.read<ContactsBloc>().add(ContactsLoadRequested());
                  },
                  child: const Text('Повторить'),
                ),
              ]),
            ),
          );
          final contacts = state is ContactsLoaded ? state.contacts : <ContactItem>[];
          final phoneBook = state is ContactsLoaded ? state.phoneBook : <PhoneBookEntry>[];
          final phoneBookError = state is ContactsLoaded ? state.phoneBookError : null;

          final online = contacts.where((c) => c.isOnline && _matches(c.displayName, c.username)).toList();
          final offline = contacts.where((c) => !c.isOnline && _matches(c.displayName, c.username)).toList();
          final bookEntries = phoneBook.where((e) => _matches(e.name, '', e.phone)).toList();

          return ListView(
            children: [
              // ── Найти по номеру телефона ────────────────────────
              _FindByPhoneCard(onFound: _openChatWith),
              const SizedBox(height: 12),

              // ── Телефонная книга: кто в ЧАРО / кого пригласить ──
              if (bookEntries.isNotEmpty || phoneBookError != null) ...[
                CharoSection(
                  title: 'Телефонная книга',
                  children: [
                    if (phoneBookError != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: Text(
                          phoneBookError,
                          style: context.typography.bodySmall?.copyWith(
                            color: context.colors.onSurface.withOpacity(0.6),
                          ),
                        ),
                      ),
                    for (final e in bookEntries.take(50))
                      _PhoneBookTile(entry: e, onTap: () => _openChatWith(e.charoUser!)),
                  ],
                ),
                const SizedBox(height: 12),
              ],

              // ── Контакты ЧАРО ─────────────────────────────────────
              if (contacts.isEmpty && phoneBook.isEmpty && phoneBookError == null)
                CharoEmptyState(
                  emoji: '👥',
                  title: 'Нет контактов',
                  subtitle: 'Синхронизируйте телефонную книгу или найдите по номеру',
                  actionLabel: 'Синхронизировать',
                  onAction: () {
                    HapticService.instance.medium();
                    context.read<ContactsBloc>().add(ContactsSyncRequested());
                  },
                ),
              if (online.isNotEmpty)
                CharoSection(
                  title: 'В сети — ${online.length}',
                  children: [for (final c in online) _ContactTile(contact: c)],
                ),
              if (offline.isNotEmpty)
                CharoSection(
                  title: 'Остальные — ${offline.length}',
                  children: [for (final c in offline) _ContactTile(contact: c)],
                ),
            ],
          );
        },
      ),
    );
  }

  // ─── Открыть чат с найденным пользователем ──────────────────────
  // Приоритет — интернет-чат без сервера (ЧАРО-ID), иначе обычный чат.
  Future<void> _openChatWith(PhoneUser user) async {
    HapticService.instance.light();
    final npub = user.nostrNpub;
    if (npub != null && npub.startsWith('npub1') && npub.length >= 40) {
      final chatId = 'nostr:$npub';
      try {
        final localDb = db.AppDatabase();
        await localDb.insertChat(db.LocalChatsCompanion.insert(
          id: chatId,
          type: const Value('private'),
          title: Value(user.displayName),
          updatedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ));
      } catch (_) {}
      if (mounted) context.go('/chat/$chatId');
    } else {
      if (mounted) context.go('/chat/${user.userId}');
    }
  }

  void _inviteFriend() {
    Share.share(
      'Пишите мне в ЧАРО — мессенджере, который работает даже без сервера: '
      'https://gamadril34rus.github.io/Karo-messenger/',
      subject: 'ЧАРО — мессенджер',
    );
  }

  void _showAddContact() {
    final controller = TextEditingController();
    HapticService.instance.light();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Добавить контакт'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(hintText: 'Имя пользователя или телефон'),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              context.read<ContactsBloc>().add(ContactAdded(identifier: controller.text.trim()));
            },
            child: const Text('Добавить'),
          ),
        ],
      ),
    );
  }

  void _showQrCode() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ваш QR-код'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 200,
              height: 200,
              decoration: BoxDecoration(
                color: context.colors.outlineVariant,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Center(child: Icon(Icons.qr_code_2, size: 160)),
            ),
            const SizedBox(height: 16),
            Text('Покажите этот код другу', style: context.typography.bodyMedium),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Закрыть'))],
      ),
    );
  }
}

/// ─── Карточка «Найти по номеру телефона» ────────────────────────
/// Вместо пересылки ЧАРО-ID: вводите номер — получаете человека.
class _FindByPhoneCard extends StatefulWidget {
  final ValueChanged<PhoneUser> onFound;
  const _FindByPhoneCard({required this.onFound});

  @override
  State<_FindByPhoneCard> createState() => _FindByPhoneCardState();
}

class _FindByPhoneCardState extends State<_FindByPhoneCard> {
  final _phoneController = TextEditingController();
  bool _searching = false;
  List<PhoneUser> _results = const [];
  String? _error;

  Future<void> _search() async {
    final phone = _phoneController.text.trim();
    if (phone.replaceAll(RegExp(r'\D'), '').length < 10) {
      setState(() => _error = 'Введите номер (минимум 10 цифр)');
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
      _results = const [];
    });
    try {
      final users = await GetIt.I<CharoRepository>().findByPhone(phone);
      setState(() {
        _searching = false;
        _results = users;
        if (users.isEmpty) _error = 'По этому номеру в ЧАРО пока никого нет — пригласите!';
      });
    } catch (e) {
      setState(() {
        _searching = false;
        _error = 'Поиск недоступен: войдите по номеру телефона (не в автономном режиме)';
      });
    }
  }

  @override
  void dispose() {
    _phoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: context.colors.primary.withOpacity(0.08),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.dialpad, color: context.colors.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Найти по номеру телефона',
                      style: context.typography.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Не нужно пересылать ЧАРО-ID: введите номер — человек найдётся',
              style: context.typography.bodySmall?.copyWith(
                color: context.colors.onSurface.withOpacity(0.6),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      hintText: '+7 999 123-45-67',
                      isDense: true,
                    ),
                    onSubmitted: (_) => _search(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _searching ? null : _search,
                  child: _searching
                      ? const SizedBox(
                          width: 16, height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Найти'),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: context.typography.bodySmall?.copyWith(
                color: context.colors.error,
              )),
            ],
            for (final u in _results.take(3))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: CircleAvatar(
                  backgroundColor: context.colors.primary.withOpacity(0.12),
                  child: Icon(Icons.person, color: context.colors.primary, size: 20),
                ),
                title: Text(u.displayName),
                subtitle: Text(
                  u.nostrNpub != null ? 'В ЧАРО · интернет-связь доступна' : 'В ЧАРО',
                  style: context.typography.bodySmall,
                ),
                trailing: FilledButton.tonal(
                  onPressed: () => widget.onFound(u),
                  child: const Text('Написать'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// ─── Запись телефонной книги ─────────────────────────────────────
/// «в ЧАРО» → написать (через интернет, если опубликован ЧАРО-ID),
/// иначе — «Пригласить».
class _PhoneBookTile extends StatelessWidget {
  final PhoneBookEntry entry;
  final VoidCallback onTap;

  const _PhoneBookTile({required this.entry, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final inCharo = entry.charoUser != null;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: CircleAvatar(
        backgroundColor: inCharo
            ? context.success.withOpacity(0.15)
            : context.colors.onSurface.withOpacity(0.08),
        child: Icon(
          inCharo ? Icons.person : Icons.person_outline,
          color: inCharo ? context.success : context.colors.onSurface.withOpacity(0.4),
          size: 20,
        ),
      ),
      title: Text(entry.name),
      subtitle: Text(entry.phone, style: context.typography.bodySmall),
      trailing: inCharo
          ? FilledButton.tonal(
              onPressed: onTap,
              child: const Text('Написать'),
            )
          : OutlinedButton(
              onPressed: () {
                Share.share(
                  'Пишите мне в ЧАРО — мессенджере, который работает даже без '
                  'сервера: https://gamadril34rus.github.io/Karo-messenger/',
                  subject: 'ЧАРО — мессенджер',
                );
              },
              child: const Text('Пригласить'),
            ),
      onTap: inCharo ? onTap : null,
    );
  }
}

class _ContactTile extends StatelessWidget {
  final ContactItem contact;
  const _ContactTile({required this.contact});

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: ValueKey(contact.userId),
      direction: DismissDirection.endToStart,
      confirmDismiss: (direction) => _confirmDelete(context),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Theme.of(context).colorScheme.error,
        child: const Icon(Icons.person_remove, color: Colors.white),
      ),
      child: CharoAccessibility.contactItem(
        displayName: contact.displayName,
        username: contact.username,
        isOnline: contact.isOnline,
        isBlocked: false,
        child: CharoTile(
          icon: Icons.person,
          iconColor: contact.isOnline ? context.success : context.colors.onSurface.withOpacity(0.5),
          title: contact.displayName,
          subtitle: '@${contact.username}',
          onTap: () {
          HapticService.instance.light();
          _showContactSheet(context, contact);
        },
        onLongPress: () => _showContactSheet(context, contact),
      ),
      ),
    );
  }

  Future<bool?> _confirmDelete(BuildContext context) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить контакт'),
        content: Text('Удалить ${contact.displayName} из списка контактов?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.colors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
  }

  void _showContactSheet(BuildContext context, ContactItem contact) {
    HapticService.instance.medium();
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 16),
            CharoAvatar(
              radius: 36,
              imageUrl: contact.avatarUrl,
              fallbackText: contact.displayName,
              isOnline: contact.isOnline,
              showRing: contact.isOnline,
            ),
            const SizedBox(height: 12),
            Text(contact.displayName, style: context.typography.titleLarge),
            Text('@${contact.username}', style: context.typography.bodyMedium?.copyWith(
              color: context.colors.onSurface.withOpacity(0.5),
            )),
            const SizedBox(height: 20),
            CharoSection(
              title: 'Действия',
              children: [
                CharoTile(icon: Icons.chat, title: 'Написать', onTap: () {
                  HapticService.instance.light();
                  Navigator.pop(ctx);
                  context.go('/chat/${contact.userId}');
                }),
                CharoTile(icon: Icons.call, title: 'Позвонить', onTap: () {
                  HapticService.instance.light();
                  Navigator.pop(ctx);
                  context.go('/call/${contact.userId}', extra: {
                    'recipientName': contact.displayName,
                    'recipientAvatarUrl': contact.avatarUrl ?? '',
                    'isVideo': false,
                    'isOutgoing': true,
                  });
                }),
                CharoTile(icon: Icons.videocam, title: 'Видеозвонок', onTap: () {
                  HapticService.instance.light();
                  Navigator.pop(ctx);
                  context.go('/call/${contact.userId}', extra: {
                    'recipientName': contact.displayName,
                    'recipientAvatarUrl': contact.avatarUrl ?? '',
                    'isVideo': true,
                    'isOutgoing': true,
                  });
                }),
                CharoTile(icon: Icons.block, title: 'Заблокировать', isDestructive: true, onTap: () {
                  HapticService.instance.light();
                  Navigator.pop(ctx);
                  _confirmBlock(context);
                }),
                CharoTile(icon: Icons.person_remove, title: 'Удалить контакт', isDestructive: true, onTap: () {
                  HapticService.instance.light();
                  Navigator.pop(ctx);
                  context.read<ContactsBloc>().add(ContactDeleted(userId: contact.userId));
                }),
              ],
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  void _confirmBlock(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Заблокировать'),
        content: Text('Заблокировать ${contact.displayName}? Пользователь не сможет отправлять вам сообщения.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.colors.error),
            onPressed: () {
              Navigator.pop(ctx);
              context.read<ContactsBloc>().add(ContactDeleted(userId: contact.userId));
            },
            child: const Text('Заблокировать'),
          ),
        ],
      ),
    );
  }
}
