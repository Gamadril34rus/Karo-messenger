// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'lan_direct.dart';

/// Фабрика для lan_direct.dart (условный импорт подставляет этот файл
/// на нативных платформах).

LanDirectTransport create() => LanDirectTransportImpl._();

/// Нативная реализация прямого режима: UDP-broadcast биконы для поиска
/// соседей + TCP-соединения для сообщений. Никаких внешних сервисов.
class LanDirectTransportImpl extends LanDirectTransport {
  /// Порт UDP-биконов по умолчанию (все устройства слушают его в сети).
  static const int kBeaconPort = 45678;

  RawDatagramSocket? _udp;
  ServerSocket? _tcpServer;
  Timer? _beaconTimer;
  StreamSubscription<RawSocketEvent>? _udpSub;

  final _peersController = StreamController<List<LanPeer>>.broadcast();
  final _messagesController = StreamController<LanDirectMessage>.broadcast();

  final Map<String, LanPeer> _peers = {};
  final Map<String, Socket> _connections = {};

  String _userId = '';
  String _displayName = '';
  int _tcpPort = 0;
  final int _listenPort;
  final int _beaconPort;
  final InternetAddress _beaconAddress;

  LanDirectTransportImpl._({
    int listenPort = kBeaconPort,
    int? beaconPort,
    InternetAddress? beaconAddress,
  })  : _listenPort = listenPort,
        _beaconPort = beaconPort ?? listenPort,
        _beaconAddress = beaconAddress ?? InternetAddress('255.255.255.255'),
        super.protected();

  /// Для тестов: инстанс с раздельными портами (loopback).
  factory LanDirectTransportImpl.test({
    required int listenPort,
    required int beaconPort,
    required InternetAddress beaconAddress,
  }) =>
      LanDirectTransportImpl._(
        listenPort: listenPort,
        beaconPort: beaconPort,
        beaconAddress: beaconAddress,
      );

  @override
  bool get isRunning => _udp != null;

  @override
  Stream<List<LanPeer>> get peers => _peersController.stream;

  @override
  Stream<LanDirectMessage> get messages => _messagesController.stream;

  @override
  Future<void> start({
    required String userId,
    required String displayName,
  }) async {
    if (isRunning) return;
    _userId = userId;
    _displayName = displayName;

    // UDP: слушаем биконы соседей
    _udp = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      _listenPort,
      reuseAddress: true,
      reusePort: false,
    );
    _udp!.broadcastEnabled = true;
    _udpSub = _udp!.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = _udp!.receive();
      if (dg == null) return;
      _onBeacon(dg);
    });

    // TCP: сервер входящих сообщений
    _tcpServer = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    _tcpPort = _tcpServer!.port;
    _tcpServer!.listen(_onIncomingConnection, onError: (_) {});

    // Рассылка бикона каждые 2.5 с + чистка «пропавших» соседей
    _beaconTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      _sendBeacon();
      _prunePeers();
    });
    _sendBeacon();
  }

  @override
  Future<void> stop() async {
    _beaconTimer?.cancel();
    await _udpSub?.cancel();
    _udp?.close();
    _udp = null;
    await _tcpServer?.close();
    _tcpServer = null;
    for (final s in _connections.values) {
      s.destroy();
    }
    _connections.clear();
    _peers.clear();
    _peersController.add(const []);
  }

  @override
  Future<bool> sendTo(String peerId, String text) async {
    final peer = _peers[peerId];
    if (peer == null) return false;
    try {
      final socket = await _connectionTo(peer);
      final payload = jsonEncode({
        'type': 'msg',
        'from': _userId,
        'name': _displayName,
        'text': text,
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
      socket.writeln(payload);
      await socket.flush();
      return true;
    } catch (_) {
      _connections.remove(peerId)?.destroy();
      return false;
    }
  }

  // ─── Внутреннее ────────────────────────────────────────────────

  void _sendBeacon() {
    if (_udp == null) return;
    final beacon = jsonEncode({
      'v': 1,
      'id': _userId,
      'name': _displayName,
      'port': _tcpPort,
    });
    try {
      _udp!.send(utf8.encode(beacon), _beaconAddress, _beaconPort);
    } catch (_) {
      // Рассылка может быть недоступна (нет сети) — это не ошибка режима
    }
  }

  void _onBeacon(Datagram dg) {
    try {
      final data = jsonDecode(utf8.decode(dg.data));
      if (data is! Map || data['v'] != 1) return;
      final id = data['id'] as String?;
      if (id == null || id == _userId || id.isEmpty) return;

      final port = (data['port'] as num?)?.toInt() ?? 0;
      if (port == 0) return;
      _peers[id] = LanPeer(
        id: id,
        name: (data['name'] as String?) ?? 'Устройство',
        host: dg.address.address,
        port: port,
        lastSeen: DateTime.now(),
      );
      _peersController.add(List.unmodifiable(_peers.values));
    } catch (_) {
      // Чужой пакет в этом порту — игнорируем
    }
  }

  void _prunePeers() {
    final now = DateTime.now();
    final stale = _peers.values
        .where((p) => now.difference(p.lastSeen).inSeconds > 12)
        .map((p) => p.id)
        .toList();
    if (stale.isEmpty) return;
    stale.forEach(_peers.remove);
    _peersController.add(List.unmodifiable(_peers.values));
  }

  Future<Socket> _connectionTo(LanPeer peer) async {
    final existing = _connections[peer.id];
    if (existing != null) return existing;
    final socket = await Socket.connect(
      peer.host,
      peer.port,
      timeout: const Duration(seconds: 4),
    );
    _attach(socket, peer.id);
    return socket;
  }

  void _onIncomingConnection(Socket socket) {
    _attach(socket, null);
  }

  /// Подписка на данные сокета с корректной буферизацией строк JSON.
  void _attach(Socket socket, String? peerId) {
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) => _onLine(line),
          onDone: () {
            if (peerId != null) _connections.remove(peerId);
            socket.destroy();
          },
          onError: (_) {
            if (peerId != null) _connections.remove(peerId);
            socket.destroy();
          },
        );
  }

  void _onLine(String line) {
    try {
      final msg = jsonDecode(line);
      if (msg is! Map || msg['type'] != 'msg') return;
      final fromId = msg['from'] as String?;
      final text = msg['text'] as String?;
      if (fromId == null || text == null) return;
      _messagesController.add(LanDirectMessage(
        fromId: fromId,
        fromName: (msg['name'] as String?) ?? 'Устройство',
        text: text,
        at: DateTime.now(),
      ));
    } catch (_) {
      // Битый пакет — игнорируем
    }
  }
}
