// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Загружаем настоящий шрифт (Roboto из SDK Flutter) под именем CharoSans:
// по умолчанию widget-тесты рисуют текст шрифтом Ahem (квадратики),
// из-за чего golden-скриншоты панели эмодзи/стикеров получались нечитаемыми.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' show TestWidgetsFlutterBinding;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sdkFonts = '/home/z/my-project/flutter-sdk/bin/cache/artifacts/material_fonts';
  for (final entry in [
    ('Roboto-Regular.ttf', 'CharoSans'),
    ('Roboto-Regular.ttf', 'Roboto'),
    ('Roboto-Medium.ttf', 'CharoSans'),
  ]) {
    final file = File('$sdkFonts/${entry.$1}');
    if (file.existsSync()) {
      final loader = FontLoader(entry.$2)..addFont(Future.value(file.readAsBytesSync().buffer.asByteData()));
      await loader.load();
    }
  }

  await testMain();
}
