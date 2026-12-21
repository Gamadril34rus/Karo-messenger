// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Bech32 (BIP-173) для Nostr-адресов NIP-19: npub1…/nsec1…/note1…
// Без внешних зависимостей — чистый Dart.
// ignore_for_file: constant_identifier_names

import 'dart:typed_data';

const String _CHARSET = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';
const int _BECH32 = 1; // константа контрольной суммы (не bech32m)

int _polymod(List<int> values) {
  const List<int> gen = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa,
    0x3d4233dd, 0x2a1462b3];
  var chk = 1;
  for (final v in values) {
    final b = chk >> 25;
    chk = ((chk & 0x1ffffff) << 5) ^ v;
    for (var i = 0; i < 5; i++) {
      if ((b >> i) & 1 == 1) chk ^= gen[i];
    }
  }
  return chk;
}

List<int> _hrpExpand(String hrp) {
  final out = <int>[];
  for (final c in hrp.codeUnits) {
    out.add(c >> 5);
  }
  out.add(0);
  for (final c in hrp.codeUnits) {
    out.add(c & 31);
  }
  return out;
}

/// Перекодировка бит: 8↔5 (bech32).
Uint8List _convertBits(
    List<int> data, int fromBits, int toBits, bool pad) {
  var acc = 0;
  var bits = 0;
  final ret = <int>[];
  final maxv = (1 << toBits) - 1;
  for (final value in data) {
    if (value < 0 || (value >> fromBits) != 0) {
      throw const FormatException('недопустимое значение в данных');
    }
    acc = (acc << fromBits) | value;
    bits += fromBits;
    while (bits >= toBits) {
      bits -= toBits;
      ret.add((acc >> bits) & maxv);
    }
  }
  if (pad) {
    if (bits > 0) ret.add((acc << (toBits - bits)) & maxv);
  } else if (bits >= fromBits || ((acc << (toBits - bits)) & maxv) != 0) {
    throw const FormatException('некорректный паддинг');
  }
  return Uint8List.fromList(ret);
}

/// Закодировать данные как bech32-строку с заданным префиксом (hrp).
String bech32Encode(String hrp, Uint8List data) {
  final converted = _convertBits(data, 8, 5, true);
  final values = [..._hrpExpand(hrp), ...converted];
  final polymodInput = [...values, 0, 0, 0, 0, 0, 0];
  final chk = _polymod(polymodInput) ^ _BECH32;
  final checksum = [
    for (var i = 0; i < 6; i++) (chk >> (5 * (5 - i))) & 31
  ];
  final sb = StringBuffer('$hrp' '1');
  for (final v in [...converted, ...checksum]) {
    sb.write(_CHARSET[v]);
  }
  return sb.toString();
}

/// Декодировать bech32-строку: возвращает (hrp, данные 8-бит).
MapEntry<String, Uint8List> bech32Decode(String s) {
  if (s.length > 90) throw const FormatException('слишком длинная строка');
  final lower = s.toLowerCase();
  if (s != lower && s != s.toUpperCase()) {
    throw const FormatException('смешанный регистр');
  }
  final pos = lower.lastIndexOf('1');
  if (pos < 1 || pos + 7 > lower.length) {
    throw const FormatException('нет разделителя hrp');
  }
  final hrp = lower.substring(0, pos);
  final dataPart = lower.substring(pos + 1);
  final data = <int>[];
  for (final c in dataPart.codeUnits) {
    final idx = _CHARSET.indexOf(String.fromCharCode(c));
    if (idx < 0) throw const FormatException('недопустимый символ');
    data.add(idx);
  }
  final checksum = data.sublist(data.length - 6);
  final values = [..._hrpExpand(hrp), ...data];
  if (_polymod(values) != _BECH32) {
    throw const FormatException('контрольная сумма не сходится');
  }
  final payload = data.sublist(0, data.length - 6);
  return MapEntry(hrp, _convertBits(payload, 5, 8, false));
}

// ─── NIP-19: NPUB / NSEC ─────────────────────────────────────────────

/// Публичный ключ (32 байта, hex) → npub1…
String npubEncode(Uint8List pubkey) => bech32Encode('npub', pubkey);

/// nsec1… → секретный ключ (32 байта)
Uint8List nsecDecode(String nsec) {
  final e = bech32Decode(nsec);
  if (e.key != 'nsec') throw const FormatException('ожидался nsec');
  return e.value;
}

/// npub1… → публичный ключ (32 байта)
Uint8List npubDecode(String npub) {
  final e = bech32Decode(npub);
  if (e.key != 'npub') throw const FormatException('ожидался npub');
  return e.value;
}

/// hex → байты (для ключей из JSON релеев).
Uint8List hexToBytes(String hex) {
  if (hex.length % 2 != 0) throw const FormatException('нечётная длина hex');
  final out = BytesBuilder();
  for (var i = 0; i < hex.length; i += 2) {
    out.addByte(int.parse(hex.substring(i, i + 2), radix: 16));
  }
  return out.toBytes();
}

/// байты → hex нижним регистром.
String bytesToHex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
