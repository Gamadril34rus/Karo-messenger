// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';

import 'lan_direct.dart';

/// Веб-заглушка: браузер не даёт сырых UDP/TCP сокетов, прямой режим
/// доступен в нативных сборках (Android / Windows / Linux / macOS / iOS).
class LanDirectTransportStub extends LanDirectTransport {
  LanDirectTransportStub() : super.protected();

  final _peers = StreamController<List<LanPeer>>.broadcast();
  final _messages = StreamController<LanDirectMessage>.broadcast();

  @override
  bool get isRunning => false;

  @override
  Stream<List<LanPeer>> get peers => _peers.stream;

  @override
  Stream<LanDirectMessage> get messages => _messages.stream;

  @override
  Future<void> start({required String userId, required String displayName}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<bool> sendTo(String peerId, String text) async => false;
}

/// Фабрика для lan_direct.dart (условный импорт подставит IO-версию).
LanDirectTransport create() => LanDirectTransportStub();
