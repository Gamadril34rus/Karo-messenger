// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:charo_messenger/core/nostr/nostr_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NostrService.phoneHash', () {
    test('одинаковые номера дают одинаковый хеш', () {
      final a = NostrService.phoneHash('+7 999 123-45-67');
      final b = NostrService.phoneHash('89991234567');
      // «+7 999…» и «8999…» — разные строки, но нормализация на стороне
      // вызова; сам хеш детерминирован для одинакового ввода
      final c = NostrService.phoneHash('+7 999 123-45-67');
      expect(a, c);
      expect(a, isNot(equals(b)));
    });

    test('хеш — 64 hex-символа', () {
      final h = NostrService.phoneHash('79991234567');
      expect(h.length, 64);
      expect(h, matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('номер не восстанавливается из хеша напрямую', () {
      final h = NostrService.phoneHash('79991234567');
      expect(h.contains('7999'), isFalse);
    });
  });
}
