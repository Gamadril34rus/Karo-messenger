// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Релейный клиент Nostr: WebSocket к публичным релеям (NIP-01).
// Несколько релеев для надёжности, отказ одного не роняет связь.

import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../utils/logger.dart';
import 'nostr_event.dart';

/// Один релей.
class NostrRelay {
  final String url;
  WebSocketChannel? _ws;
  StreamSubscription? _sub;
  Timer? _reconnect;
  bool _closedByUser = false;

  /// Калбэк на каждый кадр релея: [cmd, ...payload].
  void Function(List<dynamic> frame)? onFrame;

  /// Вызывается после (пере)подключения: клиент досылает REQ
  /// активных подписок и очередь событий (см. NostrClient.connect
  /// и _scheduleReconnect — раньше после idle-разрыва релей
  /// реконнектился «пустым»: без подписки и без очереди).
  Future<void> Function(String url)? onReady;

  NostrRelay(this.url);

  bool get isConnected => _ws != null && _sub != null;

  Future<void> connect() async {
    if (isConnected) return;
    _closedByUser = false;
    final ws = WebSocketChannel.connect(Uri.parse(url));
    await ws.ready.timeout(const Duration(seconds: 8));
    _ws = ws;
    _sub = ws.stream.listen(
      (data) => _handle(data),
      onDone: () => _scheduleReconnect(),
      onError: (Object e) {
        logger.w('Nostr relay $url: $e');
        _scheduleReconnect();
      },
    );
    await onReady?.call(url);
  }

  void _handle(dynamic data) {
    try {
      final frame = jsonDecode(data as String);
      if (frame is List && frame.isNotEmpty) {
        onFrame?.call(frame);
      }
    } catch (e) {
      logger.w('Nostr relay $url: битый кадр: $e');
    }
  }

  void send(List<dynamic> message) {
    final ws = _ws;
    if (ws == null) return;
    try {
      ws.sink.add(jsonEncode(message));
    } catch (e) {
      logger.w('Nostr relay $url: отправка не удалась: $e');
    }
  }

  void _scheduleReconnect() {
    _ws = null;
    _sub?.cancel();
    _sub = null;
    if (_closedByUser) return;
    _reconnect?.cancel();
    _reconnect = Timer(const Duration(seconds: 5), () async {
      try {
        await connect();
        onFrame?.call(['_reconnected', url]);
      } catch (_) {
        _scheduleReconnect();
      }
    });
  }

  Future<void> close() async {
    _closedByUser = true;
    _reconnect?.cancel();
    await _sub?.cancel();
    await _ws?.sink.close();
    _ws = null;
  }

  /// Принудительный реконнект «залипшего» сокета (keepalive-страж):
  /// закрываем и поднимаем заново; onReady (в клиенте) досылат
  /// подписки и очередь событий. sink.close() на полузакрытом сокете
  /// может не завершаться (dart2js) — потому с таймаутом.
  Future<void> forceReconnect() async {
    if (_closedByUser) return;
    final ws = _ws;
    _ws = null;
    final sub = _sub;
    _sub = null;
    if (ws != null) {
      try {
        await ws.sink.close().timeout(const Duration(seconds: 3));
      } catch (_) {}
      try {
        await sub?.cancel();
      } catch (_) {}
    }
    try {
      await connect().timeout(const Duration(seconds: 10));
    } catch (_) {
      _scheduleReconnect();
    }
  }
}

/// Набор релеев: подключение, подписки, публикация.
class NostrClient {
  final List<NostrRelay> relays;
  final _events = StreamController<NostrEvent>.broadcast();
  final Set<String> _seenEventIds = {};
  final Map<String, List<Map<String, dynamic>>> _subscriptions = {};
  final Map<String, Completer<void>> _pendingOk = {};

  /// События, отправленные publish() до готовности релеев:
  /// досылаются первому подключившемуся (см. connect()).
  final Map<String, Map<String, dynamic>> _pendingEvents = {};
  int _subCounter = 0;

  NostrClient(List<String> urls)
      : relays = [for (final u in urls) NostrRelay(u)];

  Stream<NostrEvent> get events => _events.stream;

  /// Досылаем релею всё, что он мог пропустить, пока был офлайн:
  /// REQ активных подписок и события из очереди publish(). Вызывается
  /// и при первом connect(), и после каждого реконнекта — раньше
  /// после idle-разрыва релей оставался «пустым» (без подписки:
  /// входящие не приходили; без очереди: publish терялся).
  Future<void> _onRelayReady(String url) async {
    for (final r in relays) {
      if (r.url != url || !r.isConnected) continue;
      _subscriptions.forEach((subId, filters) => _sendReq(r, subId, filters));
      if (_pendingEvents.isNotEmpty) {
        _pendingEvents.forEach((_, ev) => r.send(['EVENT', ev]));
        _pendingEvents.clear();
      }
    }
  }

  /// Keepalive-страж. Релеи рвут WebSocket по простою; иногда кадр
  /// закрытия не доходит (полузакрытый прокси/туннель) — релей висит
  /// «подключённым», но глух: подписки молчат, publish теряется.
  /// Раз в 45 секунд шлём дешёвый REQ «ping» (limit:0 — релей ответит
  /// одним EOSE); если ответа не было 2 цикла подряд — принудительно
  /// реконнектим сокет (через _onRelayReady подписка восстановится).
  Timer? _keepalive;
  int _keepaliveSeq = 0;

  void _startKeepalive() {
    _keepalive?.cancel();
    _keepalive = Timer.periodic(const Duration(seconds: 45), (_) {
      final seq = ++_keepaliveSeq;
      final subId = 'ping$seq';
      var answered = false;
      // ответ придёт в _onRelayFrame (EOSE/CLOSED на «pingN»)
      _pingWaiters[subId] = () {
        answered = true;
      };
      for (final r in relays) {
        if (r.isConnected) {
          r.send(['REQ', subId, {'kinds': [1], 'limit': 0}]);
        }
      }
      Future.delayed(const Duration(seconds: 10), () {
        _pingWaiters.remove(subId);
        if (!answered) {
          // релеи молчат дольше двух циклов? принудительный реконнект
          _missedPings++;
          if (_missedPings >= 2) {
            _missedPings = 0;
            _forceReconnectSilent();
          }
        } else {
          _missedPings = 0;
        }
      });
    });
  }

  final Map<String, void Function()> _pingWaiters = {};
  int _missedPings = 0;

  void _forceReconnectSilent() {
    for (final r in relays) {
      if (r.isConnected) {
        logger.w('Nostr keepalive: ${r.url} молчит — реконнект');
        r.forceReconnect();
      }
    }
  }

  /// Подключиться ко всем релеям; упавшие попробуют переподключиться сами.
  /// Параллельно: последовательное подключение занимало до 40с (8с таймаут
  /// на релей), за это время релеи успевали закрыться по idle, а publish()
  /// до готовности не доходил никуда.
  Future<void> connect() async {
    _startKeepalive();
    await Future.wait(relays.map((r) async {
      r.onFrame = _onRelayFrame;
      r.onReady = _onRelayReady;
      try {
        await r.connect();
      } catch (e) {
        logger.w('Nostr: релей ${r.url} недоступен: $e');
      }
    }));
  }

  void _onRelayFrame(List<dynamic> frame) {
    final cmd = frame[0] as String;
    switch (cmd) {
      case 'EVENT':
        if (frame.length > 2 && frame[2] is Map) {
          final id = frame[2]['id'] as String?;
          if (id == null || _seenEventIds.contains(id)) return;
          _seenEventIds.add(id);
          try {
            _events.add(NostrEvent.fromJson(frame[2] as Map<String, dynamic>));
          } catch (_) {}
        }
        break;
      case 'EOSE':
      case 'CLOSED':
        // ответ keepalive-пинга «REQ pingN»: релей жив
        if (frame.length > 1 && frame[1] is String) {
          _pingWaiters[frame[1] as String]?.call();
        }
        break;
      case 'OK':
        // ["OK", <event_id>, <accepted>, <msg>]
        if (frame.length > 2 && frame[2] == true) {
          _pendingOk[frame[1] as String]?.complete();
        }
        break;
      case '_reconnected':
        // релей ожил — возобновляем все подписки
        _subscriptions.forEach((subId, filters) => _sendReq(
            relays.firstWhere((r) => r.url == frame[1],
                orElse: () => relays.first),
            subId,
            filters));
        break;
      default:
        break;
    }
  }

  void _sendReq(NostrRelay r, String subId, List<Map<String, dynamic>> filters) {
    r.send(['REQ', subId, ...filters]);
  }

  /// Подписаться на события (все релеи). Возвращает id подписки.
  /// Релеям, которые ещё не подключились, REQ будет отправлен
  /// в connect() по факту готовности (иначе подписка терялась —
  /// connect() идёт последовательно, и релей, не успевший открыться
  /// к моменту subscribe(), не получал REQ и молчал по idle).
  String subscribe(List<Map<String, dynamic>> filters) {
    final subId = 'charo${_subCounter++}';
    _subscriptions[subId] = filters;
    for (final r in relays) {
      if (r.isConnected) _sendReq(r, subId, filters);
    }
    return subId;
  }

  /// Отписаться (CLOSE): для разовых запросов-поисков.
  void unsubscribe(String subId) {
    _subscriptions.remove(subId);
    for (final r in relays) {
      if (r.isConnected) r.send(['CLOSE', subId]);
    }
  }

  /// Опубликовать событие на всех подключённых релеях.
  /// Возвращает число релеев, подтвердивших приём (OK).
  Future<int> publish(Map<String, dynamic> event,
      {Duration timeout = const Duration(seconds: 5)}) async {
    final id = event['id'] as String;
    final completer = Completer<void>();
    _pendingOk[id] = completer;
    var sent = 0;
    for (final r in relays) {
      if (r.isConnected) {
        r.send(['EVENT', event]);
        sent++;
      }
    }
    // Ни один релей ещё не готов (свежая вкладка, connect в полёте):
    // запоминаем событие — connect()/_onRelayReady досылат его первому
    // подключившемуся.
    if (sent == 0) _pendingEvents[id] = event;
    try {
      await completer.future.timeout(timeout);
    } catch (_) {
      // подтверждения не дождались — событие всё равно уходит в релей
    }
    _pendingOk.remove(id);
    return sent;
  }

  Future<void> close() async {
    _keepalive?.cancel();
    _keepalive = null;
    for (final r in relays) {
      await r.close();
    }
  }
}
