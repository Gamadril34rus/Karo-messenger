// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Генератор README-скриншотов панели «Эмодзи / Стикеры».
// В отличие от прошлого варианта: золотник — весь экран 412x915 (как настоящий
// скриншот), фон — тема приложения, а стикеры подменяются настоящими файлами
// из assets/stickers/ через TestDefaultAssetBundle (в тест-окружении
// AssetManifest пуст, поэтому грузим реальные файлы напрямую).
// Запуск: flutter test tool/gen_docs_screenshots_test.dart --update-goldens
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:charo_messenger/features/chat/presentation/widgets/emoji_sticker_sheet.dart';
import 'package:charo_messenger/core/theme/app_theme.dart';

/// Подменяет rootBundle: отдаёт реальные байты стикеров с диска.
class _StickerAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final f = File(key);
    if (await f.exists()) return ByteData.view(Uint8List.fromList(await f.readAsBytes()).buffer);
    return await rootBundle.load(key);
  }
}

/// Регистрирует настоящие системные шрифты: без них текст и эмодзи
/// в golden-тесте рендерятся «квадратиками» (tofu).
Future<void> _loadRealFonts() async {
  final files = <String, List<String>>{
    // Основной шрифт приложения (как в pubspec: family CharoSans)
    'CharoSans': [
      'assets/fonts/CharoSans-Regular.ttf',
      'assets/fonts/CharoSans-Medium.ttf',
      'assets/fonts/CharoSans-SemiBold.ttf',
    ],
    // Эмодзи (нет в бандле — берём из системы)
    'Noto Color Emoji': ['/usr/share/fonts/truetype/emoji/NotoColorEmoji.ttf'],
    // Fallback для символов, которых нет в CharoSans
    'DejaVu Sans': ['/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'],
  };
  for (final family in files.keys) {
    final loader = FontLoader(family);
    for (final path in files[family]!) {
      final f = File(path);
      if (!f.existsSync()) continue;
      loader.addFont(Future.value(ByteData.view(Uint8List.fromList(f.readAsBytesSync()).buffer)));
    }
    await loader.load();
  }
}

/// Тема с фолбэком на эмодзи-шрифт: без него сетка эмодзи
/// рендерится пустой (в CharoSans нет emoji-глифов).
ThemeData _docsTheme() {
  final base = AppTheme.light();
  return base.copyWith(
    textTheme: base.textTheme.apply(
      fontFamilyFallback: const ['Noto Color Emoji', 'DejaVu Sans'],
    ),
  );
}

void main() {
  setUpAll(() async {
    await _loadRealFonts();
  });

  testWidgets('docs: 23_emoji_groups.png', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(MaterialApp(
      theme: _docsTheme(),
      home: const Scaffold(body: _SheetHost()),
    ));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../../docs/screenshots/23_emoji_groups.png'),
    );
  });

  testWidgets('docs: 24_sticker_packs.png', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(MaterialApp(
      theme: _docsTheme(),
      home: const Scaffold(body: _SheetHost()),
    ));
    // Открыть вкладку «Стикеры» и дождаться загрузки наборов.
    await tester.tap(find.text('Стикеры'));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../../docs/screenshots/24_sticker_packs.png'),
    );
  });
}

/// Панель в нижней части экрана, как в приложении.
class _SheetHost extends StatefulWidget {
  const _SheetHost();

  @override
  State<_SheetHost> createState() => _SheetHostState();
}

class _SheetHostState extends State<_SheetHost> {
  @override
  void initState() {
    super.initState();
    // Подмена rootBundle на файловый — до первой загрузки панели.
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/assets',
      (message) async {
        final key = const StringCodec().decodeMessage(message) ?? '';
        final f = File(key);
        if (f.existsSync()) {
          final bytes = f.readAsBytesSync();
          return const BinaryCodec().encodeMessage(
            ByteData.view(Uint8List.fromList(bytes).buffer),
          );
        }
        return null; // fallback к системному
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const Spacer(),
        SizedBox(
          height: 460,
          child: EmojiStickerSheet(
            onEmojiSelected: (_) {},
            onStickerSelected: (_) {},
          ),
        ),
      ],
    );
  }
}
