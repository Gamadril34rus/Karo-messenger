// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/nostr/nostr_service.dart';
import '../../../../core/storage/local_db.dart' as db;
import '../../../../core/theme/app_theme.dart';
import '../../../../core/accessibility/charo_accessibility.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../../shared/widgets/charo_empty_state.dart';
import '../../data/contact_item.dart';
import '../bloc/contacts_bloc.dart';

/// Экран контактов как в привычных мессенджерах: телефонная книга
/// устройства с секциями «Контакты в ЧАРО» (можно сразу написать) и
/// «Пригласить в ЧАРО». Совпадения ищутся по номеру через каталог
/// на Nostr-релеях — вручную никому ничего пересылать не нужно.
class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  bool _searchMode = false;
  String _query = '';
  final _searchController = TextEditingController();

  /// QR-сканер поддерживается на Android, iOS и в вебе; на
  /// Windows/Linux камеры нет — кнопку сканирования не показываем.
  static bool get _canScan =>
      kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.windows &&
          defaultTargetPlatform != TargetPlatform.linux &&
          defaultTargetPlatform != TargetPlatform.macOS);

  @override
  void initState() {
    super.initState();
    if (!NostrService.instance.isReady) {
      NostrService.instance.start().catchError((_) {});
    }
    context.read<ContactsBloc>().add(ContactsLoadRequested());
    context.read<ContactsBloc>().add(PhoneBookRequested());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(String name, [String? phone]) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (name.toLowerCase().contains(q)) return true;
    final digits = (phone ?? '').replaceAll(RegExp(r'\D'), '');
    return digits.contains(q.replaceAll(RegExp(r'\D'), '')) &&
        digits.isNotEmpty;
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
          IconButton(
            icon: const Icon(Icons.qr_code_2),
            tooltip: 'Мой QR-код',
            onPressed: _showMyQr,
          ),
          PopupMenuButton(
            itemBuilder: (ctx) => [
              const PopupMenuItem(value: 'refresh', child: Text('Обновить')),
              const PopupMenuItem(
                value: 'add_id',
                child: Text('Добавить по ЧАРО-ID'),
              ),
              const PopupMenuItem(
                value: 'invite',
                child: Text('Пригласить друга'),
              ),
            ],
            onSelected: (v) {
              HapticService.instance.light();
              if (v == 'refresh') {
                context.read<ContactsBloc>().add(ContactsLoadRequested());
                context.read<ContactsBloc>().add(PhoneBookRequested());
              }
              if (v == 'add_id') _showAddById();
              if (v == 'invite') _inviteFriend();
            },
          ),
        ],
      ),
      body: BlocBuilder<ContactsBloc, ContactsState>(
        builder: (context, state) {
          if (state is ContactsLoading)
            return const Center(child: CircularProgressIndicator());
          final loaded = state is ContactsLoaded ? state : null;
          final contacts = loaded?.contacts ?? <ContactItem>[];
          final phoneBook = loaded?.phoneBook ?? <PhoneBookEntry>[];

          // «В ЧАРО»: совпадения из телефонной книги + добавленные вручную
          final bookInCharo = phoneBook.where(
            (e) => e.charoUser != null && _matches(e.name, e.phone),
          );
          final added = contacts.where((c) => _matches(c.displayName));
          final inCharoNames = bookInCharo
              .map((e) => _normalize(e.phone))
              .toSet();
          final manualInCharo = added.where(
            (c) => !inCharoNames.contains(_normalize(_npubPhone(c))),
          ); // вручную добавленные не из книги
          final toInvite = phoneBook.where(
            (e) => e.charoUser == null && _matches(e.name, e.phone),
          );

          if ((bookInCharo.isEmpty && added.isEmpty && toInvite.isEmpty) &&
              (loaded?.phoneBookError == null || phoneBook.isEmpty)) {
            return CharoEmptyState(
              emoji: '👥',
              title: 'Контактов пока нет',
              subtitle:
                  '${loaded?.phoneBookError ?? 'Откройте этот экран в приложении на телефоне — здесь появятся контакты из вашей адресной книги'}',
            );
          }

          return Column(
            children: [
              if (loaded?.phoneBookLookupInProgress ?? false)
                const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: ListView(
                  children: [
                    if (loaded?.phoneBookError != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Text(
                          loaded!.phoneBookError!,
                          style: context.typography.bodySmall?.copyWith(
                            color: context.colors.onSurface.withOpacity(0.6),
                          ),
                        ),
                      ),
                    if (loaded?.phoneBookLookupInProgress ?? false)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(
                          'Проверяем, кто из книги уже в ЧАРО…',
                          style: context.typography.bodySmall?.copyWith(
                            color: context.colors.primary,
                          ),
                        ),
                      ),

                    // ── Контакты в ЧАРО ─────────────────────────────
                    if (bookInCharo.isNotEmpty || manualInCharo.isNotEmpty) ...[
                      _SectionHeader(
                        'Контакты в ЧАРО',
                        '${bookInCharo.length + manualInCharo.length}',
                      ),
                      for (final e in bookInCharo)
                        _InCharoTile(
                          name: e.name,
                          subtitle: e.phone,
                          avatarText: e.name,
                          onTap: () => _openChatWith(e.charoUser!),
                        ),
                      for (final c in manualInCharo)
                        _InCharoTile(
                          name: c.displayName,
                          subtitle:
                              'ЧАРО-ID · ${c.userId.replaceFirst('nostr:', '').substring(0, 14)}…',
                          avatarText: c.displayName,
                          onTap: () => _openChatByNpub(
                            c.userId.replaceFirst('nostr:', ''),
                            c.displayName,
                          ),
                        ),
                    ],

                    // ── Пригласить в ЧАРО ───────────────────────────
                    if (toInvite.isNotEmpty) ...[
                      _SectionHeader('Пригласить в ЧАРО', '${toInvite.length}'),
                      for (final e in toInvite.take(300))
                        _InviteTile(
                          name: e.name,
                          phone: e.phone,
                          onInvite: () => _inviteContact(e),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // У вручную добавленных нет телефона — уникализируем ключ сортировки
  String _npubPhone(ContactItem c) => c.userId;

  String _normalize(String s) => s.replaceAll(RegExp(r'\D'), '');

  // ─── Открыть чат с пользователем из каталога ─────────────────────
  Future<void> _openChatWith(PhoneUser user) async {
    final npub = user.nostrNpub;
    if (npub != null && npub.startsWith('npub1') && npub.length >= 40) {
      await _openChatByNpub(npub, user.displayName);
    }
  }

  Future<void> _openChatByNpub(String npub, String name) async {
    HapticService.instance.light();
    final chatId = 'nostr:$npub';
    try {
      final localDb = db.AppDatabase();
      await localDb.insertChat(
        db.LocalChatsCompanion.insert(
          id: chatId,
          type: const Value('private'),
          title: Value(name.isEmpty ? npub.substring(0, 12) : name),
          updatedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      );
    } catch (_) {}
    if (mounted) context.push('/chat/$chatId');
  }

  // ─── Приглашения ──────────────────────────────────────────────────
  void _inviteContact(PhoneBookEntry e) {
    HapticService.instance.light();
    Share.share(
      'Привет! Я в ЧАРО — мессенджере, который работает без сервера. '
      'Установи его и напиши мне: https://gamadril34rus.github.io/Karo-messenger/',
      subject: 'Приглашение в ЧАРО',
    );
  }

  void _inviteFriend() =>
      _inviteContact(const PhoneBookEntry(name: '', phone: ''));

  // ─── Мой QR ───────────────────────────────────────────────────────
  void _showMyQr() {
    HapticService.instance.light();
    final npub = NostrService.instance.myNpub;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Мой QR-код', style: context.typography.titleMedium),
              const SizedBox(height: 16),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: npub.isEmpty
                    ? const SizedBox(
                        width: 200,
                        height: 200,
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : QrImageView(
                        data: npub,
                        version: QrVersions.auto,
                        size: 220,
                        gapless: true,
                      ),
              ),
              const SizedBox(height: 16),
              Text(
                'Другу достаточно отсканировать этот код — чат откроется сразу.',
                textAlign: TextAlign.center,
                style: context.typography.bodySmall?.copyWith(
                  color: context.colors.onSurface.withOpacity(0.6),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Закрыть'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Добавить по ЧАРО-ID (вторично) ────────────────────────────────
  void _showAddById() {
    HapticService.instance.light();
    final npubController = TextEditingController();
    final nameController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Добавить по ЧАРО-ID'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: npubController,
              decoration: const InputDecoration(
                hintText: 'npub1…',
                prefixIcon: Icon(Icons.alternate_email),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                hintText: 'Имя (необязательно)',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
            if (_canScan)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    icon: const Icon(Icons.qr_code_scanner, size: 18),
                    label: const Text('Сканировать QR'),
                    onPressed: () async {
                      final result = await Navigator.of(ctx).push<String>(
                        MaterialPageRoute(
                          builder: (_) => const _QrScannerPage(),
                        ),
                      );
                      if (result != null) {
                        npubController.text = result;
                      }
                    },
                  ),
                ),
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
              Navigator.pop(ctx);
              context.read<ContactsBloc>().add(
                ContactAdded(
                  identifier: npubController.text.trim(),
                  name: nameController.text.trim(),
                ),
              );
            },
            child: const Text('Добавить'),
          ),
        ],
      ),
    );
  }
}

// ─── Виджеты списка ─────────────────────────────────────────────────

/// Серый заголовок секции, как в списке контактов мессенджеров.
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
          Expanded(
            child: Text(
              title,
              style: context.typography.labelLarge?.copyWith(
                color: context.colors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            count,
            style: context.typography.labelMedium?.copyWith(
              color: context.colors.onSurface.withOpacity(0.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Цветной аватар с инициалом — как у контактов в мессенджерах.
class _InitialAvatar extends StatelessWidget {
  final String text;
  final bool inCharo;
  const _InitialAvatar(this.text, {required this.inCharo});

  static const _palette = [
    Color(0xFF10B981),
    Color(0xFF3B82F6),
    Color(0xFF8B5CF6),
    Color(0xFFEC4899),
    Color(0xFFF59E0B),
    Color(0xFF06B6D4),
  ];

  @override
  Widget build(BuildContext context) {
    final letter = text.trim().isEmpty
        ? '?'
        : text.trim().substring(0, 1).toUpperCase();
    final color = _palette[text.hashCode.abs() % _palette.length];
    return CircleAvatar(
      radius: 24,
      backgroundColor: inCharo
          ? color
          : context.colors.onSurface.withOpacity(0.14),
      child: inCharo
          ? Text(
              letter,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            )
          : Icon(
              Icons.person_outline,
              size: 24,
              color: context.colors.onSurface.withOpacity(0.45),
            ),
    );
  }
}

/// Контакт, который уже в ЧАРО: цветной аватар, имя, номер; тап — чат.
class _InCharoTile extends StatelessWidget {
  final String name;
  final String subtitle;
  final String avatarText;
  final VoidCallback onTap;

  const _InCharoTile({
    required this.name,
    required this.subtitle,
    required this.avatarText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return CharoAccessibility.contactItem(
      displayName: name,
      username: subtitle,
      isOnline: true,
      isBlocked: false,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        leading: _InitialAvatar(avatarText, inCharo: true),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.typography.bodySmall,
        ),
        trailing: Icon(
          Icons.chevron_right,
          size: 22,
          color: context.colors.onSurface.withOpacity(0.35),
        ),
        onTap: onTap,
      ),
    );
  }
}

/// Контакт без ЧАРО: серый аватар, имя, телефон и «Пригласить».
class _InviteTile extends StatelessWidget {
  final String name;
  final String phone;
  final VoidCallback onInvite;

  const _InviteTile({
    required this.name,
    required this.phone,
    required this.onInvite,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: _InitialAvatar(name, inCharo: false),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        phone,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.typography.bodySmall,
      ),
      trailing: TextButton(
        onPressed: onInvite,
        style: TextButton.styleFrom(
          foregroundColor: context.success,
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        child: const Text(
          'Пригласить',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// Полноэкранный QR-сканер: возвращает распознанный ЧАРО-ID.
class _QrScannerPage extends StatefulWidget {
  const _QrScannerPage();

  @override
  State<_QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<_QrScannerPage> {
  final MobileScannerController _controller = MobileScannerController();
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Сканировать QR')),
      body: MobileScanner(
        controller: _controller,
        onDetect: (capture) {
          if (_done) return;
          for (final barcode in capture.barcodes) {
            final value = barcode.rawValue;
            if (value != null && value.isNotEmpty) {
              _done = true;
              final match = RegExp(
                r'npub1[023456789acdefghjklmnpqrstuvwxyz]{20,}',
              ).firstMatch(value);
              Navigator.of(context).pop(match?.group(0) ?? value);
              return;
            }
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
