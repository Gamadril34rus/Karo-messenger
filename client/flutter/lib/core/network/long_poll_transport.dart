// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';

import '../services/emergency_mode_service.dart';
import '../utils/logger.dart';
import 'api_client.dart';
import 'ws_client.dart';

/// REST-транспорт поверх long-polling (анти-блокировочный fallback).
///
/// Используется [WsClient], когда WSS-соединение рвётся DPI/TSPU.
/// Выглядит как обычный HTTPS-трафик к API — неотличим от веб-браузера.
/// События приходят с серверного стрима Redis (GET /api/v1/sync/poll),
/// отправка — через REST-эндпоинты /api/v1/sync/* (маршруты смонтированы
/// на сервере под префиксом /api/v1).
class LongPollTransport {
  final ApiClient _api;

  final _events = StreamController<WsEvent>.broadcast();
  String _cursor = '0-0';
  bool _running = false;
  bool _disposed = false;

  /// Пауза перед повтором после ошибки сети
  static const Duration _retryDelay = Duration(seconds: 5);

  /// Серверное окно long-poll (сек). Максимум сервера — 30с.
  static const int _waitSeconds = 25;

  LongPollTransport(this._api);

  // ─── Приём событий ──────────────────────────────────────────

  Stream<WsEvent> get events => _events.stream;
  bool get isRunning => _running;
  String get cursor => _cursor;

  Future<void> start() async {
    if (_running || _disposed) return;
    _running = true;
    logger.i('LongPoll: запуск (fallback-транспорт)');
    unawaited(_loop());
  }

  Future<void> _loop() async {
    while (_running && !_disposed) {
      try {
        final response = await _api.get(
          '/api/v1/sync/poll',
          queryParameters: {
            'cursor': _cursor,
            'wait': _waitSeconds,
            'limit': 100,
          },
        );

        final data = response.asMap;
        _cursor = data['cursor'] as String? ?? _cursor;
        final events = data['events'] as List? ?? const [];

        for (final e in events) {
          if (e is Map<String, dynamic> && !_disposed) {
            final event = WsEvent(
              type: e['type'] as String? ?? '',
              data: e['data'] as Map<String, dynamic>? ?? {},
              timestamp: e['timestamp'] as int?,
            );
            logger.d('LongPoll ← ${event.type}');
            _events.add(event);
          }
        }

        // Режим ЧС: дополнительная пауза между циклами — экономия
        // батареи и трафика при беспилотной опасности/блэкаутах
        final extra = EmergencyModeService.instance.pollExtraDelay;
        if (extra > Duration.zero) {
          await Future<void>.delayed(extra);
        }
      } catch (e) {
        if (!_running || _disposed) break;
        logger.w('LongPoll: ошибка опроса: $e');
        await Future<void>.delayed(_retryDelay);
      }
    }
    logger.i('LongPoll: цикл остановлен');
  }

  Future<void> stop() async {
    _running = false;
  }

  Future<void> dispose() async {
    _running = false;
    _disposed = true;
    await _events.close();
  }

  // ─── Отправка (REST-эквиваленты WS-событий) ─────────────────

  /// Отправить сообщение (WS message.send → POST /api/v1/sync/send)
  Future<void> sendMessage({
    required String chatId,
    required String type,
    required Map<String, dynamic> content,
    String? replyTo,
    String? tempId,
  }) async {
    await _api.post('/api/v1/sync/send', data: {
      'chatId': chatId,
      'type': type,
      'content': content,
      if (replyTo != null) 'replyTo': replyTo,
      if (tempId != null) 'tempId': tempId,
    });
  }

  /// Индикатор набора (typing.start/stop → POST /api/v1/sync/typing)
  Future<void> setTyping(String chatId, bool typing) async {
    await _api.post('/api/v1/sync/typing', data: {
      'chatId': chatId,
      'typing': typing,
    });
  }

  /// Отметить прочитанным (read → POST /api/v1/sync/read)
  Future<void> markRead(String chatId, String lastMessageId) async {
    await _api.post('/api/v1/sync/read', data: {
      'chatId': chatId,
      'lastMessageId': lastMessageId,
    });
  }

  /// Присутствие (presence → POST /api/v1/sync/presence)
  Future<void> setPresence(String status) async {
    await _api.post('/api/v1/sync/presence', data: {'status': status});
  }

  /// WebRTC-сигнал (call.* → POST /api/v1/sync/call)
  Future<void> sendCallSignal(String callId, String signalType, dynamic data) async {
    await _api.post('/api/v1/sync/call', data: {
      'signalType': 'call.$signalType',
      'callId': callId,
      'data': data,
    });
  }
}
