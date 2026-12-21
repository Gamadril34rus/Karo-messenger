// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Официальные тест-векторы: BIP340 (Шнорр), NIP-01 (id события),
// bech32/npub (NIP-19), NIP-04 (E2EE раунд-трип).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

import 'package:charo_messenger/core/nostr/bech32.dart' as b32;
import 'package:charo_messenger/core/nostr/bip340.dart' as bip;
import 'package:charo_messenger/core/nostr/nip04.dart' as nip04;
import 'package:charo_messenger/core/nostr/nostr_event.dart';

Uint8List h(String hex) => b32.hexToBytes(hex);
String hx(Uint8List b) => b32.bytesToHex(b);

void main() {
  group('BIP340: официальные векторы (все должны проходить)', () {
    // https://github.com/bitcoin/bips/blob/master/bip-0340/test-vectors.csv
    test('vector 0 — базовая подпись и проверка', () {
      final seckey = h(
          '0000000000000000000000000000000000000000000000000000000000000003');
      final pubkey = h(
          'F9308A019258C31049344F85F89D5229B531C845836F99B08601F113BCE036F9');
      final msg = h(
          '0000000000000000000000000000000000000000000000000000000000000000');
      final aux = h(
          '0000000000000000000000000000000000000000000000000000000000000000');
      final sig = h(
          'E907831F80848D1069A5371B402410364BDF1C5F8307B0084C55F1CE2DCA8215'
          '25F66A4A85EA8B71E482A74F382D2CE5EBEEE8FDB2172F477DF4900D310536C0');

      expect(hx(bip.publicKeyOf(seckey)), hx(pubkey));

      final signed = bip.schnorrSign(msg, seckey, aux);
      expect(hx(signed), hx(sig), reason: 'подпись должна совпасть с вектором');
      expect(bip.schnorrVerify(msg, pubkey, sig), isTrue);
    });

    test('vector 1 — ненулевые aux и msg', () {
      final seckey = h(
          'B7E151628AED2A6ABF7158809CF4F3C762E7160F38B4DA56A784D9045190CFEF');
      final msg = h(
          '243F6A8885A308D313198A2E03707344A4093822299F31D0082EFA98EC4E6C89');
      final aux = h(
          '0000000000000000000000000000000000000000000000000000000000000001');
      final sig = h(
          '6896BD60EEAE296DB48A229FF71DFE071BDE413E6D43F917DC8DCF8C78DE3341'
          '8906D11AC976ABCCB20B091292BFF4EA897EFCB639EA871CFA95F6DE339E4B0A');

      final signed = bip.schnorrSign(msg, seckey, aux);
      expect(hx(signed), hx(sig));
      expect(bip.schnorrVerify(msg, bip.publicKeyOf(seckey), sig), isTrue);
    });

    test('vector 3 — msg = FF…FF (не редуцируется по модулю)', () {
      final seckey = h(
          '0B432B2677937381AEF05BB02A66ECD012773062CF3FA2549E44F58ED2401710');
      final msg = h(
          'FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF');
      final aux = h(
          'FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF');
      final sig = h(
          '7EB0509757E246F19449885651611CB965ECC1A187DD51B64FDA1EDC9637D5EC'
          '97582B9CB13DB3933705B32BA982AF5AF25FD78881EBB32771FC5922EFC66EA3');
      final signed = bip.schnorrSign(msg, seckey, aux);
      expect(hx(signed), hx(sig));
      expect(bip.schnorrVerify(msg, bip.publicKeyOf(seckey), sig), isTrue);
    });

    test('verify отклоняет изменённую подпись', () {
      final seckey = bip.generateSecretKey();
      final msg = SHA256Digest()
          .process(Uint8List.fromList(utf8.encode('тест')));
      final sig = bip.schnorrSign(msg, seckey);
      expect(bip.schnorrVerify(msg, bip.publicKeyOf(seckey), sig), isTrue);
      // портим последний байт
      final broken = Uint8List.fromList(sig);
      broken[63] ^= 0x01;
      expect(bip.schnorrVerify(msg, bip.publicKeyOf(seckey), broken), isFalse);
      // чужой ключ
      final other = bip.generateSecretKey();
      expect(
          bip.schnorrVerify(msg, bip.publicKeyOf(other), sig), isFalse);
    });
  });

  group('bech32 / NIP-19 npub', () {
    test('известный вектор: npub ↔ hex', () {
      const npub =
          'npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6';
      final decoded = b32.npubDecode(npub);
      expect(
          hx(decoded),
          '3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d');
      expect(b32.npubEncode(decoded), npub);
    });

    test('некорректная контрольная сумма отклоняется', () {
      expect(() => b32.npubDecode('npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8'
          'j4s3evf6u64th6gkwsyjh6w8'), // последняя буква изменена
          throwsFormatException);
    });
  });

  group('NIP-01: id события', () {
    test('id = sha256 сериализации, подпись подтверждает', () {
      final ev = const NostrEvent(
        id: '',
        pubkey:
            '79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798',
        createdAt: 1672174005,
        kind: 1,
        tags: [
          ['e', '3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d'],
          ['p', 'd7dd5a2ba1c1a1c1a1c1a1c1a1c1a1c1a1c1a1c1a1c1a1c1a1c1a1c1a1c1'],
        ],
        content: 'hello world',
      );
      final seckey = bip.generateSecretKey();
      final signed = ev.signWith(seckey);

      // Независимый пересчёт id прямо из сериализации
      final expectedId = hx(SHA256Digest().process(Uint8List.fromList(
          utf8.encode(
              jsonEncode([0, ev.pubkey, ev.createdAt, ev.kind, ev.tags, ev.content])))));
      expect(signed['id'], expectedId,
          reason: 'id события должен равняться sha256 сериализации');

      // Подпись валидна над именно этим id
      expect(
          bip.schnorrVerify(b32.hexToBytes(signed['id'] as String),
              bip.publicKeyOf(seckey), b32.hexToBytes(signed['sig'] as String)),
          isTrue);
    });
  });

  group('NIP-04: E2EE раунд-трип', () {
    test('шифрование расшифровывается у получателя', () {
      final alice = bip.generateSecretKey();
      final bob = bip.generateSecretKey();
      final ct = nip04.nip04Encrypt(
          'Привет из другого города! 🔒', alice, bip.publicKeyOf(bob));
      expect(ct.contains('?'), isTrue);
      final pt =
          nip04.nip04Decrypt(ct, bob, bip.publicKeyOf(alice));
      expect(pt, 'Привет из другого города! 🔒');
    });

    test('симметрия: обе стороны читают', () {
      final a = bip.generateSecretKey();
      final b = bip.generateSecretKey();
      final toB = nip04.nip04Encrypt('ping', a, bip.publicKeyOf(b));
      final toA = nip04.nip04Encrypt('pong', b, bip.publicKeyOf(a));
      expect(nip04.nip04Decrypt(toB, b, bip.publicKeyOf(a)), 'ping');
      expect(nip04.nip04Decrypt(toA, a, bip.publicKeyOf(b)), 'pong');
    });
  });
}
