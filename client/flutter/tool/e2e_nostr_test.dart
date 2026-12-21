// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// E2E-проверка интернет-связи (запускается вручную, НЕ в CI):
//   flutter test tool/e2e_nostr_test.dart
// Два собеседника (два ключа) обмениваются зашифрованным сообщением
// через реальные публичные Nostr-релеи.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:charo_messenger/core/nostr/bech32.dart' as b32;
import 'package:charo_messenger/core/nostr/bip340.dart' as bip;
import 'package:charo_messenger/core/nostr/nip04.dart' as nip04;
import 'package:charo_messenger/core/nostr/nostr_client.dart';
import 'package:charo_messenger/core/nostr/nostr_event.dart';
import 'package:charo_messenger/core/nostr/nostr_service.dart' show kNostrRelays;

void main() {
  test(
    'E2E: сообщение доставлено через интернет, E2EE подтверждено',
    () async {
      final alicePriv = bip.generateSecretKey();
      final bobPriv = bip.generateSecretKey();
      final alicePub = bip.publicKeyOf(alicePriv);
      final bobPub = bip.publicKeyOf(bobPriv);

      // Боб: подключается и подписывается на свои входящие
      final bobClient = NostrClient(kNostrRelays);
      final received = Completer<String>();
      final sub = bobClient.events.listen((event) async {
        if (event.kind != 4) return;
        try {
          final text = nip04.nip04Decrypt(event.content, bobPriv, alicePub);
          if (!received.isCompleted) received.complete(text);
        } catch (_) {}
      });
      await bobClient.connect();
      bobClient.subscribe([
        {
          'kinds': [4],
          '#p': [b32.bytesToHex(bobPub)],
          'limit': 5,
        }
      ]);
      await Future<void>.delayed(const Duration(seconds: 2));

      // Алиса: отправляет сообщение Бобу через релеи
      final aliceClient = NostrClient(kNostrRelays);
      await aliceClient.connect();
      final content = nip04.nip04Encrypt(
          'Привет из другого города! Работает без сервера.',
          alicePriv,
          bobPub);
      final event = NostrEvent(
        id: '',
        pubkey: b32.bytesToHex(alicePub),
        createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        kind: 4,
        tags: [
          ['p', b32.bytesToHex(bobPub)]
        ],
        content: content,
      );
      final accepted = await aliceClient.publish(event.signWith(alicePriv));
      // ignore: avoid_print
      print('релеев приняли событие: $accepted');

      final text = await received.future.timeout(const Duration(seconds: 25));
      await sub.cancel();
      await aliceClient.close();
      await bobClient.close();

      expect(text, 'Привет из другого города! Работает без сервера.');
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
