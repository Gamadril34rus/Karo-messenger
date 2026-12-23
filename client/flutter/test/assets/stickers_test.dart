// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Стикеры: 19 наборов, всего ровно 400 PNG (15 классических + 4
/// рисованных: Утя ЧАРО, Кот-Мемолог, Мемы ЧАРО, Пандочка).
void main() {
  final root = Directory('assets/stickers');

  test('стикеры: наборы присутствуют', () {
    expect(root.existsSync(), isTrue, reason: 'assets/stickers существует');
  });

  test('стикеры: всего ровно 300', () {
    final total = root.listSync().whereType<Directory>().expand((d) {
      return d.listSync().whereType<File>();
    }).where((f) => f.path.endsWith('.png')).length;
    expect(total, 400, reason: 'в наборе ровно 400 стикеров');
  });

  test('стикеры: в каждом наборе от 17 до 25 стикеров', () {
    final dirs = root.listSync().whereType<Directory>().toList();
    expect(dirs.length, greaterThanOrEqualTo(19));
    for (final d in dirs) {
      final count = d
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.png'))
          .length;
      expect(count, greaterThanOrEqualTo(17),
          reason: '${d.path}: $count стикеров (ожидается ≥ 17)');
      expect(count, lessThanOrEqualTo(25),
          reason: '${d.path}: $count стикеров (ожидается ≤ 25)');
    }
  });

  test('эмодзи: группы объявлены (пикер не пуст)', () {
    // Косвенная проверка: файл пикера существует и содержит группы
    final src = File('lib/features/chat/presentation/widgets/emoji_sticker_sheet.dart');
    expect(src.existsSync(), isTrue);
    final text = src.readAsStringSync();
    expect(text.contains('_emojiGroups'), isTrue);
    expect(text.contains('😀'), isTrue);
    expect(text.contains('👋'), isTrue);
  });
}
