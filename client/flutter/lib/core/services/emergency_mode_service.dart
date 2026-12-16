// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/logger.dart';

/// Режим ЧС — экстремальный режим связи.
///
/// Включается вручную при беспилотной опасности, блэкаутах и нестабильной
/// сети: мессенджер переходит на экономное потребление батареи и трафика,
/// но остаётся на связи:
///
/// - Heartbeat WebSocket: 30с → 120с
/// - Long-polling: пауза 35с между циклами опроса
/// - Медиа: качество всегда «Эконом» (640px, 60% JPEG, 800 kbps видео)
/// - Автоскачивание медиа отключено
/// - Опция «Только текст»: вместо медиа — заглушки (экономия трафика)
///
/// Все потребители читают значения геттерами — режим применяется
/// мгновенно, без перезапуска приложения.
class EmergencyModeService {
  EmergencyModeService._();

  static final EmergencyModeService instance = EmergencyModeService._();

  static const _prefEnabled = 'emergency_mode_enabled';
  static const _prefTextOnly = 'emergency_mode_text_only';

  /// Режим ЧС включён
  final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  /// Только текст: не загружать медиа вообще (самый жёсткий эконом)
  final ValueNotifier<bool> textOnly = ValueNotifier<bool>(false);

  bool _loaded = false;

  /// Загружает сохранённое состояние. Вызывается один раз при старте
  /// приложения (в _setupDependencies).
  Future<void> initialize() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_prefEnabled) ?? false;
      textOnly.value = prefs.getBool(_prefTextOnly) ?? false;
      _loaded = true;
      if (enabled.value) {
        logger.i('EmergencyMode: включён (восстановлен из настроек)');
      }
    } catch (e) {
      logger.w('EmergencyMode: загрузка не удалась: $e');
      _loaded = true;
    }
  }

  Future<void> setEnabled(bool value) async {
    enabled.value = value;
    logger.i('EmergencyMode: ${value ? 'ВКЛЮЧЁН' : 'выключен'}');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefEnabled, value);
    } catch (e) {
      logger.w('EmergencyMode: сохранить не удалось: $e');
    }
  }

  Future<void> setTextOnly(bool value) async {
    textOnly.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefTextOnly, value);
    } catch (e) {
      logger.w('EmergencyMode: сохранить textOnly не удалось: $e');
    }
  }

  // ─── Эффективные параметры для потребителей ───────────────────

  /// Интервал heartbeat WS-соединения.
  /// Обычный: 30с. В ЧС: 120с — меньше радиопередач, больше батареи.
  Duration get heartbeatInterval =>
      enabled.value ? const Duration(seconds: 120) : const Duration(seconds: 30);

  /// Дополнительная пауза между циклами long-polling в ЧС.
  Duration get pollExtraDelay =>
      enabled.value ? const Duration(seconds: 35) : Duration.zero;

  /// Эффективное качество фото: в ЧС — всегда «Эконом».
  String effectivePhotoQuality(String userPreference) =>
      enabled.value ? 'low' : userPreference;

  /// Эффективное качество видео: в ЧС — всегда «Эконом».
  String effectiveVideoQuality(String userPreference) =>
      enabled.value ? 'low' : userPreference;

  /// Разрешено ли автоскачивание медиа (в ЧС — нет).
  bool get autoDownloadAllowed => !enabled.value;

  /// Загружать ли медиа в чатах (false если включён «только текст»).
  bool get mediaLoadingAllowed => !(enabled.value && textOnly.value);
}
