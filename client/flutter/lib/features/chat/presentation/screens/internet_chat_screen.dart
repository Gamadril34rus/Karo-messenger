// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/nostr/nostr_service.dart';
import '../../../../core/storage/local_db.dart' as db;
import '../../../../core/theme/app_theme.dart';

/// Интернет-связь без сервера: переписка через публичные Nostr-релеи
/// с любым городом/страной. Адрес собеседника — ЧАРО-ID (npub1…).
class InternetChatScreen extends StatefulWidget {
  const InternetChatScreen({super.key});

  @override
  State<InternetChatScreen> createState() => _InternetChatScreenState();
}

class _InternetChatScreenState extends State<InternetChatScreen> {
  bool _starting = false;
  final _npubController = TextEditingController();
  final _nameController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (NostrService.instance.isReady) return;
    setState(() => _starting = true);
    try {
      await NostrService.instance.start();
    } catch (_) {}
    if (mounted) setState(() => _starting = false);
  }

  @override
  void dispose() {
    _npubController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _copyId() async {
    await Clipboard.setData(
        ClipboardData(text: NostrService.instance.myNpub));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ЧАРО-ID скопирован')),
      );
    }
  }

  Future<void> _shareId() async {
    await Clipboard.setData(
        ClipboardData(text:
            'Мой ЧАРО-ID (мессенджер ЧАРО): ${NostrService.instance.myNpub}'));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('ЧАРО-ID со пояснением скопирован — отправьте другу')),
      );
    }
  }

  /// Добавить контакт по ЧАРО-ID и открыть чат с ним.
  Future<void> _addContact() async {
    final npub = _npubController.text.trim();
    final name = _nameController.text.trim();
    if (!npub.startsWith('npub1') || npub.length < 40) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Введите ЧАРО-ID собеседника (npub1…)')),
      );
      return;
    }
    final chatId = 'nostr:$npub';
    try {
      final localDb = db.AppDatabase();
      await localDb.insertChat(db.LocalChatsCompanion.insert(
        id: chatId,
        type: const Value('private'),
        title: Value(name.isEmpty ? npub.substring(0, 12) : name),
        updatedAt: DateTime.now(),
        createdAt: DateTime.now(),
      ));
    } catch (_) {}
    if (!mounted) return;
    _npubController.clear();
    _nameController.clear();
    context.push('/chat/$chatId');
  }

  @override
  Widget build(BuildContext context) {
    final npub = NostrService.instance.myNpub;

    return Scaffold(
      appBar: AppBar(title: const Text('Интернет-связь')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Мой ЧАРО-ID
          Card(
            elevation: 0,
            color: context.colors.primary.withOpacity(0.08),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.public, color: context.colors.primary, size: 20),
                      const SizedBox(width: 8),
                      Text('Мой ЧАРО-ID',
                          style: context.typography.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _starting
                        ? 'Генерация ключей и подключение…'
                        : (npub.isEmpty ? 'Нажмите, чтобы подключиться' : npub),
                    style: context.typography.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: npub.isEmpty ? null : _copyId,
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('Копировать'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonalIcon(
                        onPressed: npub.isEmpty ? null : _shareId,
                        icon: const Icon(Icons.ios_share, size: 18),
                        label: const Text('Поделиться'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Отправьте ЧАРО-ID собеседнику любым способом — по нему '
                    'вам смогут написать через интернет, без сервера.',
                    style: context.typography.bodySmall?.copyWith(
                      color: context.colors.onSurface.withOpacity(0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Добавить контакт
          Text('Добавить собеседника', style: context.typography.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _npubController,
            decoration: const InputDecoration(
              hintText: 'ЧАРО-ID собеседника (npub1…)',
              prefixIcon: Icon(Icons.alternate_email),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(
              hintText: 'Имя собеседника (необязательно)',
              prefixIcon: Icon(Icons.person_outline),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _addContact,
            icon: const Icon(Icons.person_add),
            label: const Text('Добавить и открыть чат'),
          ),
          const SizedBox(height: 20),

          // Существующие интернет-чаты
          Text('Интернет-чаты', style: context.typography.titleMedium),
          const SizedBox(height: 8),
          FutureBuilder<List<db.LocalChat>>(
            future: db.AppDatabase().getAllChats(),
            builder: (context, snapshot) {
              final chats = (snapshot.data ?? const [])
                  .where((c) => c.id.startsWith('nostr:'))
                  .toList();
              if (chats.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      'Пока никого. Добавьте собеседника\nпо его ЧАРО-ID — и переписывайтесь\nчерез интернет из любого города.',
                      textAlign: TextAlign.center,
                      style: context.typography.bodyMedium?.copyWith(
                        color: context.colors.onSurface.withOpacity(0.6),
                      ),
                    ),
                  ),
                );
              }
              return Column(
                children: [
                  for (final chat in chats)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor:
                            context.colors.primary.withOpacity(0.12),
                        child: Icon(Icons.public,
                            color: context.colors.primary, size: 20),
                      ),
                      title: Text(chat.title ?? 'Собеседник'),
                      subtitle: Text('Через интернет · Nostr',
                          style: context.typography.bodySmall),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () => context.push('/chat/${chat.id}'),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
