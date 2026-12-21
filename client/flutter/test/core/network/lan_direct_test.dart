// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:charo_messenger/core/network/lan_direct.dart';
import 'package:charo_messenger/core/network/lan_direct_io.dart';

/// Протокол прямого режима: два транспорта на loopback находят друг друга
/// (UDP-биконы) и обмениваются сообщениями напрямую (TCP).
void main() {
  late LanDirectTransportImpl alice;
  late LanDirectTransportImpl bob;

  setUp(() {
    alice = LanDirectTransportImpl.test(
      listenPort: 45701,
      beaconPort: 45702,
      beaconAddress: InternetAddress.loopbackIPv4,
    );
    bob = LanDirectTransportImpl.test(
      listenPort: 45702,
      beaconPort: 45701,
      beaconAddress: InternetAddress.loopbackIPv4,
    );
  });

  tearDown(() async {
    await alice.stop();
    await bob.stop();
  });

  test('транспорты находят друг друга по UDP-биконам', () async {
    await alice.start(userId: 'alice', displayName: 'Алиса');
    await bob.start(userId: 'bob', displayName: 'Боб');

    // Бикон ходит каждые 2.5 с — ждём открытия
    final found = await alice.peers
        .where((list) => list.any((p) => p.id == 'bob'))
        .first
        .timeout(const Duration(seconds: 6));

    final peer = found.firstWhere((p) => p.id == 'bob');
    expect(peer.name, 'Боб');
    expect(peer.port, greaterThan(0));
    expect(alice.isRunning, isTrue);
  });

  test('сообщение уходит напрямую по TCP и приходит собеседнику', () async {
    await alice.start(userId: 'alice', displayName: 'Алиса');
    await bob.start(userId: 'bob', displayName: 'Боб');

    // Ждём, пока Алиса увидит Боба
    await alice.peers
        .where((list) => list.any((p) => p.id == 'bob'))
        .first
        .timeout(const Duration(seconds: 6));

    final sent = await alice.sendTo('bob', 'привет напрямую!');
    expect(sent, isTrue);

    final msg = await bob.messages.first.timeout(const Duration(seconds: 4));
    expect(msg.fromId, 'alice');
    expect(msg.fromName, 'Алиса');
    expect(msg.text, 'привет напрямую!');
  });

  test('sendTo возвращает false для неизвестного устройства', () async {
    await alice.start(userId: 'alice', displayName: 'Алиса');
    expect(await alice.sendTo('ghost', 'текст'), isFalse);
  });

  test('биконы соседей не проходят по чужому id', () async {
    await alice.start(userId: 'alice', displayName: 'Алиса');
    // Собственный бикон не должен создать «соседа-самого-себя»;
    // если событий не было — считаем список пустым
    final peers = await alice.peers.first
        .timeout(const Duration(seconds: 1), onTimeout: () => const <LanPeer>[]);
    expect(peers.where((p) => p.id == 'alice'), isEmpty);
  });
}
