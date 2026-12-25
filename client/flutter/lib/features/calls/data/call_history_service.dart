// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'call_item.dart';

/// Локальная история звонков (SharedPreferences, без изменения схемы БД).
///
/// Раньше история жила ТОЛЬКО на сервере: в автономном режиме и при
/// холодном старте хостинга (Render просыпается 10–60 с) вкладка
/// «Звонки» была пустой, хотя звонки совершались. Теперь каждый звонок
/// записывается на устройстве в момент события (WS call.incoming /
/// call.created / завершение экрана звонка) и мгновенно показывается,
/// а серверная история догружается поверх — у неё точнее имена и статусы.
class CallHistoryService {
  CallHistoryService._();

  static const String _kKey = 'charo_call_history_v1';

  /// Сколько записей храним (как на сервере — последние 200).
  static const int _maxEntries = 200;

  /// Прочитать локальную историю (новые сверху).
  static Future<List<CallItem>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kKey);
      if (raw == null || raw.isEmpty) return const [];
      final list = jsonDecode(raw) as List<dynamic>;
      final items = <CallItem>[];
      for (final e in list) {
        final j = e as Map<String, dynamic>;
        items.add(_fromJson(j));
      }
      items.sort((a, b) => b.time.compareTo(a.time));
      return items;
    } catch (_) {
      return const [];
    }
  }

  /// Записать/обновить звонок (upsert по id). Не бросает исключений:
  /// история — не то, из-за чего должен падать звонок.
  static Future<void> record(CallItem call) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = await load();
      final list = [...existing];
      final idx = list.indexWhere((c) => c.id == call.id);
      if (idx >= 0) {
        list[idx] = call;
      } else {
        list.insert(0, call);
      }
      list.sort((a, b) => b.time.compareTo(a.time));
      await prefs.setString(
        _kKey,
        jsonEncode(
          list.take(_maxEntries).map(_toJson).toList(),
        ),
      );
    } catch (_) {}
  }

  static CallItem _fromJson(Map<String, dynamic> j) => CallItem(
        id: j['id'] as String? ?? '',
        name: j['name'] as String?,
        avatarUrl: j['avatarUrl'] as String?,
        type: j['type'] as String? ?? 'voice',
        direction: j['direction'] as String? ?? 'outgoing',
        status: j['status'] as String? ?? 'ended',
        time:
            DateTime.tryParse(j['time'] as String? ?? '') ?? DateTime.now(),
        duration: j['duration'] as int?,
      );

  static Map<String, dynamic> _toJson(CallItem c) => {
        'id': c.id,
        'name': c.name,
        'avatarUrl': c.avatarUrl,
        'type': c.type,
        'direction': c.direction,
        'status': c.status,
        'time': c.time.toIso8601String(),
        'duration': c.duration,
      };
}
