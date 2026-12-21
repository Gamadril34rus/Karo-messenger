// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/network/lan_direct.dart';
import '../../../../core/storage/local_db.dart' as db;
import '../../../../core/storage/secure_storage.dart';
import '../../../../core/theme/app_theme.dart';

/// Люди рядом — прямой режим ЧАРО: устройства в той же Wi-Fi сети.
/// Поиск без сервера (UDP broadcast), сообщения идут напрямую (TCP).
class NearbyPeersScreen extends StatefulWidget {
  const NearbyPeersScreen({super.key});

  @override
  State<NearbyPeersScreen> createState() => _NearbyPeersScreenState();
}

class _NearbyPeersScreenState extends State<NearbyPeersScreen> {
  List<LanPeer> _peers = [];
  bool _starting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _startTransport();
  }

  Future<void> _startTransport() async {
    if (LanDirectTransport.instance.isRunning) return;
    setState(() => _starting = true);
    try {
      final userId =
          (await SecureStorageHelper().getUserId()) ?? 'local-user';
      await LanDirectTransport.instance.start(
        userId: userId,
        displayName: 'ЧАРО-пользователь',
      );
      if (mounted) setState(() => _starting = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _starting = false;
          _error = 'Прямой режим недоступен на этой платформе';
        });
      }
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  /// Создать (при необходимости) локальный чат для устройства и открыть его.
  Future<void> _openChat(LanPeer peer) async {
    final chatId = 'lan:${peer.id}';
    try {
      final localDb = db.AppDatabase();
      final chats = await localDb.getAllChats();
      final exists = chats.any((c) => c.id == chatId);
      if (!exists) {
        await localDb.insertChat(db.LocalChatsCompanion.insert(
          id: chatId,
          type: const Value('private'),
          title: Value(peer.name),
          updatedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ));
      } else {
        await localDb.insertChat(db.LocalChatsCompanion.insert(
          id: chatId,
          title: Value(peer.name),
          updatedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ));
      }
    } catch (_) {
      // Даже если кэш не записался — чат откроется с именем-заглушкой
    }
    if (mounted) context.push('/chat/$chatId');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Люди рядом')),
      body: StreamBuilder<List<LanPeer>>(
        stream: LanDirectTransport.instance.peers,
        initialData: const [],
        builder: (context, snapshot) {
          _peers = snapshot.data ?? _peers;
          if (_error != null) {
            return _InfoCard(
              icon: Icons.wifi_off,
              title: 'Прямой режим недоступен',
              subtitle: _error!,
            );
          }
          if (_starting ||
              (!LanDirectTransport.instance.isRunning && _peers.isEmpty)) {
            return const _InfoCard(
              icon: Icons.wifi_tethering,
              title: 'Поиск устройств…',
              subtitle:
                  'Убедитесь, что вы и собеседник в одной Wi-Fi сети.\n'
                  'Обмен идёт напрямую, без сервера.',
            );
          }
          if (_peers.isEmpty) {
            return const _InfoCard(
              icon: Icons.wifi_find,
              title: 'Пока никого',
              subtitle:
                  'Откройте этот экран на другом устройстве в той же сети — '
                  'оно появится здесь автоматически.',
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: _peers.length,
            itemBuilder: (context, i) {
              final peer = _peers[i];
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: context.colors.primary.withOpacity(0.12),
                  child: Text(
                    peer.name.isEmpty ? '?' : peer.name.substring(0, 1),
                    style: TextStyle(
                      color: context.colors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                title: Text(peer.name),
                subtitle: Text('Напрямую · ${peer.host}'),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                onTap: () => _openChat(peer),
              );
            },
          );
        },
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _InfoCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: context.colors.primary),
            const SizedBox(height: 16),
            Text(title, style: context.typography.titleLarge),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: context.typography.bodyMedium
                  ?.copyWith(color: context.colors.onSurface.withOpacity(0.6)),
            ),
          ],
        ),
      ),
    );
  }
}
