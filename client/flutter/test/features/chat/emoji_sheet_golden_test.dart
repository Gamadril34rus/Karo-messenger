// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:charo_messenger/features/chat/presentation/widgets/emoji_sticker_sheet.dart';
import 'package:charo_messenger/core/theme/app_theme.dart';

/// Golden-скриншоты панели «Эмодзи / Стикеры» для галереи README:
/// рендер тем же движком, что и в приложении.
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
    await tester.pumpAndSettle(const Duration(seconds: 2));
  }

  testWidgets('golden: вкладка Эмодзи (группы)', (tester) async {
    await pumpSheet(tester);
    await expectLater(
      find.byType(EmojiStickerSheet),
      matchesGoldenFile('goldens/emoji_sheet.png'),
    );
  });

  testWidgets('golden: вкладка Стикеры (наборы)', (tester) async {
    await pumpSheet(tester);
    await tester.tap(find.text('Стикеры'));
    await tester.pumpAndSettle(const Duration(seconds: 4));
    await expectLater(
      find.byType(EmojiStickerSheet),
      matchesGoldenFile('goldens/sticker_sheet.png'),
    );
  });
}
