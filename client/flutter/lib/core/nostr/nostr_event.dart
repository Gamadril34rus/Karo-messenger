// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// NIP-01: событие Nostr — id = sha256 сериализации, подпись BIP340.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'bip340.dart' as bip;

/// Событие Nostr. id вычисляется из полей, sig — подпись Шнорра.
class NostrEvent {
  final String id;
  final String pubkey; // hex
  final int createdAt; // unix-секунды
  final int kind;
  final List<List<String>> tags;
  final String content;

  const NostrEvent({
    required this.id,
    required this.pubkey,
    required this.createdAt,
    required this.kind,
    required this.tags,
    required this.content,
  });

  /// Сериализация для вычисления id:
  /// [0, <pubkey>, <created_at>, <kind>, <tags>, <content>]
  List<dynamic> get serialization =>
      [0, pubkey, createdAt, kind, tags, content];

  Map<String, dynamic> toJson() => {
        'id': id,
        'pubkey': pubkey,
        'created_at': createdAt,
        'kind': kind,
        'tags': tags,
        'content': content,
      };

  /// Подписать событие секретным ключом (32 байта) — возвращает полную копию
  /// события с id и sig.
  Map<String, dynamic> signWith(Uint8List secretKey, {String? sig}) {
    final idBytes =
        SHA256Digest().process(Uint8List.fromList(utf8.encode(jsonEncode(serialization))));
    final id = bip.bytesToHexStr(idBytes);
    final eventSig = sig ?? bip.bytesToHexStr(
        bip.schnorrSign(idBytes, secretKey));
    return {
      'id': id,
      'pubkey': pubkey,
      'created_at': createdAt,
      'kind': kind,
      'tags': tags,
      'content': content,
      'sig': eventSig,
    };
  }

  factory NostrEvent.fromJson(Map<String, dynamic> j) => NostrEvent(
        id: j['id'] as String,
        pubkey: j['pubkey'] as String,
        createdAt: (j['created_at'] as num).toInt(),
        kind: (j['kind'] as num).toInt(),
        tags: (j['tags'] as List)
            .map((t) => (t as List).map((e) => e.toString()).toList())
            .toList(),
        content: j['content'] as String,
      );
}
