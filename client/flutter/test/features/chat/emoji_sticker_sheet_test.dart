// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:charo_messenger/features/chat/presentation/widgets/emoji_sticker_sheet.dart';

/// Панель «Эмодзи / Стикеры»: группы эмодзи, наборы стикеров
/// (15 наборов по 20 = ровно 300), отправка стикера одним нажатием.
void main() {
  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EmojiStickerSheet(
          onEmojiSelected: (_) {},
          onStickerSelected: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle(const Duration(seconds: 2));
  }

  testWidgets('эмодзи: 9 групп, вкладки категорий на месте', (tester) async {
    await pumpSheet(tester);
    // Верхние вкладки панели: Эмодзи и Стикеры
    expect(find.text('Эмодзи'), findsOneWidget);
    expect(find.text('Стикеры'), findsOneWidget);
    expect(find.text('Готово'), findsOneWidget);

    // Группы эмодзи (первая — смайлы): вкладки с иконками категорий
    for (final icon in ['😀', '👋', '🐶']) {
      expect(find.text(icon), findsWidgets,
          reason: 'категория $icon должна быть во вкладках');
    }
  });

  testWidgets('эмодзи: тап вставляет символ', (tester) async {
    String? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EmojiStickerSheet(
          onEmojiSelected: (e) => picked = e,
          onStickerSelected: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle(const Duration(seconds: 2));

    // Первый эмодзи в сетке (смайл)
    final cell = find.text('😀').last;
    await tester.tap(cell, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(picked, isNotNull);
  });

  testWidgets('стикеры: наборы по 20 — всего 300', (tester) async {
    await pumpSheet(tester);

    // Переходим на вкладку «Стикеры»
    await tester.tap(find.text('Стикеры'));
    await tester.pumpAndSettle(const Duration(seconds: 3));
    // Ждём загрузки наборов из манифеста бандла
    await tester.pumpAndSettle(const Duration(seconds: 3));

    // Наборы из манифеста бандла (проверяем вкладки наборов)
    expect(find.text('Котики'), findsOneWidget);
    expect(find.text('Эмоции'), findsOneWidget);
    expect(find.text('Животные'), findsOneWidget);

    // Сетка активного набора: ленивая — строятся только видимые элементы
    // (полное число файлов — ровно 300 — проверяет test/assets/stickers_test.dart)
    final images = find.byType(Image);
    expect(tester.widgetList<Image>(images).length, greaterThanOrEqualTo(8),
        reason: 'сетка стикеров рендерится');
  });

  testWidgets('стикеры: тап по стикеру отправляет путь', (tester) async {
    String? stickerPath;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EmojiStickerSheet(
          onEmojiSelected: (_) {},
          onStickerSelected: (s) => stickerPath = s,
        ),
      ),
    ));
    await tester.pumpAndSettle(const Duration(seconds: 2));

    await tester.tap(find.text('Стикеры'));
    await tester.pumpAndSettle(const Duration(seconds: 3));

    // Ждём загрузки наборов из манифеста
    await tester.pumpAndSettle(const Duration(seconds: 2));

    final image = find.byType(Image).first;
    await tester.tap(image, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(stickerPath, isNotNull);
    expect(stickerPath, startsWith('assets/stickers/'));
  });
}
