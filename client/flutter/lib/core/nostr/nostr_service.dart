// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Интернет-связь без сервера: ЧАРО поверх публичной сети Nostr-релеев.
//
// Собственный сервер не нужен: идентичность — ключи на устройстве,
// транспорт — бесплатные публичные релеи сообщества ( redundancy —
// несколько релеев сразу), сообщения шифруются NIP-04 (E2EE).
// Позволяет переписываться через интернет с любым городом/страной.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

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

  /// Эфемерное событие «прочитано» (read receipt): получатель шлёт
  /// его при открытии чата, отправитель по нему ставит «зелёные
  /// галочки». Тоже NIP-16 (20000-22999 = ephemeral).
  static const _readKind = 20005;

  final _messages = StreamController<NostrDirectMessage>.broadcast();
  final _sendFailures = StreamController<String>.broadcast();
  final _typing = StreamController<String>.broadcast();

  /// «Прочитано» от собеседника: npub адресата, чей бэклог я прочёл.
  final _readReceipts = StreamController<String>.broadcast();

  /// Входящие сообщения (E2EE расшифрованы).
  Stream<NostrDirectMessage> get messages => _messages.stream;

  /// Неудачные отправки (адрес собеседника как в chatId) — для отклика UI.
  Stream<String> get sendFailures => _sendFailures.stream;

  /// Кто сейчас печатает (npub отправителя) — для индикатора в чате.
  Stream<String> get typing => _typing.stream;

  /// «Прочитано» (npub собеседника): он открыл наш чат — мои
  /// исходящие в переписке с ним можно помечать зелёными галочками.
  Stream<String> get readReceipts => _readReceipts.stream;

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
  Future<void>? _starting;

  /// Конкурентные вызовы (auth-check + enter() при входе) раньше создавали
  /// два клиента и по два сокета на релей; теперь — один общий Future.
  Future<void> start() => _starting ??= _startGuarded();

  Future<void> _startGuarded() async {
    try {
      await _startInternal();
    } catch (e) {
      _starting = null; // неудачу не кэшируем: следующий вызов повторит
      rethrow;
    }
  }

  Future<void> _startInternal() async {
    if (isReady) return;

    // повторный старт (после stop): подчистить прошлые ресурсы
    final oldSub = _sub;
    final oldClient = _client;
    if (oldSub != null || oldClient != null) {
      await oldSub?.cancel();
      await oldClient?.close();
      _sub = null;
      _client = null;
    }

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
    // Плюс эфемерные «печатает…» (kind 20004) и «прочитано» (20005).
    client.subscribe([
      {
        'kinds': [4, _typingKind, _readKind],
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
    if (event.kind == _readKind) {
      // Собеседник открыл наш чат: его входящие прочитаны. Для нас это
      // сигнал, что наши исходящие у него на экране — «зелёные галочки».
      _readReceipts.add(b32.npubEncode(b32.hexToBytes(event.pubkey)));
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

  /// Отправить «прочитано» (эфемерное kind 20005). Получатель шлёт при
  /// открытии чата; не чаще раза в 5 секунд на адрес, чтобы не спамить
  /// релеи при возвратах назад-вперёд.
  final Map<String, DateTime> _lastReadSent = {};

  Future<void> sendRead(String npubOrHex) async {
    final peerHex = _peerHex(npubOrHex);
    if (peerHex == null) return;
    final last = _lastReadSent[peerHex];
    final now = DateTime.now();
    if (last != null && now.difference(last).inSeconds < 5) return;
    _lastReadSent[peerHex] = now;
    await _publishEphemeral(peerHex, _readKind, 'r');
  }

  Future<void> sendTyping(String npubOrHex) async {
    final now = DateTime.now();
    if (now.difference(_lastTypingSent).inSeconds < 3) return;
    _lastTypingSent = now;
    final peerHex = _peerHex(npubOrHex);
    if (peerHex == null) return;
    await _publishEphemeral(peerHex, _typingKind, 't');
  }

  /// hex-ключ адресата из npub1… или hex; null — если сервис не готов.
  String? _peerHex(String npubOrHex) {
    if (_client == null || _priv == null || _pubHex == null) return null;
    try {
      final raw = npubOrHex.trim();
      final peer = raw.startsWith('npub1')
          ? b32.npubDecode(raw)
          : b32.hexToBytes(raw);
      return b32.bytesToHex(peer);
    } catch (_) {
      return null;
    }
  }

  /// Опубликовать эфемерное событие (typing / read receipt).
  Future<void> _publishEphemeral(String peerHex, int kind, String content) async {
    final client = _client;
    final priv = _priv;
    if (client == null || priv == null || _pubHex == null) return;
    try {
      final event = NostrEvent(
        id: '',
        pubkey: _pubHex!,
        createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        kind: kind,
        tags: [
          ['p', peerHex]
        ],
        content: content,
      );
      client.publish(event.signWith(priv));
    } catch (_) {
      // эфемерные события — не критичная функция, молчим при сбое
    }
  }

  /// Остановить сервис (при выходе из аккаунта).
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    await _client?.close();
    _client = null;
    _pubHex = null;
    // Сбрасываем и guard старта: иначе после logout→login start()
    // возвращал ЗАВЕРШЁННЫЙ future прошлого запуска и сервис оставался
    // мёртвым (входящие не приходили, publish терялся) до перезагрузки.
    _starting = null;
  }

  // ── Каталог телефонов «кто уже в ЧАРО» ───────────────────────────
  // Сервера нет, поэтому каталог живёт на тех же Nostr-релеях:
  // каждый пользователь публикует заменяемое событие kind 10005 с тегом
  // t = хеш своего номера. Кто-то ищет человека по номеру — запрашивает
  // события по этому тегу и получает публичный ключ автора. Номер в
  // открытом виде не светится: только sha256 от нормализованных цифр
  // с доменным префиксом (защита от тривиального перебора).

  static const _phoneDirKind = 10005;

  /// Хеш номера телефона для каталога (E.164-цифры + доменный префикс).
  static String phoneHash(String phone) {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    final bytes =
        SHA256Digest().process(Uint8List.fromList(utf8.encode('charo:dir:v1:$digits')));
    return bytes
        .map((x) => x.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  /// Опубликовать свой номер в каталоге: по нему вас найдут знакомые.
  /// Заменяемое событие (тег d) — новый каталог затирает старый.
  Future<void> publishPhoneDirectory(String phone, {String name = ''}) async {
    final client = _client;
    final priv = _priv;
    if (client == null || priv == null || _pubHex == null) return;
    if (phone.replaceAll(RegExp(r'\D'), '').length < 8) return;
    try {
      final event = NostrEvent(
        id: '',
        pubkey: _pubHex!,
        createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        kind: _phoneDirKind,
        tags: [
          ['t', phoneHash(phone)],
          ['d', 'charo-phone-dir'],
        ],
        content: name,
      );
      await client.publish(event.signWith(priv));
    } catch (e) {
      logger.w('Nostr: публикация каталога не удалась: $e');
    }
  }

  /// Найти пользователя ЧАРО по номеру телефона через каталог.
  /// Ждём ответа релеев до [timeout]; null — не нашли (можно звать).
  Future<NostrDirectoryEntry?> lookupPhone(String phone,
      {Duration timeout = const Duration(seconds: 4)}) async {
    final client = _client;
    if (client == null) return null;
    final hash = phoneHash(phone);
    final subId = client.subscribe([
      {
        'kinds': [_phoneDirKind],
        '#t': [hash],
        'limit': 5,
      }
    ]);
    try {
      final event = await client.events
          .where((e) =>
              e.kind == _phoneDirKind &&
              e.tags.any((t) => t.length > 1 && t[0] == 't' && t[1] == hash))
          .first
          .timeout(timeout);
      return NostrDirectoryEntry(
        npub: b32.npubEncode(b32.hexToBytes(event.pubkey)),
        name: event.content,
      );
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    } finally {
      client.unsubscribe(subId);
    }
  }
}

/// Найденный по номеру пользователь каталога ЧАРО.
class NostrDirectoryEntry {
  final String npub;
  final String name;

  const NostrDirectoryEntry({required this.npub, required this.name});
}
