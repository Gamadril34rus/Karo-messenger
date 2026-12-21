// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Диагностика доступности релеев (запуск вручную):
//   flutter test tool/relay_probe_test.dart
import 'package:flutter_test/flutter_test.dart';

import 'package:charo_messenger/core/nostr/nostr_client.dart';
import 'package:charo_messenger/core/nostr/nostr_service.dart' show kNostrRelays;

void main() {
  test('диагностика релеев', () async {
    for (final url in kNostrRelays) {
      final relay = NostrRelay(url);
      try {
        await relay.connect();
        // ignore: avoid_print
        print('ОК   $url');
        await relay.close();
      } catch (e) {
        // ignore: avoid_print
        print('FAIL $url — $e');
      }
    }
  }, timeout: const Timeout(Duration(seconds: 60)));
}
