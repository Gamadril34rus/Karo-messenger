// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import '../domain/charo_repository.dart';
import '../haptic/haptic_service.dart';
import '../storage/local_db.dart' as db;
import '../utils/logger.dart';

/// Единый способ открыть личный чат — как в привычных мессенджерах:
/// один тап по человеку в любом списке (контакты, «Новый чат», поиск)
/// открывает переписку с ним.
///
/// Два канала:
/// - серверный пользователь (UUID) — личный чат через сервер (сервер
///   возвращает уже существующий чат, дубликаты не создаются);
/// - ЧАРО-ID (npub1…) — локальный чат через интернет-канал Nostr.
class ChatOpener {
  ChatOpener._();

  static bool _isServerUser(String userId) =>
      userId.isNotEmpty && !userId.startsWith('nostr:');

  /// Открыть чат с человеком. Передайте [userId] (серверный UUID)
  /// и/или [npub] (ЧАРО-ID). [replace] — заменить текущий экран
  /// («Новый чат» → чат: назад ведёт в список чатов).
  static Future<void> openPrivateChat(
    BuildContext context, {
    String? userId,
    String? npub,
    required String name,
    bool replace = false,
  }) async {
    HapticService.instance.light();

    // 1. ЧАРО-ID — чат через интернет без сервера
    if (npub != null && npub.startsWith('npub1') && npub.length >= 40) {
      await _openNostrChat(context, npub, name, replace: replace);
      return;
    }

    // 2. Серверный пользователь
    if (userId != null && _isServerUser(userId)) {
      await _openServerChat(context, userId, name, replace: replace);
      return;
    }

    _showError(context, 'Не удалось открыть чат: неизвестен адресат');
  }

  static Future<void> _openServerChat(
    BuildContext context,
    String userId,
    String name, {
    required bool replace,
  }) async {
    try {
      final repo = GetIt.instance<CharoRepository>();
      // Контакт добавляем тихо — как в привычных мессенджерах:
      // с кем переписываешься, тот и в контактах.
      try {
        await repo.addContact(userId);
      } catch (_) {/* не критично: чат важнее */}
      final chat = await repo.createChat('private', null, [userId]);
      if (!context.mounted) return;
      _navigate(context, '/chat/${chat.id}', replace: replace);
    } catch (e) {
      logger.w('ChatOpener: server chat failed: $e');
      _showError(context, 'Не удалось открыть чат — проверьте подключение');
    }
  }

  static Future<void> _openNostrChat(
    BuildContext context,
    String npub,
    String name, {
    required bool replace,
  }) async {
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
    } catch (e) {
      logger.w('ChatOpener: local chat insert failed: $e');
    }
    if (!context.mounted) return;
    _navigate(context, '/chat/$chatId', replace: replace);
  }

  static void _navigate(BuildContext context, String location,
      {required bool replace}) {
    if (replace) {
      context.pushReplacement(location);
    } else {
      context.push(location);
    }
  }

  static void _showError(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
