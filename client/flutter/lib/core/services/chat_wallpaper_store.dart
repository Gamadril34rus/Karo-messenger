// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/logger.dart';

/// Пресет обоев чата.
class ChatWallpaperPreset {
  final String id;
  final String name;
  final List<Color> colors;
  const ChatWallpaperPreset({
    required this.id,
    required this.name,
    required this.colors,
  });
}

/// Хранилище обоев чатов.
///
/// - Глобальный фон по умолчанию: ключ `wallpaper_default`
/// - Индивидуальный фон чата: `wallpaper_<chatId>` (перекрывает глобальный)
/// - Кастомная картинка: id вида `custom:<абсолютный путь>`
///
/// ChangeNotifier: экран чата перестраивается сразу после выбора обоев.
class ChatWallpaperStore extends ChangeNotifier {
  ChatWallpaperStore._();
  static final ChatWallpaperStore instance = ChatWallpaperStore._();

  static const List<ChatWallpaperPreset> presets = [
    ChatWallpaperPreset(
      id: 'default',
      name: 'По умолчанию',
      colors: [Color(0xFFF5F5F5), Color(0xFFE8E8E8)],
    ),
    ChatWallpaperPreset(
      id: 'ocean',
      name: 'Океан',
      colors: [Color(0xFF0077B6), Color(0xFF00B4D8)],
    ),
    ChatWallpaperPreset(
      id: 'sunset',
      name: 'Закат',
      colors: [Color(0xFFFF6B6B), Color(0xFFEE5A24)],
    ),
    ChatWallpaperPreset(
      id: 'forest',
      name: 'Лес',
      colors: [Color(0xFF2D6A4F), Color(0xFF52B788)],
    ),
    ChatWallpaperPreset(
      id: 'lavender',
      name: 'Лаванда',
      colors: [Color(0xFF7B2CBF), Color(0xFFC77DFF)],
    ),
    ChatWallpaperPreset(
      id: 'night',
      name: 'Ночь',
      colors: [Color(0xFF1A1A2E), Color(0xFF16213E)],
    ),
    ChatWallpaperPreset(
      id: 'peach',
      name: 'Персик',
      colors: [Color(0xFFFFBE76), Color(0xFFFF7979)],
    ),
    ChatWallpaperPreset(
      id: 'mint',
      name: 'Мята',
      colors: [Color(0xFF00B894), Color(0xFF55EFC4)],
    ),
    ChatWallpaperPreset(
      id: 'charcoal',
      name: 'Уголь',
      colors: [Color(0xFF2D3436), Color(0xFF636E72)],
    ),
    ChatWallpaperPreset(
      id: 'sky',
      name: 'Небо',
      colors: [Color(0xFF74B9FF), Color(0xFFA29BFE)],
    ),
    ChatWallpaperPreset(
      id: 'rose',
      name: 'Роза',
      colors: [Color(0xFFFD79A8), Color(0xFFFDCB6E)],
    ),
  ];

  /// Кэш выбранного id для чата: chatId → wallpaper id.
  final Map<String, String> _cache = {};

  /// Текущий id обоев чата (личный → глобальный → default).
  Future<String> wallpaperIdFor(String chatId) async {
    final cached = _cache[chatId];
    if (cached != null) return cached;
    try {
      final prefs = await SharedPreferences.getInstance();
      final id =
          prefs.getString('wallpaper_$chatId') ??
          prefs.getString('wallpaper_default') ??
          'default';
      _cache[chatId] = id;
      return id;
    } catch (e) {
      logger.w('WallpaperStore: failed to read prefs: $e');
      return 'default';
    }
  }

  /// Установить обои для конкретного чата.
  Future<void> setForChat(String chatId, String id) async {
    _cache[chatId] = id;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('wallpaper_$chatId', id);
    } catch (e) {
      logger.w('WallpaperStore: failed to persist chat wallpaper: $e');
    }
    notifyListeners();
  }

  /// Установить глобальный фон по умолчанию.
  Future<void> setGlobal(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('wallpaper_default', id);
      // Чаты без личных обоев должны тут же обновиться
      _cache.removeWhere(
        (chatId, _) =>
            chatId != 'default' &&
            (prefs.getString('wallpaper_$chatId') == null),
      );
    } catch (e) {
      logger.w('WallpaperStore: failed to persist default wallpaper: $e');
    }
    notifyListeners();
  }

  /// Сбросить личные обои чата до глобальных.
  Future<void> resetChat(String chatId) async {
    _cache.remove(chatId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('wallpaper_$chatId');
    } catch (_) {}
    notifyListeners();
  }

  /// Сохранить выбранную пользователем картинку в постоянное хранилище
  /// приложения и вернуть id `custom:<path>`.
  Future<String> importCustomImage(String sourcePath) async {
    final dir = await getApplicationSupportDirectory();
    final wallpapersDir = Directory('${dir.path}/wallpapers');
    if (!await wallpapersDir.exists()) {
      await wallpapersDir.create(recursive: true);
    }
    final ts = DateTime.now().millisecondsSinceEpoch;
    final ext = sourcePath.contains('.')
        ? sourcePath.substring(sourcePath.lastIndexOf('.'))
        : '.jpg';
    final dest = '${wallpapersDir.path}/wall_$ts$ext';
    await File(sourcePath).copy(dest);
    return 'custom:$dest';
  }

  /// Декорация фона чата по id обоев.
  Decoration decorationFor(String id, Brightness brightness) {
    if (id.startsWith('custom:')) {
      final path = id.substring('custom:'.length);
      final file = File(path);
      if (file.existsSync()) {
        return BoxDecoration(
          image: DecorationImage(
            image: FileImage(file),
            fit: BoxFit.cover,
            colorFilter: ColorFilter.mode(
              brightness == Brightness.dark
                  ? Colors.black.withOpacity(0.25)
                  : Colors.white.withOpacity(0.15),
              BlendMode.srcOver,
            ),
          ),
        );
      }
      // Файл пропал — прозрачный фон
      return const BoxDecoration(color: null);
    }
    if (id == 'default') {
      // Тема приложения: ничего не рисуем — просвечивает Scaffold
      return const BoxDecoration(color: null);
    }
    ChatWallpaperPreset? preset;
    for (final p in presets) {
      if (p.id == id) {
        preset = p;
        break;
      }
    }
    if (preset == null) return const BoxDecoration(color: null);
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: preset.colors,
      ),
    );
  }
}
