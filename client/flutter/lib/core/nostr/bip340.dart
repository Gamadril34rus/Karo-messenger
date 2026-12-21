// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// BIP340: подписи Шнорра на secp256k1 (для Nostr-событий NIP-01).
// Реализация на pointycastle, проверяется официальными тест-векторами BIP340.
// ignore_for_file: non_constant_identifier_names

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

final ECDomainParameters _params = ECDomainParameters('secp256k1');
final BigInt _n = _params.n!;
// Модуль поля secp256k1: 2^256 − 2^32 − 977 (константа кривой)
final BigInt _p =
    BigInt.parse('FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F', radix: 16);
final ECPoint _G = _params.G!;

/// sha256 с префиксом-«тегом» (BIP340 tagged hash).
Uint8List _taggedHash(String tag, List<Uint8List> parts) {
  final t = SHA256Digest().process(Uint8List.fromList(utf8.encode(tag)));
  final acc = BytesBuilder()..add(t)..add(t);
  for (final p in parts) {
    acc.add(p);
  }
  return SHA256Digest().process(acc.toBytes());
}

BigInt _bytesToInt(Uint8List b) => BigInt.parse(bytesToHexStr(b), radix: 16);

Uint8List _intTo32(BigInt v) {
  var h = v.toRadixString(16);
  if (h.length.isOdd) h = '0$h';
  h = h.padLeft(64, '0');
  return Uint8List.fromList([
    for (var i = 0; i < h.length; i += 2)
      int.parse(h.substring(i, i + 2), radix: 16)
  ]);
}

String bytesToHexStr(Uint8List b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// Сгенерировать секретный ключ: 32 случайных байта, d ∈ [1, n-1].
Uint8List generateSecretKey() {
  final rnd = Random.secure();
  while (true) {
    final bytes = Uint8List.fromList([for (var i = 0; i < 32; i++) rnd.nextInt(256)]);
    final d = _bytesToInt(bytes);
    if (d > BigInt.zero && d < _n) return bytes;
  }
}

/// Публичный ключ (x-only, 32 байта) из секретного.
Uint8List publicKeyOf(Uint8List secretKey) {
  final d = _bytesToInt(secretKey);
  final P = _G * d;
  return _intTo32(P!.x!.toBigInteger()!);
}

/// Поднять x → точка (декомпрессия, y выбирается чётным по BIP340).
ECPoint? _liftX(Uint8List x32) {
  final x = _bytesToInt(x32);
  if (x >= _p) return null;
  final ySq = (x * x * x + BigInt.from(7)) % _p;
  final y = ySq.modPow((_p + BigInt.one) >> 2, _p);
  if ((y * y) % _p != ySq) return null;
  final yy = (y & BigInt.one) == BigInt.zero ? y : _p - y;
  return _params.curve.createPoint(x, yy)!;
}

bool _hasEvenY(ECPoint p) => (p.y!.toBigInteger()! & BigInt.one) == BigInt.zero;

/// Подписать 32-байтовое сообщение. aux — случайность для nonce
/// (по BIP340; при null используется случайная).
Uint8List schnorrSign(Uint8List msg, Uint8List secretKey, [Uint8List? aux]) {
  if (msg.length != 32) throw ArgumentError('msg должен быть 32 байта');
  final d0 = _bytesToInt(secretKey);
  if (d0 == BigInt.zero || d0 >= _n) throw ArgumentError('неверный ключ');
  final P = _G * d0;
  final px = _intTo32(P!.x!.toBigInteger()!);
  final d = _hasEvenY(P) ? d0 : _n - d0;

  final a = aux ??
      Uint8List.fromList(
          [for (var i = 0; i < 32; i++) Random.secure().nextInt(256)]);
  // t = d (с учётом негирования) XOR хэш(aux)
  final t = d ^ _bytesToInt(_taggedHash('BIP0340/aux', [a]));
  final rand = _taggedHash('BIP0340/nonce', [_intTo32(t), px, msg]);
  var k0 = _bytesToInt(rand) % _n;
  if (k0 == BigInt.zero) throw StateError('нулевой nonce');
  final R = _G * k0;
  final k = _hasEvenY(R!) ? k0 : _n - k0;
  final rx = _intTo32(R.x!.toBigInteger()!);
  final e = _bytesToInt(_taggedHash('BIP0340/challenge', [rx, px, msg])) % _n;
  final sig = BytesBuilder()
    ..add(rx)
    ..add(_intTo32((k + e * d) % _n));
  return sig.toBytes();
}

/// Проверить подпись (64 байта) сообщения от pubkey (32 байта).
bool schnorrVerify(Uint8List msg, Uint8List pubkey, Uint8List sig) {
  if (msg.length != 32 || pubkey.length != 32 || sig.length != 64) {
    return false;
  }
  final P = _liftX(pubkey);
  if (P == null) return false;
  final r = _bytesToInt(Uint8List.sublistView(sig, 0, 32));
  final s = _bytesToInt(Uint8List.sublistView(sig, 32, 64));
  if (r >= _p || s >= _n) return false;
  final e = _bytesToInt(_taggedHash('BIP0340/challenge', [
    Uint8List.sublistView(sig, 0, 32),
    pubkey,
    msg,
  ])) % _n;
  final R = ((_G * s)! - (P * e)!)!;
  // По BIP340 подпись не считается, если y у R нечётный
  if (R.isInfinity || !_hasEvenY(R) || R.x!.toBigInteger() != r) {
    return false;
  }
  return true;
}
