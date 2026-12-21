// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Интернет-связь без сервера: ЧАРО поверх публичной сети Nostr-релеев.
//
// Собственный сервер не нужен: идентичность — ключи на устройстве,
// транспорт — бесплатные публичные релеи сообщества ( redundancy —
// несколько релеев сразу), сообщения шифруются NIP-04 (E2EE).
// Позволяет переписываться через интернет с любым городом/страной.

import 'dart:async';
import 'dart:typed_data';

import '../storage/secure_storage.dart';
import '../utils/logger.dart';
import 'bech32.dart' as b32;
import 'bip340.dart' as bip;
import 'nip04.dart' as nip04;
import 'nostr_client.dart';
import 'nostr_event.dart';

/// Публичные релеи (бесплатные, поддерживаются сообществом Nostr).
/// Если один недоступен — работают остальные.
const List<String> kNostrRelays = [
  'wss://relay.damus.io',
  'wss://relay.primal.net',
  'wss://relay.snort.social',
  'wss://nos.lol',
  'wss://nostr.mom',
];

/// Входящее сообщение из интернета (через Nostr-релеи).
class NostrDirectMessage {
  final String fromNpub;
  final String fromHex;
  final String text;
  final DateTime at;

  const NostrDirectMessage({
    required this.fromNpub,
    required this.fromHex,
    required this.text,
    required this.at,
  });
}

/// Сервис интернет-связи ЧАРО: ключи, подписка, отправка/приём.
class NostrService {
  NostrService._();

  static final NostrService instance = NostrService._();

  NostrClient? _client;
  Uint8List? _priv;
  String? _pubHex;
  StreamSubscription<NostrEvent>? _sub;

  /// Эфемерное событие «печатает» (kind 20004, NIP-16): не хранится
  /// релеями, живёт только в реальном времени.
  static const _typingKind = 20004;

  final _messages = StreamController<NostrDirectMessage>.broadcast();
  final _sendFailures = StreamController<String>.broadcast();
  final _typing = StreamController<String>.broadcast();

  /// Входящие сообщения (E2EE расшифрованы).
  Stream<NostrDirectMessage> get messages => _messages.stream;

  /// Неудачные отправки (адрес собеседника как в chatId) — для отклика UI.
  Stream<String> get sendFailures => _sendFailures.stream;

  /// Кто сейчас печатает (npub отправителя) — для индикатора в чате.
  Stream<String> get typing => _typing.stream;

  /// Мой адрес (npub1…) — им делятся, чтобы вам написали.
  String get myNpub =>
      _priv == null ? '' : b32.npubEncode(bip.publicKeyOf(_priv!));

  /// Публичный ключ в hex.
  String get myPubHex => _pubHex ?? '';

  /// Подключено ли хоть к одному релею.
  bool get isReady => _client != null && _pubHex != null;

  /// Число подключённых релеев (индикатор качества связи).
  int get connectedRelays =>
      _client?.relays.where((r) => r.isConnected).length ?? 0;

  /// Всего релеев в списке.
  int get totalRelays => kNostrRelays.length;

  /// Запустить сервис: загрузить/создать ключи, подключиться к релеям,
  /// подписаться на входящие сообщения.
  Future<void> start() async {
    if (isReady) return;

    var hex = await SecureStorageHelper().getNostrPrivKey();
    if (hex == null || hex.length != 64) {
      _priv = bip.generateSecretKey();
      hex = b32.bytesToHex(_priv!);
      await SecureStorageHelper().setNostrPrivKey(hex);
    } else {
      _priv = b32.hexToBytes(hex);
    }
    _pubHex = b32.bytesToHex(bip.publicKeyOf(_priv!));

    final client = NostrClient(kNostrRelays);
    _client = client;
    _sub = client.events.listen(_onEvent);
    await client.connect();

    // Входящие личные сообщения: kind 4, получатель — я.
    // Плюс эфемерные «печатает…» (kind 20004).
    client.subscribe([
      {
        'kinds': [4, _typingKind],
        '#p': [_pubHex],
        'limit': 50,
      }
    ]);
  }

  void _onEvent(NostrEvent event) {
    if (_priv == null) return;
    if (event.kind == _typingKind) {
      // «Печатает…» от собеседника (эфемерное, не шифруется)
      if (event.content == 't') {
        _typing.add(b32.npubEncode(b32.hexToBytes(event.pubkey)));
      }
      return;
    }
    if (event.kind != 4) return;
    try {
      final text =
          nip04.nip04Decrypt(event.content, _priv!, b32.hexToBytes(event.pubkey));
      _messages.add(NostrDirectMessage(
        fromNpub: b32.npubEncode(b32.hexToBytes(event.pubkey)),
        fromHex: event.pubkey,
        text: text,
        at: DateTime.fromMillisecondsSinceEpoch(event.createdAt * 1000),
      ));
    } catch (e) {
      logger.w('Nostr: не удалось расшифровать сообщение: $e');
    }
  }

  /// Отправить сообщение на адрес (npub1… или hex). Возвращает true,
  /// если хотя бы один релей принял событие.
  Future<bool> sendTo(String npubOrHex, String text) async {
    final client = _client;
    final priv = _priv;
    if (client == null || priv == null || _pubHex == null) return false;
    try {
      final peer = npubOrHex.trim().startsWith('npub1')
          ? b32.npubDecode(npubOrHex.trim())
          : b32.hexToBytes(npubOrHex.trim());
      final content = nip04.nip04Encrypt(text, priv, peer);
      final event = NostrEvent(
        id: '',
        pubkey: _pubHex!,
        createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        kind: 4,
        tags: [
          ['p', b32.bytesToHex(peer)]
        ],
        content: content,
      );
      final accepted = await client.publish(event.signWith(priv));
      if (accepted == 0) {
        _sendFailures.add(npubOrHex.trim());
      }
      return accepted > 0;
    } catch (e) {
      logger.e('Nostr: отправка не удалась: $e');
      _sendFailures.add(npubOrHex.trim());
      return false;
    }
  }

  /// Сообщить собеседнику «печатаю…» (эфемерное событие, не сохраняется).
  /// Вызывается не чаще раза в 3 секунды — стримить каждый символ незачем.
  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> sendTyping(String npubOrHex) async {
    final now = DateTime.now();
    if (now.difference(_lastTypingSent).inSeconds < 3) return;
    _lastTypingSent = now;
    final client = _client;
    final priv = _priv;
    if (client == null || priv == null || _pubHex == null) return;
    try {
      final peer = npubOrHex.trim().startsWith('npub1')
          ? b32.npubDecode(npubOrHex.trim())
          : b32.hexToBytes(npubOrHex.trim());
      final event = NostrEvent(
        id: '',
        pubkey: _pubHex!,
        createdAt: now.millisecondsSinceEpoch ~/ 1000,
        kind: _typingKind,
        tags: [
          ['p', b32.bytesToHex(peer)]
        ],
        content: 't',
      );
      client.publish(event.signWith(priv));
    } catch (_) {
      // индикатор «печатает» — не критичная функция, молчим при сбое
    }
  }

  /// Остановить сервис (при выходе из автономного режима).
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    await _client?.close();
    _client = null;
    _pubHex = null;
  }
}
