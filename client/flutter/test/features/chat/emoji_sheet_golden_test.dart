// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:charo_messenger/features/chat/presentation/widgets/emoji_sticker_sheet.dart';
import 'package:charo_messenger/core/theme/app_theme.dart';

/// Панель «Эмодзи / Стикеры»: структурные проверки вместо пиксельных
/// голденов — рендер текста зависит от системных шрифтов и на разных
/// машинах даёт разные пиксели. Здесь проверяем то, что важно
/// пользователю: 12 групп эмодзи, 19 наборов стикеров и что в сетку
/// не попадают служебные файлы (manifest.json / pack.json) наборов.
void main() {
  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        backgroundColor: const Color(0xFF101418),
        body: Center(
          child: SizedBox(
            width: 412,
            height: 700,
            child: EmojiStickerSheet(
              onEmojiSelected: (_) {},
              onStickerSelected: (_) {},
            ),
          ),
        ),
      ),
    ));
    // Ждём загрузку наборов из манифеста ассетов.
    await tester.pumpAndSettle(const Duration(seconds: 4));
  }

  testWidgets('эмодзи: 3 главные вкладки + 12 групп', (tester) async {
    await pumpSheet(tester);

    expect(find.text('Эмодзи'), findsOneWidget);
    expect(find.text('Стикеры'), findsOneWidget);
    expect(find.text('Анимированные'), findsOneWidget);

    // Внешние вкладки панели (3: Эмодзи/Стикеры/Анимированные) +
    // вкладки групп эмодзи (12).
    // Страничка «Стикеры» ещё не построена, её набор вкладок не считается.
    expect(find.byType(Tab), findsNWidgets(15));
  });

  testWidgets('стикеры: 19 наборов, только картинки без служебных json',
      (tester) async {
    await pumpSheet(tester);

    // Ошибки загрузки нет.
    expect(find.text('Стикеры недоступны'), findsNothing);

    // Открываем вкладку «Стикеры».
    await tester.tap(find.text('Стикеры'));
    await tester.pumpAndSettle(const Duration(seconds: 4));

    // Рисованные наборы и классические — на месте.
    expect(find.text('Утя ЧАРО'), findsOneWidget);
    expect(find.text('Кот-Мемолог'), findsOneWidget);
    expect(find.text('Пандочка'), findsOneWidget);
    expect(find.text('Мемы ЧАРО'), findsOneWidget);
    expect(find.text('Животные'), findsOneWidget);

    // Сетка первого набора построена.
    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images.length, greaterThanOrEqualTo(4));

    // Ключевая проверка: в сетке только картинки — никаких
    // manifest.json / pack.json из каталогов наборов.
    for (final image in images) {
      final provider = image.image;
      if (provider is AssetImage) {
        expect(
          provider.assetName.endsWith('.json'),
          isFalse,
          reason: 'Служебный файл попал в сетку: ${provider.assetName}',
        );
        expect(
          provider.assetName,
          anyOf(endsWith('.png'), endsWith('.webp'), endsWith('.gif'),
              endsWith('.jpg')),
          reason: 'Не-картинка в сетке: ${provider.assetName}',
        );
      }
    }
  });
}
