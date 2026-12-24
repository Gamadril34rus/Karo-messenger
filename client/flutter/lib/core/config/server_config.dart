// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/logger.dart';

/// Настраиваемый адрес сервера ЧАРО.
///
/// Приложение умеет работать со СВОИМ сервером (см. server-lite/ в
/// репозитории): пользователь один раз вводит адрес на экране входа —
/// и все запросы (REST и WebSocket) идут туда вместо дефолтного.
///
/// Хранится в SharedPreferences (не в константах): адрес можно сменить
/// без пересборки приложения.
class ServerConfig {
  ServerConfig._();

  static const _kKey = 'charo_server_url';

  /// Введённый пользователем адрес (например http://192.168.1.5:3000
  /// или https://charo.onrender.com). null — используется дефолтный.
  static String? _custom;
  static bool _loaded = false;

  /// Базовый URL API: свой сервер или дефолтный.
  static String get apiBaseUrl => _custom ?? _defaultApi;

  /// URL WebSocket: derives от apiBaseUrl (ws/wss на том же хосте).
  static String get wsUrl {
    final base = apiBaseUrl;
    return base.replaceFirst(RegExp(r'^http'), 'ws') + '/ws';
  }

  /// Свой сервер задан?
  static bool get isCustom => _custom != null;

  /// Дефолтный адрес — наш работающий сервер (а не заглушка)?
  /// Тогда вход по имени+телефону идёт на сервер, как со «своим сервером».
  /// true, пока дефолт указывает на живой хост ЧАРО.
  static bool get useServerAuth => !isCustom && _defaultApi != _kNoServerStub;

  /// Заглушка «сервера нет»: если когда-нибудь дефолт станет ей,
  /// приложение вернётся к чисто локальной регистрации.
  static const String _kNoServerStub = '';

  /// Дефолтный API — наш собственный сервер ЧАРО на Render
  /// (задеплоен 2026-12-24, схема: GHCR-образ + keepalive, см. server-lite/).
  /// Пользователь по-прежнему может переопределить адрес на экране входа.
  static String get _defaultApi => 'https://telegajar.onrender.com';

  /// Загрузить сохранённый адрес (вызывается на старте приложения).
  static Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString(_kKey);
      if (v != null && v.isNotEmpty) {
        _custom = _normalize(v);
        logger.i('ServerConfig: свой сервер $_custom');
      }
    } catch (e) {
      logger.w('ServerConfig: не удалось прочитать адрес: $e');
    }
  }

  /// Слушатели изменения адреса (ApiClient обновляет baseUrl Dio).
  static final List<void Function(String)> _listeners = [];

  /// Подписаться на смену адреса сервера.
  static void addListener(void Function(String url) fn) => _listeners.add(fn);

  /// Задать свой сервер (и сохранить). Пустая строка — сброс на дефолт.
  static Future<void> setCustom(String? url) async {
    final normalized = (url == null || url.trim().isEmpty) ? null : _normalize(url.trim());
    _custom = normalized;
    _loaded = true;
    for (final fn in _listeners) {
      try { fn(apiBaseUrl); } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (normalized == null) {
        await prefs.remove(_kKey);
      } else {
        await prefs.setString(_kKey, normalized);
      }
    } catch (e) {
      logger.w('ServerConfig: не удалось сохранить адрес: $e');
    }
    logger.i('ServerConfig: сервер = ${normalized ?? 'дефолтный'}');
  }

  /// Текущее значение для поля ввода (пусто = дефолт).
  static String get customRaw => _custom ?? '';

  /// Нормализация: убрать слэши в конце, добавить схему, если её нет.
  static String _normalize(String url) {
    var u = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      // Без схемы: localhost/LAN-адреса — по http, публичные домены — по https
      final isLocal = u.startsWith('localhost') ||
          u.startsWith('127.') ||
          RegExp(r'^\d+\.\d+\.\d+\.\d+').hasMatch(u);
      u = (isLocal ? 'http://' : 'https://') + u;
    }
    return u;
  }
}
