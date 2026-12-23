// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/accessibility/charo_accessibility.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../../shared/widgets/charo_empty_state.dart';
import '../../../../shared/widgets/charo_widgets.dart';
import '../../../../i18n/localizations_delegate.dart';
import '../bloc/contacts_bloc.dart';
import '../../data/contact_item.dart';

/// Экран контактов — список, поиск, добавление, удаление, синхронизация
class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  @override
  void initState() {
    super.initState();
    context.read<ContactsBloc>().add(ContactsLoadRequested());
    _maybeRequestContactsAccess();
  }

  /// Запрос доступа к контактам устройства (один раз, с пояснением).
  /// После выдачи — контакты с номерами импортируются локально.
  Future<void> _maybeRequestContactsAccess() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('contacts_permission_asked') ?? false) return;
      await prefs.setBool('contacts_permission_asked', true);

      if (!mounted) return;
      final l10n = CharoLocalizations.of(context);
      final granted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n['contacts_permission_title']),
          content: Text(l10n['contacts_permission_rationale']),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n['not_now']),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n['grant_access']),
            ),
          ],
        ),
      );
      if (granted != true) return;

      // Системный диалог разрешения
      final status = await Permission.contacts.request();
      if (status != PermissionStatus.granted) return;
      await _importDeviceContacts();
    } catch (_) {
      // Отказ/недоступность — не мешаем работе экрана
    }
  }

  Future<void> _importDeviceContacts() async {
    try {
      final contacts = await FlutterContacts.getContacts(withProperties: true);
      final entries = <DeviceContactEntry>[];
      for (final c in contacts) {
        final phone = c.phones.isNotEmpty ? c.phones.first.number : '';
        if (phone.trim().isEmpty) continue;
        entries.add(
          DeviceContactEntry(
            displayName: c.displayName.isNotEmpty ? c.displayName : phone,
            phone: phone,
          ),
        );
      }
      if (entries.isNotEmpty && mounted) {
        context.read<ContactsBloc>().add(
          ContactsDeviceImported(entries: entries),
        );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(CharoLocalizations.of(context)['contacts']),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () => HapticService.instance.light(),
          ),
          IconButton(
            icon: const Icon(Icons.person_add),
            onPressed: _showAddContact,
          ),
          PopupMenuButton(
            itemBuilder: (ctx) => [
              const PopupMenuItem(
                value: 'sync',
                child: Text('Синхронизировать'),
              ),
              const PopupMenuItem(
                value: 'invite',
                child: Text('Пригласить друга'),
              ),
              const PopupMenuItem(value: 'qr', child: Text('QR-код')),
            ],
            onSelected: (v) {
              HapticService.instance.light();
              if (v == 'sync') _importDeviceContacts();
              if (v == 'qr') _showQrCode();
            },
          ),
        ],
      ),
      body: BlocBuilder<ContactsBloc, ContactsState>(
        builder: (context, state) {
          if (state is ContactsLoading)
            return const Center(child: CircularProgressIndicator());
          if (state is ContactsError)
            return Center(
              child: CharoCard(
                gradientColors: [
                  context.colors.error.withOpacity(0.08),
                  context.colors.outlineVariant,
                ],
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 48,
                      color: context.colors.error,
                    ),
                    const SizedBox(height: 16),
                    Text(state.message, style: context.typography.bodyLarge),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () {
                        HapticService.instance.light();
                        context.read<ContactsBloc>().add(
                          ContactsLoadRequested(),
                        );
                      },
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              ),
            );
          final contacts = state is ContactsLoaded
              ? state.contacts
              : <ContactItem>[];
          if (contacts.isEmpty)
            return CharoEmptyState(
              emoji: '👥',
              title: CharoLocalizations.of(context)['contacts'],
              subtitle: CharoLocalizations.of(
                context,
              )['contacts_permission_rationale'],
              actionLabel: CharoLocalizations.of(context)['grant_access'],
              onAction: () {
                HapticService.instance.medium();
                _importDeviceContacts();
              },
            );
          final online = contacts.where((c) => c.isOnline).toList();
          final offline = contacts.where((c) => !c.isOnline).toList();
          return ListView(
            children: [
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

  void _showAddContact() {
    final controller = TextEditingController();
    HapticService.instance.light();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(CharoLocalizations.of(context)['add_contact']),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: 'Имя пользователя или телефон',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              context.read<ContactsBloc>().add(
                ContactAdded(identifier: controller.text.trim()),
              );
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
            Text(
              'Покажите этот код другу',
              style: context.typography.bodyMedium,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Закрыть'),
          ),
        ],
      ),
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
          iconColor: contact.isOnline
              ? context.success
              : context.colors.onSurface.withOpacity(0.5),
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
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.error,
            ),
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
            Text(
              '@${contact.username}',
              style: context.typography.bodyMedium?.copyWith(
                color: context.colors.onSurface.withOpacity(0.5),
              ),
            ),
            const SizedBox(height: 20),
            CharoSection(
              title: 'Действия',
              children: [
                CharoTile(
                  icon: Icons.chat,
                  title: 'Написать',
                  onTap: () {
                    HapticService.instance.light();
                    Navigator.pop(ctx);
                    context.go('/chat/${contact.userId}');
                  },
                ),
                CharoTile(
                  icon: Icons.call,
                  title: 'Позвонить',
                  onTap: () {
                    HapticService.instance.light();
                    Navigator.pop(ctx);
                    context.go(
                      '/call/${contact.userId}',
                      extra: {
                        'recipientName': contact.displayName,
                        'recipientAvatarUrl': contact.avatarUrl ?? '',
                        'isVideo': false,
                        'isOutgoing': true,
                      },
                    );
                  },
                ),
                CharoTile(
                  icon: Icons.videocam,
                  title: 'Видеозвонок',
                  onTap: () {
                    HapticService.instance.light();
                    Navigator.pop(ctx);
                    context.go(
                      '/call/${contact.userId}',
                      extra: {
                        'recipientName': contact.displayName,
                        'recipientAvatarUrl': contact.avatarUrl ?? '',
                        'isVideo': true,
                        'isOutgoing': true,
                      },
                    );
                  },
                ),
                CharoTile(
                  icon: Icons.block,
                  title: 'Заблокировать',
                  isDestructive: true,
                  onTap: () {
                    HapticService.instance.light();
                    Navigator.pop(ctx);
                    _confirmBlock(context);
                  },
                ),
                CharoTile(
                  icon: Icons.person_remove,
                  title: 'Удалить контакт',
                  isDestructive: true,
                  onTap: () {
                    HapticService.instance.light();
                    Navigator.pop(ctx);
                    context.read<ContactsBloc>().add(
                      ContactDeleted(userId: contact.userId),
                    );
                  },
                ),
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
        content: Text(
          'Заблокировать ${contact.displayName}? Пользователь не сможет отправлять вам сообщения.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.error,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              context.read<ContactsBloc>().add(
                ContactDeleted(userId: contact.userId),
              );
            },
            child: const Text('Заблокировать'),
          ),
        ],
      ),
    );
  }
}
