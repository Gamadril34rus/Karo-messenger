// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';
import '../config/server_config.dart';
import '../constants/app_constants.dart';
import '../storage/secure_storage.dart';
import '../services/emergency_mode_service.dart';
import '../utils/logger.dart';
import 'api_client.dart';
import 'long_poll_transport.dart';

/// Тип активного транспорта доставки событий
enum WsTransport {
  /// Нативный WebSocket (основной транспорт)
  websocket,

  /// REST long-polling /sync/poll (fallback, когда WSS рвётся DPI)
  longPoll,
}

/// WebSocket-клиент ЧАРО с анти-блокировочным fallback
///
/// Особенности:
/// - Автоматическое переподключение с exponential backoff
/// - Ротация зеркальных доменов при блокировках
/// - Автоматический переход на long-polling после 3 подряд неудачных
///   попыток WS (типичная картина DPI-блокировки WSS)
/// - Периодическая попытка вернуться на WS (раз в 5 минут), пока работает fallback
/// - Режим ЧС: адаптивный интервал heartbeat (30/60/120 с по классу сети)
/// - Типизированные события, одинаковые для обоих транспортов
class WsClient {
  WebSocketChannel? _channel;
  final SecureStorageHelper _secureStorage;
  final ApiClient? _apiClient;

  final _messageController = StreamController<WsEvent>.broadcast();
  final _connectionController = StreamController<WsConnectionState>.broadcast();

  /// Буфер последних WebRTC-сигналов звонка (offer/answer/ice) —
  /// «почтовый ящик» на случай, когда событие пришло ДО открытия
  /// экрана звонка: broadcast-стрим прошлое не воспроизводит, и
  /// оффер звонившего терялся, если принимающий ещё не нажал
  /// «Принять». Экран звонка при старте забирает буфер целиком.
  /// Ключ — callId, значение — список событий по порядку прихода.
  final Map<String, List<WsEvent>> _callSignalBuffer = {};

  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  Timer? _wsProbeTimer;
  int _reconnectAttempts = 0;
  int _wsConsecutiveFailures = 0;
  bool _isSwitchingTransport = false;
  bool _isDisposed = false;
  String? _currentUrl;

  // ─── Fallback-состояние ─────────────────────────────────────────
  WsTransport _transport = WsTransport.websocket;
  LongPollTransport? _longPoll;

  /// Сколько подряд неудачных попыток WS прежде чем уйти на long-polling
  static const int _wsFailuresBeforeFallback = 3;

  /// Как часто пробовать вернуть WS, пока работает long-polling
  static const Duration _wsProbeInterval = Duration(minutes: 5);

  static const Duration _heartbeatInterval = Duration(seconds: 30);
  static const int _maxReconnectAttempts = 10;

  WsClient(this._secureStorage, {ApiClient? apiClient})
      : _apiClient = apiClient;

  // ─── Потоки ────────────────────────────────────────────────────
  Stream<WsEvent> get messages => _messageController.stream;
  Stream<WsConnectionState> get connectionState => _connectionController.stream;
  bool get isConnected =>
      _channel != null || (_transport == WsTransport.longPoll && _longPoll?.isRunning == true);

  /// Активный транспорт (для индикатора в UI)
  WsTransport get activeTransport => _transport;

  // ─── Подключение ───────────────────────────────────────────────
  Future<void> connect() async {
    if (_isDisposed) return;

    final token = await _secureStorage.getAccessToken();
    if (token == null) {
      logger.w('WS: Нет токена, подключение отложено');
      return;
    }

    _currentUrl = '${ServerConfig.wsUrl}?token=$token';

    if (_transport == WsTransport.longPoll) {
      // Уже работаем в fallback-режиме — продолжаем long-polling,
      // фоновая попытка вернуть WS уже запланирована
      await _longPoll?.start();
      return;
    }

    _doConnect();
  }

  void _doConnect() {
    if (_isDisposed) return;

    logger.i('WS: Подключение к $_currentUrl (попытка ${_reconnectAttempts + 1})');

    try {
      final channel = WebSocketChannel.connect(Uri.parse(_currentUrl!));

      // Успешное установление соединения (web_socket_channel ≥ 2.4)
      channel.ready.timeout(const Duration(seconds: 10)).then((_) {
        if (_isDisposed || _transport == WsTransport.longPoll) {
          // Уже ушли на fallback или закрылись — этот канал не нужен
          channel.sink.close().catchError((_) {});
          return;
        }
        _promoteChannel(channel);
      }).catchError((Object e) {
        if (_isDisposed) return;
        logger.w('WS: Не удалось установить соединение: $e');
        _onWsFailure();
      });
    } catch (e) {
      logger.e('WS: Ошибка подключения: $e');
      _onWsFailure();
    }
  }

  void _promoteChannel(WebSocketChannel channel) {
    _channel = channel;
    _reconnectAttempts = 0;
    _wsConsecutiveFailures = 0;

    channel.stream.listen(
      _onMessage,
      onError: (Object e) {
        logger.e('WS: Ошибка: $e');
        _teardownChannel();
        _connectionController.add(WsConnectionState.error);
        _onWsFailure();
      },
      onDone: () {
        logger.w('WS: Соединение закрыто');
        _teardownChannel();
        _connectionController.add(WsConnectionState.disconnected);
        if (!_isDisposed && !_isSwitchingTransport) {
          _onWsFailure();
        }
      },
      cancelOnError: false,
    );

    _startHeartbeat();
    _connectionController.add(WsConnectionState.connected);
    logger.i('WS: Подключено (транспорт: websocket)');
  }

  void _teardownChannel() {
    _stopHeartbeat();
    _channel = null;
  }

  // ─── Обработка сообщений ───────────────────────────────────────
  void _onMessage(dynamic raw) {
    try {
      final json = jsonDecode(raw as String) as Map<String, dynamic>;
      final event = WsEvent.fromJson(json);
      logger.d('WS ← ${event.type}');

      // Сигналы звонка дублируем в буфер: экран активного звонка
      // мог ещё не подписаться (принимающий жмёт «Принять», а оффер
      // уже прилетел) — тогда событие достанется из буфера.
      if (event.type.startsWith('call.')) {
        final callId = event.data['callId'];
        if (callId is String && callId.isNotEmpty) {
          final list = _callSignalBuffer.putIfAbsent(callId, () => []);
          list.add(event);
          // Буфер растёт только за время жизни звонка; старые звонки
          // подчищаем при новых (ключей немного).
          if (_callSignalBuffer.length > 8) {
            _callSignalBuffer.remove(_callSignalBuffer.keys.first);
          }
        }
      }

      _messageController.add(event);
    } catch (e) {
      logger.e('WS: Ошибка парсинга сообщения: $e');
    }
  }

  /// Сигналы звонка, накопленные ДО подписки экрана (гонка оффера).
  /// Вызывать один раз при открытии экрана звонка; после выдачи
  /// буфер очищается, дальше события идут живым стримом.
  List<WsEvent> drainCallSignals(String callId) {
    final list = _callSignalBuffer.remove(callId);
    return list ?? const [];
  }

  // ─── Неудача WS → fallback на long-polling ─────────────────────
  void _onWsFailure() {
    if (_isDisposed || _isSwitchingTransport) return;
    _stopHeartbeat();
    _wsConsecutiveFailures++;

    if (_wsConsecutiveFailures >= _wsFailuresBeforeFallback &&
        _apiClient != null) {
      // Похоже, WSS блокируется (DPI/TSPU) — уходим на long-polling,
      // который выглядит как обычный HTTPS-трафик
      _switchToLongPoll();
      return;
    }

    _scheduleReconnect();
  }

  Future<void> _switchToLongPoll() async {
    if (_isDisposed) return;
    _isSwitchingTransport = true;
    try {
      _teardownChannel();
      _reconnectTimer?.cancel();

      final lp = LongPollTransport(_apiClient!);
      _longPoll = lp;
      _transport = WsTransport.longPoll;

      lp.events.listen((event) {
        if (_isDisposed) return;
        // Long-poll тоже буферизует сигналы звонка (как и WS):
        // транспорт не должен влиять на гонку оффера.
        if (event.type.startsWith('call.')) {
          final callId = event.data['callId'];
          if (callId is String && callId.isNotEmpty) {
            _callSignalBuffer.putIfAbsent(callId, () => []).add(event);
            if (_callSignalBuffer.length > 8) {
              _callSignalBuffer.remove(_callSignalBuffer.keys.first);
            }
          }
        }
        _messageController.add(event);
      });

      await lp.start();
      _reconnectAttempts = 0;
      _connectionController.add(WsConnectionState.connected);
      logger.w('WS: WSS недоступен — переключились на long-polling');

      // Планируем попытку вернуть WS (блокировка могла быть временной)
      _scheduleWsProbe();
    } finally {
      _isSwitchingTransport = false;
    }
  }

  void _scheduleWsProbe() {
    _wsProbeTimer?.cancel();
    _wsProbeTimer = Timer(_wsProbeInterval, _probeWsRecovery);
  }

  /// Фоновая попытка вернуть WS: если WSS снова доступен —
  /// возвращаемся на основной транспорт без разрыва событий
  /// (long-poll продолжает работать до подтверждения).
  Future<void> _probeWsRecovery() async {
    if (_isDisposed || _transport != WsTransport.longPoll) return;

    final token = await _secureStorage.getAccessToken();
    if (token == null) {
      _scheduleWsProbe();
      return;
    }

    final url = '${ServerConfig.wsUrl}?token=$token';
    logger.i('WS: Пробуем вернуть WSS-соединение...');

    try {
      final probe = WebSocketChannel.connect(Uri.parse(url));
      await probe.ready.timeout(const Duration(seconds: 10));

      if (_isDisposed || _transport != WsTransport.longPoll) {
        probe.sink.close().catchError((_) {});
        return;
      }

      // WSS снова работает — переключаемся обратно
      _wsProbeTimer?.cancel();
      await _longPoll?.stop();
      _longPoll = null;
      _transport = WsTransport.websocket;
      _currentUrl = url;
      _promoteChannel(probe);
      logger.i('WS: Возвращены на websocket-транспорт');
    } catch (_) {
      // WSS всё ещё блокируется — остаёмся на long-polling
      _scheduleWsProbe();
    }
  }

  // ─── Отправка ──────────────────────────────────────────────────
  void send(String type, Map<String, dynamic> data) {
    if (_transport == WsTransport.longPoll) {
      // Общий send() не имеет REST-эквивалента; типизированные
      // методы ниже маршрутизируются правильно
      logger.w('WS: send("$type") в long-poll режиме — используйте типизированные методы');
      return;
    }

    if (_channel == null) {
      logger.w('WS: Попытка отправки без подключения: $type');
      return;
    }

    final payload = jsonEncode({
      'type': type,
      'data': data,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });

    logger.d('WS → $type');
    _channel!.sink.add(payload);
  }

  // ─── Типизированные отправки (работают на обоих транспортах) ──

  /// Отправить сообщение
  void sendMessage({
    required String chatId,
    required String type,
    required Map<String, dynamic> content,
    String? replyTo,
    String? tempId,
  }) {
    if (_transport == WsTransport.longPoll) {
      _longPoll?.sendMessage(
        chatId: chatId,
        type: type,
        content: content,
        replyTo: replyTo,
        tempId: tempId,
      );
      return;
    }
    send('message.send', {
      'chatId': chatId,
      'type': type,
      'content': content,
      if (replyTo != null) 'replyTo': replyTo,
      if (tempId != null) 'tempId': tempId,
    });
  }

  /// Начать печатать
  void startTyping(String chatId) {
    if (_transport == WsTransport.longPoll) {
      _longPoll?.setTyping(chatId, true);
      return;
    }
    send('typing.start', {'chatId': chatId});
  }

  /// Прекратить печатать
  void stopTyping(String chatId) {
    if (_transport == WsTransport.longPoll) {
      _longPoll?.setTyping(chatId, false);
      return;
    }
    send('typing.stop', {'chatId': chatId});
  }

  /// Отметить прочитанным
  void markAsRead(String chatId, String lastMessageId) {
    if (_transport == WsTransport.longPoll) {
      _longPoll?.markRead(chatId, lastMessageId);
      return;
    }
    send('read', {
      'chatId': chatId,
      'lastMessageId': lastMessageId,
    });
  }

  /// Обновить присутствие
  void updatePresence(String status) {
    if (_transport == WsTransport.longPoll) {
      _longPoll?.setPresence(status);
      return;
    }
    send('presence', {'status': status});
  }

  /// WebRTC сигналинг
  void callSignal(String callId, String signalType, dynamic data) {
    if (_transport == WsTransport.longPoll) {
      _longPoll?.sendCallSignal(callId, signalType, data);
      return;
    }
    send('call.$signalType', {
      'callId': callId,
      'data': data,
    });
  }

  // ─── Heartbeat ─────────────────────────────────────────────────
  void _startHeartbeat() {
    _stopHeartbeat();
    _scheduleNextHeartbeat();
  }

  /// Heartbeat самоперепланируется: интервал перечитывается перед
  /// каждой отправкой, поэтому смена класса сети в режиме ЧС
  /// (30 с → 60 с на H → 120 с на Edge) применяется мгновенно,
  /// без переподключения.
  void _scheduleNextHeartbeat() {
    final interval = EmergencyModeService.instance.heartbeatInterval;
    _heartbeatTimer = Timer(interval, () {
      if (_channel != null) {
        try {
          _channel!.sink.add(jsonEncode({
            'type': 'ping',
            'data': {},
            'timestamp': DateTime.now().millisecondsSinceEpoch,
          }));
        } catch (e) {
          logger.w('WS: heartbeat не отправлен: $e');
        }
      }
      _scheduleNextHeartbeat();
    });
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  // ─── Переподключение (exponential backoff) ─────────────────────
  void _scheduleReconnect() {
    if (_isDisposed || _reconnectAttempts >= _maxReconnectAttempts) {
      logger.e('WS: Превышено количество попыток переподключения');
      _connectionController.add(WsConnectionState.failed);
      return;
    }

    _stopHeartbeat();

    // Exponential backoff: 1s, 2s, 4s, 8s, 16s, 32s...
    final delay = Duration(
      seconds: 1 << _reconnectAttempts.clamp(0, 5),
    );

    logger.i('WS: Переподключение через ${delay.inSeconds}с');
    _connectionController.add(WsConnectionState.reconnecting);

    _reconnectTimer = Timer(delay, () {
      _reconnectAttempts++;
      // Попробовать зеркальный домен
      if (_reconnectAttempts > 3) {
        _tryMirrorDomain();
      } else {
        _doConnect();
      }
    });
  }

  void _tryMirrorDomain() {
    final mirrorIndex = _reconnectAttempts % AppConstants.mirrorDomains.length;
    final mirror = AppConstants.mirrorDomains[mirrorIndex];
    // Токен обязателен для авторизации WS — переносим query из текущего URL,
    // иначе после 3 неудачных попыток переподключение потеряет авторизацию.
    final tokenQuery = Uri.tryParse(_currentUrl ?? '')?.query;
    _currentUrl = '${mirror.replaceAll('https://', 'wss://')}/ws' +
        (tokenQuery != null && tokenQuery.isNotEmpty ? '?$tokenQuery' : '');
    logger.i('WS: Пробуем зеркало: $_currentUrl');
    _doConnect();
  }

  // ─── Отключение ────────────────────────────────────────────────
  Future<void> disconnect() async {
    _stopHeartbeat();
    _reconnectTimer?.cancel();
    _wsProbeTimer?.cancel();
    await _channel?.sink.close().catchError((_) {});
    _channel = null;
    await _longPoll?.stop();
    _connectionController.add(WsConnectionState.disconnected);
  }

  // ─── Очистка ───────────────────────────────────────────────────
  Future<void> dispose() async {
    _isDisposed = true;
    await disconnect();
    await _longPoll?.dispose();
    _longPoll = null;
    await _messageController.close();
    await _connectionController.close();
  }
}

/// Модель WebSocket-события
class WsEvent {
  final String type;
  final Map<String, dynamic> data;
  final int? timestamp;

  const WsEvent({
    required this.type,
    required this.data,
    this.timestamp,
  });

  factory WsEvent.fromJson(Map<String, dynamic> json) {
    return WsEvent(
      type: json['type'] as String,
      data: json['data'] as Map<String, dynamic>? ?? {},
      timestamp: json['timestamp'] as int?,
    );
  }

  Map<String, dynamic> toJson() => {
        'type': type,
        'data': data,
        'timestamp': timestamp,
      };
}

/// Состояние WebSocket-соединения
enum WsConnectionState {
  connected,
  reconnecting,
  disconnected,
  error,
  failed,
}
