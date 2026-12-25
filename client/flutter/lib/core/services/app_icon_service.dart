// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/logger.dart';

/// Смена иконки приложения (Android activity-alias).
///
/// Нативная сторона (MainActivity.kt, канал `charo/app_icon`) переключает
/// компоненты MainActivity / IconDynamic / IconPremium. Выбор сохраняется
/// в SharedPreferences и применяется повторно при старте — состояние
/// алиасов переживает перезапуск, но дублирование настройки защищает от
/// переустановки/обновления приложения.
class AppIconService {
  AppIconService._();
  static final AppIconService instance = AppIconService._();

  static const _channel = MethodChannel('charo/app_icon');
  static const String prefKey = 'app_icon';

  /// Доступные иконки: ключ → ресурс для превью в UI.
  /// Ключи совпадают с activity-alias в AndroidManifest (regen_native.sh)
  /// и картой components в MainActivity.kt.
  static const Map<String, String> availableIcons = {
    'default': 'assets/icons/app_icon.png',
    'dynamic': 'assets/launcher/icons_dynamic.png',
    'premium': 'assets/launcher/icons_premium.png',
    'dark': 'assets/launcher/icons_dark.png',
    'emerald': 'assets/launcher/icons_emerald.png',
    'sunset': 'assets/launcher/icons_sunset.png',
    'aqua': 'assets/launcher/icons_aqua.png',
    'retro': 'assets/launcher/icons_retro.png',
  };

  /// Человекочитаемые названия (лочер → подпись в настройках).
  static const Map<String, String> iconLabels = {
    'default': 'ЧАРО',
    'dynamic': 'Динамичная',
    'premium': 'Премиум',
    'dark': 'Тёмная',
    'emerald': 'Изумруд',
    'sunset': 'Закат',
    'aqua': 'Бирюза',
    'retro': 'Ретро',
  };

  /// Смена иконки работает только на Android: на iOS/macOS нужны
  /// альтернативные иконки в Assets.car, на десктопах нет механизма.
  bool get isSupported {
    if (kIsWeb) return false;
    return Platform.isAndroid;
  }

  /// Применить иконку. Возвращает true при успехе.
  Future<bool> setIcon(String icon) async {
    if (!isSupported || !availableIcons.containsKey(icon)) return false;
    try {
      final result = await _channel.invokeMethod<bool>('setIcon', {
        'icon': icon,
      });
      final ok = result ?? false;
      if (ok) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(prefKey, icon);
      }
      return ok;
    } catch (e) {
      logger.w('AppIconService: setIcon failed: $e');
      return false;
    }
  }

  /// Текущая иконка (спрашиваем у системы).
  Future<String> getCurrentIcon() async {
    if (!isSupported) return 'default';
    try {
      final result = await _channel.invokeMethod<String>('getIcon');
      if (result != null && availableIcons.containsKey(result)) return result;
    } catch (_) {}
    return 'default';
  }

  /// Применить сохранённый выбор при старте приложения.
  Future<void> applySaved() async {
    if (!isSupported) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(prefKey);
      if (saved != null &&
          saved != 'default' &&
          availableIcons.containsKey(saved)) {
        final current = await getCurrentIcon();
        // Уже применено системой — не трогаем (лишнее переключение
        // перезапускает лончер).
        if (current == saved) return;
        await setIcon(saved);
      }
    } catch (_) {}
  }
}
