// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../utils/logger.dart';
import 'api_client.dart';

/// Класс радиоканала.
enum LinkClass {
  /// Нет сети
  offline,

  /// Edge / GPRS / 2G — оператор «порезал» сеть (типично при ЧС)
  edge,

  /// 3G / H / H+ — медленная мобильная сеть
  h,

  /// 4G / 5G / Wi-Fi — всё хорошо
  broadband,
}

/// Человекочитаемые названия (для экрана ЧС и логов).
extension LinkClassLabel on LinkClass {
  String get label {
    switch (this) {
      case LinkClass.offline:
        return 'Нет сети';
      case LinkClass.edge:
        return 'Edge / 2G';
      case LinkClass.h:
        return '3G / H';
      case LinkClass.broadband:
        return '4G / 5G / Wi-Fi';
    }
  }
}

/// Снимок качества сети — результат одного измерения.
class NetworkQualitySnapshot {
  const NetworkQualitySnapshot({
    required this.linkClass,
    required this.rttMs,
    required this.bandwidthKbps,
    required this.cellular,
    required this.at,
  });

  final LinkClass linkClass;

  /// Медиана RTT мелких проб, мс (0 — не мерилось)
  final int rttMs;

  /// Оценка пропускной способности, Кбит/с (0 — не мерилось)
  final int bandwidthKbps;

  /// Мобильная сеть (не Wi-Fi/Ethernet)
  final bool cellular;

  final DateTime at;
}

/// Монитор качества сети — «глаза» режима ЧС.
///
/// При объявлении беспилотной опасности операторы режут мобильную
/// сеть: вместо 4G/5G остаются только H или вообще Edge. Мессенджер
/// должен заметить это сам и перестроиться в ультра-экономный режим —
/// сообщения доходят, как у аськи на диал-апе.
///
/// Как меряем (минимум трафика, без магии):
///
/// 1. connectivity_plus — тип транспорта. Wi-Fi/Ethernet/VPN →
///    broadband без проб. Нет сети → offline.
/// 2. RTT: 3 крошечных GET /health (медиана). LTE: 40–150 мс,
///    H: 250–700 мс, Edge: 600–2000 мс.
/// 3. Полоса: GET /sync/net-probe?size=12288 (~12 КБ), не чаще раза
///    в 3 минуты и только если сеть уже подозрительная (RTT ≥ 350 мс).
///    На Edge это 1–4 секунды — оно и есть измерение.
///
/// Классификация консервативная (побеждает худшая из оценок): лучше
/// уйти в экономный режим на пару минут раньше, чем остаться без
/// связи. Переключение класса защищено от «дребезга»: 2 плохие пробы
/// подряд на переключение, 3 хорошие на восстановление.
class NetworkQualityMonitor {
  NetworkQualityMonitor._();

  static final NetworkQualityMonitor instance = NetworkQualityMonitor._();

  final Connectivity _connectivity = Connectivity();
  ApiClient? _api;

  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _started = false;
  bool _firstStable = false;

  /// Стабильный класс линка (после защиты от дребезга).
  final ValueNotifier<LinkClass> linkClass =
      ValueNotifier<LinkClass>(LinkClass.broadband);

  /// Последний снимок качества (для экрана ЧС).
  final ValueNotifier<NetworkQualitySnapshot?> lastSnapshot =
      ValueNotifier<NetworkQualitySnapshot?>(null);

  int _stableBadSamples = 0;
  int _stableGoodSamples = 0;
  DateTime _lastBandwidthProbe = DateTime.fromMillisecondsSinceEpoch(0);

  // ─── Пороги ────────────────────────────────────────────────────
  /// RTT выше — почти наверняка Edge/2G
  static const int _edgeRttMs = 900;

  /// RTT выше — похоже на H/3G
  static const int _hRttMs = 350;

  /// Полоса ниже — Edge
  static const int _edgeBandwidthKbps = 150;

  /// Полоса ниже — H
  static const int _hBandwidthKbps = 900;

  /// Плохих проб подряд до переключения в плохой класс
  static const int _badSamplesToSwitch = 2;

  /// Хороших проб подряд до возврата в broadband
  static const int _goodSamplesToRecover = 3;

  /// Размер пробы полосы (байт)
  static const int _bandwidthProbeBytes = 12288;

  // ─── Жизненный цикл ────────────────────────────────────────────

  /// Запуск. api — клиент для проб (/health, /sync/net-probe).
  void initialize(ApiClient api) {
    _api = api;
    start();
  }

  void start() {
    if (_started) return;
    _started = true;

    _connectivitySub = _connectivity.onConnectivityChanged.listen(
      _onTransportChanged,
      onError: (Object e) =>
          logger.w('NetQualityMonitor: ошибка connectivity: $e'),
    );

    _scheduleNextProbe(initial: true);
    logger.i('NetQualityMonitor: запущен');
  }

  Future<void> dispose() async {
    _started = false;
    _timer?.cancel();
    _timer = null;
    await _connectivitySub?.cancel();
    _connectivitySub = null;
  }

  // ─── Интервалы проб: в плохой сети — реже (берегём трафик) ─────
  Duration get _probeInterval {
    // Пока первый стабильный класс не установлен — щупаем часто,
    // чтобы авто-ЧС сработал за десятки секунд, а не за минуты
    if (!_firstStable) return const Duration(seconds: 15);
    switch (linkClass.value) {
      case LinkClass.offline:
        return const Duration(seconds: 30);
      case LinkClass.edge:
      case LinkClass.h:
        return const Duration(seconds: 150);
      case LinkClass.broadband:
        return const Duration(seconds: 60);
    }
  }

  void _scheduleNextProbe({bool initial = false}) {
    _timer?.cancel();
    _timer = Timer(
      initial ? const Duration(seconds: 10) : _probeInterval,
      _probeCycle,
    );
  }

  // ─── Смена транспорта (Wi-Fi ↔ мобильная, offline) ────────────
  void _onTransportChanged(List<ConnectivityResult> results) {
    if (!_started) return;
    final hasNone =
        results.isEmpty || results.contains(ConnectivityResult.none);
    final hasFast = results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet) ||
        results.contains(ConnectivityResult.vpn);

    if (hasNone) {
      _applyTransportClass(LinkClass.offline);
      return;
    }
    if (hasFast) {
      _resetDebounce();
      _applyTransportClass(LinkClass.broadband);
      return;
    }
    // Ушли на мобильную сеть — меряем немедленно, без ожидания таймера
    _timer?.cancel();
    _probeCycle();
  }

  /// Мгновенная смена класса (когда проба бессмысленна: offline / Wi-Fi).
  void _applyTransportClass(LinkClass cls) {
    _firstStable = true;
    if (linkClass.value != cls) {
      linkClass.value = cls;
      logger.i('NetQualityMonitor: класс ${cls.label} (по типу транспорта)');
    }
    if (cls == LinkClass.broadband) {
      lastSnapshot.value = NetworkQualitySnapshot(
        linkClass: cls,
        rttMs: 0,
        bandwidthKbps: 0,
        cellular: false,
        at: DateTime.now(),
      );
    }
  }

  void _resetDebounce() {
    _stableBadSamples = 0;
    _stableGoodSamples = 0;
  }

  // ─── Основной цикл измерений ───────────────────────────────────
  Future<void> _probeCycle() async {
    if (!_started || _api == null) return;
    try {
      final results = await _connectivity.checkConnectivity();
      final hasNone =
          results.isEmpty || results.contains(ConnectivityResult.none);
      final hasFast = results.contains(ConnectivityResult.wifi) ||
          results.contains(ConnectivityResult.ethernet) ||
          results.contains(ConnectivityResult.vpn);

      if (hasNone) {
        _applyTransportClass(LinkClass.offline);
        return;
      }
      if (hasFast) {
        _applyTransportClass(LinkClass.broadband);
        return;
      }

      // Мобильная сеть: меряем RTT
      final rttMs = await _measureRtt();
      if (rttMs == null) {
        // /health вообще не отвечает — проблемы с сервером/прокси.
        // Класс не меняем: транспортный фолбэк разрулит это сам.
        logger.w('NetQualityMonitor: пробы RTT не удались');
        return;
      }

      // Полосу меряем только если сеть уже подозрительная (RTT ≥ H):
      // на быстрой сети лишний трафик не нужен
      int bandwidthKbps = 0;
      if (rttMs >= _hRttMs &&
          DateTime.now().difference(_lastBandwidthProbe) >
              const Duration(minutes: 3)) {
        _lastBandwidthProbe = DateTime.now();
        bandwidthKbps = await _measureBandwidth() ?? 0;
      }

      final measured = _classify(rttMs, bandwidthKbps);
      lastSnapshot.value = NetworkQualitySnapshot(
        linkClass: measured,
        rttMs: rttMs,
        bandwidthKbps: bandwidthKbps,
        cellular: true,
        at: DateTime.now(),
      );
      _onMeasured(measured);
    } catch (e) {
      logger.w('NetQualityMonitor: проба не удалась: $e');
    } finally {
      if (_started) _scheduleNextProbe();
    }
  }

  /// Консервативная классификация: побеждает худшая из оценок.
  LinkClass _classify(int rttMs, int bandwidthKbps) {
    var cls = LinkClass.broadband;
    if (rttMs >= _edgeRttMs) {
      cls = LinkClass.edge;
    } else if (rttMs >= _hRttMs) {
      cls = LinkClass.h;
    }
    if (bandwidthKbps <= 0) return cls;
    if (bandwidthKbps < _edgeBandwidthKbps) return LinkClass.edge;
    if (bandwidthKbps < _hBandwidthKbps && cls == LinkClass.broadband) {
      return LinkClass.h;
    }
    return cls;
  }

  // ─── Антидребезг: класс меняется только после подтверждения ───
  void _onMeasured(LinkClass measured) {
    if (measured == LinkClass.broadband) {
      _stableBadSamples = 0;
      if (linkClass.value != LinkClass.broadband) {
        _stableGoodSamples++;
        if (_stableGoodSamples >= _goodSamplesToRecover) {
          _stableGoodSamples = 0;
          _firstStable = true;
          linkClass.value = LinkClass.broadband;
          logger.i('NetQualityMonitor: класс 4G/5G (сеть восстановилась)');
        }
      } else {
        _stableGoodSamples = 0;
      }
      return;
    }

    _stableGoodSamples = 0;
    if (linkClass.value != measured) {
      _stableBadSamples++;
      if (_stableBadSamples >= _badSamplesToSwitch) {
        _stableBadSamples = 0;
        _firstStable = true;
        linkClass.value = measured;
        logger.i(
          'NetQualityMonitor: класс ${measured.label} — оператор режет сеть',
        );
      }
    } else {
      _stableBadSamples = 0;
    }
  }

  // ─── Пробы ─────────────────────────────────────────────────────

  /// RTT: 3 запроса к публичному /health, медиана.
  Future<int?> _measureRtt() async {
    final rtts = <int>[];
    for (var i = 0; i < 3; i++) {
      final sw = Stopwatch()..start();
      try {
        await _api!.get('/health');
        sw.stop();
        rtts.add(sw.elapsedMilliseconds);
      } catch (_) {
        sw.stop();
      }
      if (i < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    if (rtts.isEmpty) return null;
    rtts.sort();
    return rtts[rtts.length ~/ 2];
  }

  /// Полоса пропускания: один запрос ~12 КБ, оценка = биты/мс = Кбит/с.
  Future<int?> _measureBandwidth() async {
    final sw = Stopwatch()..start();
    try {
      await _api!.get(
        '/sync/net-probe',
        queryParameters: {'size': _bandwidthProbeBytes},
      );
      sw.stop();
      final elapsedMs = sw.elapsedMilliseconds;
      if (elapsedMs <= 0) return null;
      return (_bandwidthProbeBytes * 8 / elapsedMs).round();
    } catch (_) {
      return null;
    }
  }
}
