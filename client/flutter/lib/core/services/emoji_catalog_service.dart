// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Онлайн-база эмодзи: поиск по ключевым словам + PNG-иконки.
//
// Бесплатные открытые источники (без ключей, CORS разрешён — важно
// для веб-версии ЧАРО на GitHub Pages):
//  - emojilib (jsdelivr CDN): карта «эмодзи → ключевые слова» на
//    английском — по ней работает поиск («cat», «любовь» → emoji).
//  - OpenMoji (jsdelivr CDN): PNG/SVG-иконки всех эмодзи — крупные
//    цветные картинки для панели «Онлайн-база».
// Оффлайн-фолбэк: локальная подборка частых эмодзи (панель работает
// и без сети).

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

class OnlineEmojiHit {
  final String emoji;
  final String name;
  const OnlineEmojiHit(this.emoji, this.name);
}

/// Кэш-элемент онлайн-иконки (OpenMoji PNG по codepoint).
class OnlineEmojiIcon {
  final String emoji;
  final String pngUrl;
  const OnlineEmojiIcon(this.emoji, this.pngUrl);
}

class EmojiCatalogService {
  EmojiCatalogService._();
  static final EmojiCatalogService instance = EmojiCatalogService._();

  static const _emojilibUrl =
      'https://cdn.jsdelivr.net/npm/emojilib@3.0.0/dist/emoji-en-US.json';

  /// dio — уже в зависимостях проекта (используется ApiClient).
  final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 10),
  ));

  /// «emoji → список ключевых слов» из emojilib. Загружается один раз.
  Map<String, List<String>>? _keywordIndex;
  List<String>? _orderedEmojis;
  Future<Map<String, List<String>>>? _loading;

  bool get isReady => _keywordIndex != null;

  /// Оффлайн-фолбэк: частые эмодзи, чтобы панель жила и без сети.
  static const List<String> _fallbackEmoji = [
    '😀','😃','😄','😁','😆','😅','🤣','😂','🙂','😉','😊','😍','🥰','😘','😜','🤪',
    '🤔','🤨','😐','😑','🙄','😏','😴','🤤','😪','😇','🥳','😎','🤩','🥺','😢','😭',
    '😤','😠','😡','🤬','😱','🤯','🥶','🥵','😵','🤢','🤮','🤧','😷','🤒','🤕','🤑',
    '🐶','🐱','🐭','🐹','🐰','🦊','🐻','🐼','🐨','🦁','🐮','🐷','🐸','🐵','🐔','🐧',
    '❤️','🧡','💛','💚','💙','💜','🖤','🤍','💔','❣️','💕','💞','💓','💗','💖','💘',
    '👍','👎','👌','✌️','🤞','🤟','🤘','👏','🙌','🤝','🙏','💪','👀','🧠','👋','🤚',
    '🍕','🍔','🍟','🌮','🍣','🍜','🍰','🎂','🍭','☕','🍺','🥂','🍎','🍌','🍇','🍉',
    '⚽','🏀','🏆','🎮','🎲','🎯','🎵','🎸','🎬','🎨','🚗','✈️','🚀','⚓','🏠','🌍',
    '☀️','🌙','⭐','✨','🔥','💧','🌈','⚡','❄️','🌸','🌺','🍀','🌴','🎉','🎊','🎁',
  ];

  /// Загрузить индекс emojilib (один раз; при сбое — фолбэк-набор).
  Future<Map<String, List<String>>> _ensureIndex() async {
    final cached = _keywordIndex;
    if (cached != null) return cached;
    return _loading ??= () async {
      try {
        // emojilib — JSON-объект «эмодзи: [ключевые слова]»
        final res = await _dio.get<Map<String, dynamic>>(_emojilibUrl);
        final raw = res.data;
        final map = <String, List<String>>{};
        raw?.forEach((k, v) {
          if (v is List) {
            map[k] = v.whereType<String>().toList();
          }
        });
        if (map.isEmpty) throw Exception('empty index');
        _keywordIndex = map;
        _orderedEmojis = map.keys.toList();
        if (kDebugMode) {
          debugPrint('EmojiCatalog: emojilib загружен, ${map.length} эмодзи');
        }
        return map;
      } catch (_) {
        // Фолбэк: без сети панель показывает локальную подборку
        final map = <String, List<String>>{};
        for (final e in _fallbackEmoji) {
          map[e] = [e];
        }
        _keywordIndex = map;
        _orderedEmojis = _fallbackEmoji;
        return map;
      }
    }();
  }

  /// Все эмодзи базы (для первой страницы панели).
  Future<List<String>> allEmojis() async {
    await _ensureIndex();
    return _orderedEmojis ?? const [];
  }

  /// Поиск по ключевым словам (латиница и кириллица: сначала точное
  /// вхождение латинского ключа, затем — просто возврат фолбэка для
  /// не-латинских запросов, т.к. emojilib англоязычный).
  Future<List<OnlineEmojiHit>> search(String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final index = await _ensureIndex();
    final hits = <OnlineEmojiHit>[];
    index.forEach((emoji, words) {
      for (final w in words) {
        if (w.contains(q)) {
          hits.add(OnlineEmojiHit(emoji, words.first));
          break;
        }
      }
    });
    return hits.take(120).toList();
  }

  /// PNG-иконка Twemoji для эмодзи (jsdelivr CDN, CORS *).
  /// codepoint = hex кодовых единиц в нижнем регистре через дефис:
  /// 1f600, для составных — конкатенация: 1f469-200d-1f4bb.
  /// Файл называется по первому codepoint (вариационные селекторы
  /// FE0F у 72x72-иконок Twemoji опускаются для одиночных эмодзи).
  static String twemojiPngUrl(String emoji) {
    final sb = StringBuffer();
    emoji.runes.forEach((r) {
      // FE0F (вариационный селектор) в имени файла не участвует
      if (r == 0xFE0F) return;
      if (sb.isNotEmpty) sb.write('-');
      sb.write(r.toRadixString(16));
    });
    return 'https://cdn.jsdelivr.net/gh/twitter/twemoji@master/'
        'assets/72x72/$sb.png';
  }

  /// PNG-иконка OpenMoji (SVG, CORS *) — запасной источник.
  static String openMojiSvgUrl(String emoji) {
    final sb = StringBuffer();
    emoji.runes.forEach((r) {
      if (sb.isNotEmpty) sb.write('-');
      sb.write(r.toRadixString(16).toUpperCase());
    });
    return 'https://cdn.jsdelivr.net/npm/openmoji@15.0.0/color/svg/$sb.svg';
  }
}
