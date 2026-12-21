// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/domain/charo_repository.dart';
import '../../../../core/nostr/nostr_service.dart';
import '../../../../core/services/autonomous_service.dart';
import '../../../../core/storage/local_db.dart' as db;
import '../../../../core/theme/app_theme.dart';

/// Интернет-связь без сервера: переписка через публичные Nostr-релеи
/// с любым городом/страной. Адрес собеседника — ЧАРО-ID (npub1…),
/// обменяться им можно QR-кодом.
class InternetChatScreen extends StatefulWidget {
  const InternetChatScreen({super.key});

  @override
  State<InternetChatScreen> createState() => _InternetChatScreenState();
}

class _InternetChatScreenState extends State<InternetChatScreen> {
  bool _starting = false;
  final _npubController = TextEditingController();
  final _nameController = TextEditingController();
  Timer? _statusTimer;

  /// QR-сканер поддерживается на Android, iOS и в вебе; на Windows/Linux
  /// камеры нет — кнопку сканирования не показываем.
  static bool get _canScan =>
      kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.windows &&
          defaultTargetPlatform != TargetPlatform.linux &&
          defaultTargetPlatform != TargetPlatform.macOS);

  @override
  void initState() {
    super.initState();
    _start();
    // Периодически обновляем индикатор релеев
    _statusTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _start() async {
    if (NostrService.instance.isReady) return;
    setState(() => _starting = true);
    try {
      await NostrService.instance.start();
    } catch (_) {}
    if (mounted) setState(() => _starting = false);
    _publishNpubIfLoggedIn();
  }

  /// Опубликовать свой ЧАРО-ID на своём сервере ЧАРО (если выполнен вход):
  /// тогда друзья найдут вас по номеру телефона, и не нужно пересылать
  /// ЧАРО-ID вручную. Не в автономном режиме и без аккаунта — тихо
  /// пропускаем, это необязательное удобство.
  Future<void> _publishNpubIfLoggedIn() async {
    final npub = NostrService.instance.myNpub;
    if (npub.isEmpty) return;
    if (await AutonomousService.isActive()) return;
    try {
      await GetIt.I<CharoRepository>().publishNostrNpub(npub);
    } catch (_) {
      // нет входа / нет сервера — не страшно, QR и ручной обмен работают
    }
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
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

  /// Показать мой ЧАРО-ID как QR-код.
  void _showQr() {
    final npub = NostrService.instance.myNpub;
    if (npub.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Мой ЧАРО-ID', style: context.typography.titleMedium),
              const SizedBox(height: 16),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: QrImageView(
                  data: npub,
                  version: QrVersions.auto,
                  size: 260,
                  gapless: true,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Другу достаточно отсканировать этот код — ЧАРО-ID добавится автоматически.',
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

  /// Открыть QR-сканер и подставить отсканированный ЧАРО-ID.
  Future<void> _scanQr() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const _QrScannerPage(),
      ),
    );
    if (result != null && result.startsWith('npub1') && result.length >= 40) {
      _npubController.text = result;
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
    final connected = NostrService.instance.connectedRelays;
    final total = NostrService.instance.totalRelays;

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
                      Expanded(child: Text('Мой ЧАРО-ID',
                          style: context.typography.titleMedium)),
                      // Индикатор релеев
                      Icon(
                        connected > 0 ? Icons.cloud_done : Icons.cloud_off,
                        size: 16,
                        color: connected > 0 ? Colors.green : Colors.orange,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        connected > 0 ? 'релеи $connected/$total' : 'подключение…',
                        style: context.typography.bodySmall,
                      ),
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
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: npub.isEmpty ? null : _showQr,
                        icon: const Icon(Icons.qr_code_2, size: 18),
                        label: const Text('QR-код'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: npub.isEmpty ? null : _copyId,
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('Копировать'),
                      ),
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
            decoration: InputDecoration(
              hintText: 'ЧАРО-ID собеседника (npub1…)',
              prefixIcon: const Icon(Icons.alternate_email),
              suffixIcon: _canScan
                  ? IconButton(
                      icon: const Icon(Icons.qr_code_scanner),
                      tooltip: 'Сканировать QR собеседника',
                      onPressed: _scanQr,
                    )
                  : null,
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

/// Полноэкранный QR-сканер: возвращает строку с распознанным кодом.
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
      appBar: AppBar(title: const Text('Сканировать ЧАРО-ID')),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: (capture) {
              if (_done) return;
              for (final barcode in capture.barcodes) {
                final value = barcode.rawValue;
                if (value != null && value.isNotEmpty) {
                  _done = true;
                  // ЧАРО-ID может быть передан как «…npub1…» в тексте —
                  // вычленяем сам npub
                  final match = RegExp(r'npub1[023456789acdefghjklmnpqrstuvwxyz]{20,}').firstMatch(value);
                  Navigator.of(context).pop(match?.group(0) ?? value);
                  return;
                }
              }
            },
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
