// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.

/// Прямой режим ЧАРО: обмен сообщениями между устройствами напрямую,
/// без сервера (одна Wi-Fi сеть / локальная сеть).
///
/// UDP-broadcast discovery находит соседей, сообщения идут по TCP
/// от устройства к устройству. На вебе платформа не даёт сырых сокетов —
/// там транспорт бездействует (автономный локальный режим остаётся).
library;

import 'lan_direct_stub.dart'
    if (dart.library.io)
        'lan_direct_io.dart'
    as impl;

/// Устройство, найденное рядом (та же сеть).
class LanPeer {
  final String id;
  final String name;
  final String host;
  final int port;
  final DateTime lastSeen;

  const LanPeer({
    required this.id,
    required this.name,
    required this.host,
    required this.port,
    required this.lastSeen,
  });

  LanPeer copyWith({DateTime? lastSeen}) => LanPeer(
        id: id,
        name: name,
        host: host,
        port: port,
        lastSeen: lastSeen ?? this.lastSeen,
      );

  @override
  bool operator ==(Object other) => other is LanPeer && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Сообщение, полученное напрямую от соседнего устройства.
class LanDirectMessage {
  final String fromId;
  final String fromName;
  final String text;
  final DateTime at;

  const LanDirectMessage({
    required this.fromId,
    required this.fromName,
    required this.text,
    required this.at,
  });
}

/// Транспорт прямого режима. Реализация — в lan_direct_io.dart (нативные
/// платформы), на вебе — нетоп-заглушка.
abstract class LanDirectTransport {
  LanDirectTransport.protected();

  static LanDirectTransport? _instance;
  static LanDirectTransport get instance => _instance ??= impl.create();

  /// Идёт ли поиск соседей.
  bool get isRunning;

  /// Поток найденных устройств (текущий список при каждом изменении).
  Stream<List<LanPeer>> get peers;

  /// Входящие сообщения напрямую от соседей.
  Stream<LanDirectMessage> get messages;

  /// Запустить поиск соседей и приём сообщений.
  Future<void> start({required String userId, required String displayName});

  /// Остановить транспорт.
  Future<void> stop();

  /// Отправить сообщение устройству по его id (напрямую, по TCP).
  Future<bool> sendTo(String peerId, String text);
}
