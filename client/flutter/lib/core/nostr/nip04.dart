// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// NIP-04: шифрованные личные сообщения Nostr — ECDH на secp256k1 + AES-256-CBC.
// Формат content: "<base64 шифртекста>?<base64 iv>".

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

final ECDomainParameters _params = ECDomainParameters('secp256k1');
// Модуль поля secp256k1: 2^256 − 2^32 − 977 (константа кривой)
final BigInt _p =
    BigInt.parse('FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F', radix: 16);
final ECPoint _G = _params.G!;

Uint8List _intTo32(BigInt v) {
  var h = v.toRadixString(16);
  if (h.length.isOdd) h = '0$h';
  h = h.padLeft(64, '0');
  return Uint8List.fromList([
    for (var i = 0; i < h.length; i += 2)
      int.parse(h.substring(i, i + 2), radix: 16)
  ]);
}

BigInt _bytesToInt(Uint8List b) =>
    BigInt.parse(b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(), radix: 16);

/// Декомпрессия x-only ключа → точка с чётным y (как в BIP340).
ECPoint? _liftX(Uint8List x32) {
  final x = _bytesToInt(x32);
  if (x >= _p) return null;
  final ySq = (x * x * x + BigInt.from(7)) % _p;
  final y = ySq.modPow((_p + BigInt.one) >> 2, _p);
  if ((y * y) % _p != ySq) return null;
  final yy = (y & BigInt.one) == BigInt.zero ? y : _p - y;
  return _params.curve.createPoint(x, yy)!;
}

/// Общий ключ ECDH: sha256(x-координата точки d·P) — по NIP-04.
Uint8List _sharedKey(Uint8List myPriv, Uint8List peerPub) {
  final P = _liftX(peerPub);
  if (P == null) throw ArgumentError('неверный публичный ключ');
  final d = _bytesToInt(myPriv);
  final shared = (P * d)!;
  return SHA256Digest().process(_intTo32(shared.x!.toBigInteger()!));
}

Uint8List _aesCbc(bool encrypt, Uint8List key, Uint8List iv, Uint8List data) {
  final padded = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
    ..init(
      encrypt,
      PaddedBlockCipherParameters(
          ParametersWithIV(KeyParameter(key), iv), null),
    );
  return padded.process(data);
}

/// Зашифровать текст для получателя peerPub (32 байта x-only).
String nip04Encrypt(String plaintext, Uint8List myPriv, Uint8List peerPub) {
  final key = _sharedKey(myPriv, peerPub);
  final iv = Uint8List.fromList(
      [for (var i = 0; i < 16; i++) Random.secure().nextInt(256)]);
  final ct = _aesCbc(true, key, iv, Uint8List.fromList(utf8.encode(plaintext)));
  return '${base64Encode(ct)}?${base64Encode(iv)}';
}

/// Расшифровать content от отправителя senderPub (32 байта).
String nip04Decrypt(String content, Uint8List myPriv, Uint8List senderPub) {
  final parts = content.split('?');
  if (parts.length != 2) throw const FormatException('неверный формат NIP-04');
  final ct = base64Decode(parts[0]);
  final iv = base64Decode(parts[1]);
  final key = _sharedKey(myPriv, senderPub);
  return utf8.decode(_aesCbc(false, key, iv, ct));
}
