// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/foundation.dart';

import '../storage/secure_storage.dart';
import '../utils/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Тип прокси-сервера для обхода блокировок
enum ProxyType {
  /// Без прокси — прямое подключение
  direct,

  /// HTTP/HTTPS CONNECT-прокси
  http,

  /// SOCKS5 (в т.ч. с авторизацией) — трафик туннелируется через
  /// локальный мост, поэтому работает и для HTTPS, и для long-polling
  socks5,
}

/// Конфигурация прокси-сервера
@immutable
class ProxyConfig {
  final ProxyType type;
  final String host;
  final int port;
  final String? username;
  final String? password;

  const ProxyConfig({
    this.type = ProxyType.direct,
    this.host = '',
    this.port = 0,
    this.username,
    this.password,
  });

  bool get enabled => type != ProxyType.direct && host.isNotEmpty && port > 0;
  bool get hasAuth => username != null && username!.isNotEmpty;

  ProxyConfig copyWith({
    ProxyType? type,
    String? host,
    int? port,
    String? username,
    String? password,
  }) =>
      ProxyConfig(
        type: type ?? this.type,
        host: host ?? this.host,
        port: port ?? this.port,
        username: username ?? this.username,
        password: password ?? this.password,
      );

  /// Строка вида socks5://user@host:port для отображения в UI
  String get display {
    if (!enabled) return 'Выключен';
    final scheme = type == ProxyType.socks5 ? 'socks5' : 'http';
    final auth = hasAuth ? '$username@' : '';
    return '$scheme://$auth$host:$port';
  }

  /// Совпадает ли прокси (для переиспользования уже поднятого моста)
  bool isSameServer(ProxyConfig other) =>
      type == other.type && host == other.host && port == other.port;
}

/// Настройки DNS-over-HTTPS
@immutable
class DohSettings {
  /// Провайдер: cloudflare | google | quad9
  final String provider;
  final bool enabled;

  const DohSettings({this.enabled = false, this.provider = 'cloudflare'});

  DohSettings copyWith({bool? enabled, String? provider}) =>
      DohSettings(enabled: enabled ?? this.enabled, provider: provider ?? this.provider);
}

/// Глобальное состояние сети: прокси + DoH.
///
/// Singleton — читается [ApiClient] при старте и при каждом
/// `reconfigureNetwork()` после изменения настроек пользователем.
class ProxySettings extends ChangeNotifier {
  ProxySettings._();

  static final ProxySettings instance = ProxySettings._();

  ProxyConfig _proxy = const ProxyConfig();
  DohSettings _doh = const DohSettings();
  bool _loaded = false;

  ProxyConfig get proxy => _proxy;
  DohSettings get doh => _doh;
  bool get isLoaded => _loaded;

  final SecureStorageHelper _secureStorage = SecureStorageHelper();

  /// Загружает настройки из хранилищ (однократно, далее из кэша).
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final typeIndex = prefs.getInt('net_proxy_type') ?? 0;
      final host = prefs.getString('net_proxy_host') ?? '';
      final port = prefs.getInt('net_proxy_port') ?? 0;
      final user = prefs.getString('net_proxy_user');
      final pass = await _secureStorage.getProxyPassword();
      final dohEnabled = prefs.getBool('net_doh_enabled') ?? false;
      final dohProvider = prefs.getString('net_doh_provider') ?? 'cloudflare';

      _proxy = ProxyConfig(
        type: ProxyType.values[typeIndex.clamp(0, ProxyType.values.length - 1)],
        host: host,
        port: port,
        username: user,
        password: pass,
      );
      _doh = DohSettings(enabled: dohEnabled, provider: dohProvider);
      _loaded = true;
    } catch (e) {
      logger.w('ProxySettings: load failed: $e');
      _loaded = true;
    }
  }

  /// Сохраняет и применяет новую конфигурацию прокси.
  Future<void> setProxy(ProxyConfig config) async {
    _proxy = config;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('net_proxy_type', config.type.index);
      await prefs.setString('net_proxy_host', config.host);
      await prefs.setInt('net_proxy_port', config.port);
      if (config.hasAuth) {
        await prefs.setString('net_proxy_user', config.username!);
        await _secureStorage.setProxyPassword(config.password ?? '');
      } else {
        await prefs.remove('net_proxy_user');
        await _secureStorage.deleteProxyPassword();
      }
    } catch (e) {
      logger.w('ProxySettings: persist failed: $e');
    }
  }

  /// Сохраняет и применяет настройки DoH.
  Future<void> setDoh(DohSettings settings) async {
    _doh = settings;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('net_doh_enabled', settings.enabled);
      await prefs.setString('net_doh_provider', settings.provider);
    } catch (e) {
      logger.w('ProxySettings: persist DoH failed: $e');
    }
  }
}
