// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Хранилище закреплённых сообщений — как в привычных мессенджерах:
/// одно закреплённое сообщение на чат. Хранится локально на этом
/// устройстве (SharedPreferences, без изменения схемы локальной БД).
class PinnedMessagesStore {
  PinnedMessagesStore._();

  static const _kKey = 'charo_pinned_messages_v1';

  /// Закреплённое сообщение чата: {id, text, sender} — или null.
  static Future<Map<String, String?>?> get(String chatId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kKey);
      if (raw == null) return null;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final entry = map[chatId] as Map<String, dynamic>?;
      if (entry == null) return null;
      return {
        'id': entry['id'] as String?,
        'text': entry['text'] as String?,
        'sender': entry['sender'] as String?,
      };
    } catch (_) {
      return null;
    }
  }

  /// Закрепить сообщение в чате.
  static Future<void> pin(
    String chatId, {
    required String messageId,
    required String text,
    String? sender,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final map = _readAll(prefs);
    map[chatId] = {
      'id': messageId,
      'text': text,
      'sender': sender,
    };
    await prefs.setString(_kKey, jsonEncode(map));
  }

  /// Открепить сообщение чата.
  static Future<void> unpin(String chatId) async {
    final prefs = await SharedPreferences.getInstance();
    final map = _readAll(prefs);
    map.remove(chatId);
    await prefs.setString(_kKey, jsonEncode(map));
  }

  static Map<String, dynamic> _readAll(SharedPreferences prefs) {
    final raw = prefs.getString(_kKey);
    if (raw == null) return {};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }
}
