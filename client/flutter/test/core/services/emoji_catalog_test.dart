// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Тесты онлайн-базы эмодзи и анимированных эмодзи:
// URL-билдеры CDN, парсинг animation.json, маркеры [charo:id].
import 'package:flutter_test/flutter_test.dart';

import 'package:charo_messenger/core/services/emoji_catalog_service.dart';
import 'package:charo_messenger/core/audio/animated_emoji_service.dart';

void main() {
  group('EmojiCatalogService: URL-билдеры', () {
    test('twemojiPngUrl: одиночные, FE0F, ZWJ, флаги', () {
      expect(
        EmojiCatalogService.twemojiPngUrl('😀'),
        'https://cdn.jsdelivr.net/gh/twitter/twemoji@master/assets/72x72/1f600.png',
      );
      // ❤️ = 2764 + FE0F: вариационный селектор в имени файла не участвует
      expect(
        EmojiCatalogService.twemojiPngUrl('❤️'),
        'https://cdn.jsdelivr.net/gh/twitter/twemoji@master/assets/72x72/2764.png',
      );
      // 👩‍💻 = 1F469 ZWJ 1F4BB
      expect(
        EmojiCatalogService.twemojiPngUrl('👩‍💻'),
        'https://cdn.jsdelivr.net/gh/twitter/twemoji@master/assets/72x72/1f469-200d-1f4bb.png',
      );
      // 🇷🇺 = два региональных индикатора
      expect(
        EmojiCatalogService.twemojiPngUrl('🇷🇺'),
        'https://cdn.jsdelivr.net/gh/twitter/twemoji@master/assets/72x72/1f1f7-1f1fa.png',
      );
    });

    test('openMojiSvgUrl: codepoint в верхнем регистре', () {
      expect(
        EmojiCatalogService.openMojiSvgUrl('😀'),
        'https://cdn.jsdelivr.net/npm/openmoji@15.0.0/color/svg/1F600.svg',
      );
    });
  });

  group('AnimatedEmojiData.fromJson', () {
    test('полный конфиг', () {
      final data = AnimatedEmojiData.fromJson({
        'id': 'bang_wall',
        'name': 'Бьётся об стену',
        'frames': 10,
        'fps': 10,
        'loop': true,
        'unicode': '😩',
        'description': 'iconic',
        'frameFiles': ['frame_0.png'],
        'frameOrder': [0, 1],
      });
      expect(data.id, 'bang_wall');
      expect(data.frameCount, 10);
      expect(data.unicode, '😩');
    });

    test('минимальный animation.json (ранний формат) — раньше падал', () {
      // Ровно то, что лежит в assets/emoji/charo_animated/*/animation.json
      final data = AnimatedEmojiData.fromJson({
        'id': 'wave',
        'name': 'Машет рукой',
        'fps': 10,
        'frames': 10,
        'frame_prefix': 'frame_',
        'format': 'png',
        'size': 320,
      });
      expect(data.frameCount, 10);
      expect(data.unicode, '😊'); // дефолт вместо падения
      expect(data.frameOrder.length, 10); // 0..9 выведен автоматически
      expect(data.frameFiles.length, 10);
      expect(data.assetPrefix, 'assets/emoji/charo_animated/wave');
    });
  });

  test('маркер [charo:id] распознаётся регэкспом AnimatedEmojiText', () {
    final re = AnimatedEmojiText.markerPattern;
    expect(re.hasMatch('привет [charo:bang_wall]'), isTrue);
    expect(re.firstMatch('привет [charo:bang_wall]')!.group(1), 'bang_wall');
    expect(re.hasMatch('без маркера'), isFalse);
    expect(re.hasMatch('[charo:БЬЁТСЯ]'), isFalse); // только [a-z_0-9]
  });
}
