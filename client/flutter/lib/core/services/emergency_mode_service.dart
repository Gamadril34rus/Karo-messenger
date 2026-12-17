// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../network/network_quality_monitor.dart';
import '../utils/logger.dart';

/// Каким образом включён режим ЧС.
enum EmergencySource {
  /// Не включён
  none,

  /// Включен вручную пользователем (переживает перезапуск)
  manual,

  /// Включён автоматически: монитор увидел «резаную» сеть (H/Edge)
  automatic,
}

/// Режим ЧС — экстремальный режим связи.
///
/// Работает в двух сценариях:
///
/// 1. **Автоматика.** При беспилотной опасности оператор режет мобильную
///    сеть с 4G/5G до H или Edge. NetworkQualityMonitor ловит это по
///    пробам RTT/полосы и режим включается сам — мессенджер перестраивается
///    в ультра-экономный профиль, как аська на диал-апе: сообщения
///    доходят, медиа не грузится. Сеть восстановилась — режим сам
///    выключится (если включён был автоматически).
///
/// 2. **Вручную.** Пользователь включает сам. Ручной выбор — закон:
///    автоматика не выключит его и не включит обратно, если пользователь
///    сам отключил режим при плохой сети (latch до восстановления сети).
///
/// Параметры адаптивные, по классу сети:
/// - Heartbeat WebSocket: 30 с → 60 с (H) / 120 с (Edge)
/// - Long-polling: доп. пауза 15 с (H) / 35 с (Edge)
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
  static const _prefAutoDetect = 'emergency_mode_auto_detect';

  /// Режим ЧС включён
  final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  /// Только текст: не загружать медиа вообще (самый жёсткий эконом)
  final ValueNotifier<bool> textOnly = ValueNotifier<bool>(false);

  /// Автодетекция «резаной» сети (H/Edge → авто-ЧС)
  final ValueNotifier<bool> autoDetect = ValueNotifier<bool>(true);

  /// Каким способом режим сейчас включён
  final ValueNotifier<EmergencySource> source =
      ValueNotifier<EmergencySource>(EmergencySource.none);

  bool _loaded = false;
  bool _manualOverrideLatch = false;

  /// Загружает сохранённое состояние и подписывается на монитор сети.
  /// Вызывается один раз при старте приложения (в _setupDependencies).
  Future<void> initialize() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_prefEnabled) ?? false;
      textOnly.value = prefs.getBool(_prefTextOnly) ?? false;
      autoDetect.value = prefs.getBool(_prefAutoDetect) ?? true;
      if (enabled.value) source.value = EmergencySource.manual;
      if (enabled.value) {
        logger.i('EmergencyMode: включён (восстановлен из настроек)');
      }
    } catch (e) {
      logger.w('EmergencyMode: загрузка не удалась: $e');
    }
    // Автодетекция: реагируем на класс сети от монитора
    NetworkQualityMonitor.instance.linkClass.addListener(_onLinkClassChanged);
  }

  Future<void> setEnabled(bool value) async {
    enabled.value = value;
    source.value = value ? EmergencySource.manual : EmergencySource.none;
    // Пользователь сам выключил режим при плохой сети — автоматика
    // не будет включать его, пока сеть хотя бы раз не восстановится
    if (!value && !isLinkGood) _manualOverrideLatch = true;
    if (value) _manualOverrideLatch = false;
    logger.i('EmergencyMode: ${value ? 'ВКЛЮЧЁН (вручную)' : 'выключен'}');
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

  Future<void> setAutoDetect(bool value) async {
    autoDetect.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefAutoDetect, value);
    } catch (e) {
      logger.w('EmergencyMode: сохранить autoDetect не удалось: $e');
    }
    // Сразу после включения — сверяемся с текущим классом сети
    if (value) _onLinkClassChanged();
  }

  bool get isLinkGood =>
      NetworkQualityMonitor.instance.linkClass.value == LinkClass.broadband;

  // ─── Автодетекция ─────────────────────────────────────────────
  void _onLinkClassChanged() {
    if (!autoDetect.value) return;
    final cls = NetworkQualityMonitor.instance.linkClass.value;

    switch (cls) {
      case LinkClass.offline:
        break; // оффлайн не трогаем — транспортный фолбэк разрулит сам
      case LinkClass.broadband:
        _manualOverrideLatch = false;
        if (enabled.value && source.value == EmergencySource.automatic) {
          enabled.value = false;
          source.value = EmergencySource.none;
          logger.i('EmergencyMode: сеть восстановилась — авто-ЧС выключен');
        }
        break;
      case LinkClass.h:
      case LinkClass.edge:
        if (!enabled.value && !_manualOverrideLatch) {
          enabled.value = true;
          source.value = EmergencySource.automatic;
          logger.i(
            'EmergencyMode: оператор режет сеть до '
            '${cls == LinkClass.edge ? 'Edge/2G' : 'H/3G'} — авто-ЧС включён',
          );
        }
        break;
    }
  }

  // ─── Эффективные параметры для потребителей ───────────────────

  /// Интервал heartbeat WS-соединения. Адаптивно:
  /// 30 с обычно → 60 с на H → 120 с на Edge (меньше радиопередач,
  /// больше батареи).
  Duration get heartbeatInterval {
    if (!enabled.value) return const Duration(seconds: 30);
    return NetworkQualityMonitor.instance.linkClass.value == LinkClass.h
        ? const Duration(seconds: 60)
        : const Duration(seconds: 120);
  }

  /// Дополнительная пауза между циклами long-polling в ЧС:
  /// 15 с на H, 35 с на Edge.
  Duration get pollExtraDelay {
    if (!enabled.value) return Duration.zero;
    return NetworkQualityMonitor.instance.linkClass.value == LinkClass.h
        ? const Duration(seconds: 15)
        : const Duration(seconds: 35);
  }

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
