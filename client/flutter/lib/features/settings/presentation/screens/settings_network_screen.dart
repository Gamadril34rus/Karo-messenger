// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/network_configurator.dart';
import '../../../../core/network/proxy_config.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/charo_widgets.dart';
import '../../../../i18n/localizations_delegate.dart';
import 'settings_emergency_screen.dart';

/// Настройки сети — прокси SOCKS5/HTTP, DNS-over-HTTPS, режим ЧС.
///
/// Все параметры реально сохраняются (ProxySettings) и применяются
/// к ApiClient немедленно. Пароль прокси хранится в SecureStorage.
class SettingsNetworkScreen extends StatefulWidget {
  const SettingsNetworkScreen({super.key});

  @override
  State<SettingsNetworkScreen> createState() => _SettingsNetworkScreenState();
}

class _SettingsNetworkScreenState extends State<SettingsNetworkScreen> {
  final sl = GetIt.instance;

  bool _initialized = false;
  bool _proxyEnabled = false;
  String _proxyType = 'socks5'; // socks5 | http
  final _proxyHostController = TextEditingController(text: '');
  final _proxyPortController = TextEditingController(text: '1080');
  final _proxyUserController = TextEditingController();
  final _proxyPassController = TextEditingController();

  bool _dohEnabled = false;
  String _dohProvider = 'cloudflare';

  bool _wifiOnlyAutoDownload = true;

  // Состояние проверки подключения
  bool _testing = false;
  _ProxyTestResult? _testResult;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _proxyHostController.dispose();
    _proxyPortController.dispose();
    _proxyUserController.dispose();
    _proxyPassController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    await ProxySettings.instance.ensureLoaded();
    final prefs = await SharedPreferences.getInstance();

    if (!mounted) return;
    setState(() {
      final p = ProxySettings.instance.proxy;
      _proxyEnabled = p.enabled;
      _proxyType = p.type == ProxyType.http ? 'http' : 'socks5';
      _proxyHostController.text = p.host;
      _proxyPortController.text = p.port > 0 ? '${p.port}' : '1080';
      _proxyUserController.text = p.username ?? '';
      _proxyPassController.text = p.password ?? '';

      _dohEnabled = ProxySettings.instance.doh.enabled;
      _dohProvider = ProxySettings.instance.doh.provider;

      _wifiOnlyAutoDownload = prefs.getBool('net_wifi_only_auto_dl') ?? true;
      _initialized = true;
    });
  }

  /// Конфигурация прокси из полей ввода
  ProxyConfig _buildConfig({bool enabled = true}) {
    return ProxyConfig(
      type: !enabled
          ? ProxyType.direct
          : (_proxyType == 'http' ? ProxyType.http : ProxyType.socks5),
      host: _proxyHostController.text.trim(),
      port: int.tryParse(_proxyPortController.text.trim()) ?? 0,
      username: _proxyUserController.text.trim().isEmpty
          ? null
          : _proxyUserController.text.trim(),
      password: _proxyPassController.text.isEmpty
          ? null
          : _proxyPassController.text,
    );
  }

  /// Сохранить и применить настройки прокси + DoH
  Future<void> _applySettings() async {
    final config = _buildConfig(enabled: _proxyEnabled);
    await ProxySettings.instance.setProxy(config);

    final apiClient = sl<ApiClient>();
    apiClient.reconfigureNetwork();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Настройки сети применены'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  /// Проверка подключения через прокси-кандидата: поднимаем отдельный Dio
  /// с той же конфигурацией и идём на /health. После теста восстанавливаем
  /// конфигурацию основного клиента.
  Future<void> _testProxy() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });

    final candidate = _buildConfig(enabled: true);
    final stopwatch = Stopwatch()..start();

    final testDio = Dio(
      BaseOptions(
        baseUrl: AppConstants.apiBaseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        headers: {'Accept': 'application/json'},
      ),
    );
    configureDioNetwork(testDio, candidate, ProxySettings.instance.doh);

    try {
      final response = await testDio.get('/health');
      stopwatch.stop();
      final ok = response.statusCode == 200;
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = _ProxyTestResult(
          ok: ok,
          latencyMs: stopwatch.elapsedMilliseconds,
          details: ok ? 'Сервер доступен' : 'Неожиданный ответ сервера',
        );
      });
    } catch (e) {
      stopwatch.stop();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = _ProxyTestResult(
          ok: false,
          latencyMs: null,
          details: _describeError(e),
        );
      });
    } finally {
      // Тест мог переключить SOCKS5-мост — возвращаем основному клиенту
      // его сохранённую конфигурацию
      try {
        sl<ApiClient>().reconfigureNetwork();
      } catch (_) {}
    }
  }

  String _describeError(Object e) {
    if (e is DioException) {
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return 'Таймаут — прокси не отвечает';
        case DioExceptionType.connectionError:
          return 'Не удалось подключиться — проверьте адрес, порт и учётные данные';
        case DioExceptionType.badResponse:
          return 'Прокси ответил ошибкой ${e.response?.statusCode}';
        default:
          return 'Ошибка: ${e.message ?? e}';
      }
    }
    return 'Ошибка: $e';
  }

  Future<void> _setDohEnabled(bool value) async {
    await ProxySettings.instance.setDoh(
      ProxySettings.instance.doh.copyWith(enabled: value),
    );
    sl<ApiClient>().reconfigureNetwork();
    if (mounted) setState(() => _dohEnabled = value);
  }

  Future<void> _setDohProvider(String provider) async {
    await ProxySettings.instance.setDoh(
      ProxySettings.instance.doh.copyWith(provider: provider),
    );
    sl<ApiClient>().reconfigureNetwork();
    if (mounted) setState(() => _dohProvider = provider);
  }

  Future<void> _setWifiOnly(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('net_wifi_only_auto_dl', value);
    if (mounted) setState(() => _wifiOnlyAutoDownload = value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(CharoLocalizations.of(context)['network_proxy']),
      ),
      body: !_initialized
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                // ─── Proxy ────────────────────────────────────────────
                CharoSection(
                  title: 'Прокси',
                  children: [
                    CharoSwitchTile(
                      icon: Icons.swap_horiz_outlined,
                      iconColor: context.colors.primary,
                      title: 'Прокси',
                      subtitle:
                          'Туннелирование трафика через ваш сервер — работает при блокировках',
                      value: _proxyEnabled,
                      onChanged: (v) {
                        setState(() => _proxyEnabled = v);
                        if (!v) _applySettings();
                      },
                    ),
                  ],
                ),

                if (_proxyEnabled) ...[
                  CharoCard(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        // Тип прокси
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: SegmentedButton(
                            segments: const [
                              ButtonSegment(
                                value: 'socks5',
                                label: Text('SOCKS5'),
                              ),
                              ButtonSegment(value: 'http', label: Text('HTTP')),
                            ],
                            selected: {_proxyType},
                            onSelectionChanged: (v) =>
                                setState(() => _proxyType = v.first),
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: _proxyHostController,
                                decoration: const InputDecoration(
                                  labelText: 'Адрес сервера',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 1,
                              child: TextField(
                                controller: _proxyPortController,
                                decoration: const InputDecoration(
                                  labelText: 'Порт',
                                ),
                                keyboardType: TextInputType.number,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _proxyUserController,
                                decoration: const InputDecoration(
                                  labelText: 'Логин (опционально)',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _proxyPassController,
                                decoration: const InputDecoration(
                                  labelText: 'Пароль',
                                ),
                                obscureText: true,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _testing ? null : _testProxy,
                                style: OutlinedButton.styleFrom(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                child: _testing
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Text('Проверить'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: FilledButton(
                                onPressed: _applySettings,
                                style: FilledButton.styleFrom(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                child: const Text('Сохранить'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  if (_testResult != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _testResult!.ok ? Icons.check_circle : Icons.cancel,
                            color: _testResult!.ok
                                ? context.success
                                : context.colors.error,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _testResult!.ok
                                  ? 'Подключение работает · ${_testResult!.latencyMs} мс'
                                  : _testResult!.details,
                              style: context.typography.bodyMedium?.copyWith(
                                color: _testResult!.ok
                                    ? context.success
                                    : context.colors.error,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],

                // ─── DNS-over-HTTPS ──────────────────────────────────
                CharoSection(
                  title: 'DNS-over-HTTPS',
                  children: [
                    CharoSwitchTile(
                      icon: Icons.shield_outlined,
                      iconColor: const Color(0xFF10B981),
                      title: 'Использовать DoH',
                      subtitle: 'Обход DNS-блокировок и отравления кэша',
                      value: _dohEnabled,
                      onChanged: _setDohEnabled,
                    ),
                    if (_dohEnabled)
                      CharoTile(
                        icon: Icons.dns_outlined,
                        iconColor: _dohProvider == 'cloudflare'
                            ? const Color(0xFF2563EB)
                            : _dohProvider == 'google'
                            ? const Color(0xFF10B981)
                            : const Color(0xFFEF4444),
                        title: _dohProviderLabel(_dohProvider),
                        subtitle: 'Провайдер DoH',
                        onTap: _pickDohProvider,
                      ),
                  ],
                ),

                // ─── Режим ЧС ──────────────────────────────────────
                CharoSection(
                  title: 'Устойчивость связи',
                  children: [
                    CharoTile(
                      icon: Icons.warning_amber_rounded,
                      iconColor: const Color(0xFFE31937),
                      title: 'Режим ЧС',
                      subtitle:
                          'Экономия батареи и трафика при беспилотной опасности и блэкаутах',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const SettingsEmergencyScreen(),
                        ),
                      ),
                    ),
                  ],
                ),

                // ─── Auto-download ───────────────────────────────────
                CharoSection(
                  title: 'Автоскачивание',
                  children: [
                    CharoSwitchTile(
                      icon: Icons.wifi_outlined,
                      iconColor: const Color(0xFF06B6D4),
                      title: 'Только по Wi-Fi',
                      subtitle: 'Не скачивать медиа по мобильной сети',
                      value: _wifiOnlyAutoDownload,
                      onChanged: _setWifiOnly,
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  String _dohProviderLabel(String provider) {
    switch (provider) {
      case 'google':
        return 'Google (8.8.8.8)';
      case 'quad9':
        return 'Quad9 (9.9.9.9)';
      case 'cloudflare':
      default:
        return 'Cloudflare (1.1.1.1)';
    }
  }

  void _pickDohProvider() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Провайдер DoH',
                style: context.typography.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              CharoTile(
                title: 'Cloudflare (1.1.1.1)',
                trailing: _dohProvider == 'cloudflare'
                    ? Icon(Icons.check_circle, color: context.colors.primary)
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _setDohProvider('cloudflare');
                },
              ),
              CharoTile(
                title: 'Google (8.8.8.8)',
                trailing: _dohProvider == 'google'
                    ? Icon(Icons.check_circle, color: context.colors.primary)
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _setDohProvider('google');
                },
              ),
              CharoTile(
                title: 'Quad9 (9.9.9.9)',
                trailing: _dohProvider == 'quad9'
                    ? Icon(Icons.check_circle, color: context.colors.primary)
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _setDohProvider('quad9');
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Результат проверки прокси
class _ProxyTestResult {
  final bool ok;
  final int? latencyMs;
  final String details;

  const _ProxyTestResult({
    required this.ok,
    required this.latencyMs,
    required this.details,
  });
}
