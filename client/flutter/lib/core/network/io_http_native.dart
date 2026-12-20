// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../utils/logger.dart';
import 'proxy_config.dart';

/// Нативная настройка сети для Dio: прокси (HTTP / SOCKS5) + DoH.
///
/// Как это работает:
///
/// 1. **HTTP-прокси** — HttpClient.findProxy + addProxyCredentials.
///
/// 2. **SOCKS5** — поднимается локальный мост [_Socks5Bridge]: HttpClient
///    отправляет «CONNECT host:port» на 127.0.0.1, мост устанавливает
///    SOCKS5-соединение с реальным прокси и прозрачно проксирует байты.
///    TLS внутри туннеля завершается HttpClient с корректным SNI,
///    поэтому сертификаты проверяются штатно.
///
/// 3. **DoH** — домены API резолвятся через DNS-over-HTTPS (Cloudflare/
///    Google/Quad9) мимо отравленного системного DNS, подключение идёт
///    сразу на IP с Host-заголовком. Сертификат валидируется по
///    CN/SAN-домену и издателю из списка доверенных CA.

/// Пубтичная точка входа (см. network_configurator.dart).
void configureDioNetwork(Dio dio, ProxyConfig proxy, DohSettings doh) {
  final client = HttpClient();
  _DohHostMapper? mapper;

  // ─── Прокси ─────────────────────────────────────────────────
  if (proxy.enabled && proxy.type == ProxyType.http) {
    client.findProxy = (uri) => 'PROXY ${proxy.host}:${proxy.port}';
    if (proxy.hasAuth) {
      client.addProxyCredentials(
        proxy.host,
        proxy.port,
        'basic',
        HttpClientBasicCredentials(proxy.username!, proxy.password ?? ''),
      );
    }
  } else if (proxy.enabled && proxy.type == ProxyType.socks5) {
    final bridge = _Socks5BridgeRegistry.instance.bridgeFor(proxy);
    client.findProxy = (uri) => 'PROXY 127.0.0.1:${bridge.port}';
  }

  // ─── DoH ────────────────────────────────────────────────────
  if (doh.enabled) {
    mapper = _DohHostMapper(doh);
    client.badCertificateCallback = (cert, host, port) =>
        mapper!.validateCertificate(cert, host);
    dio.interceptors.insert(0, _DohInterceptor(mapper));
  } else {
    dio.interceptors.removeWhere((i) => i is _DohInterceptor);
  }

  dio.httpClientAdapter = IOHttpClientAdapter()..createHttpClient = () => client;
}

// ─── SOCKS5 → локальный HTTP CONNECT мост ─────────────────────────

class _Socks5BridgeRegistry {
  _Socks5BridgeRegistry._();
  static final _Socks5BridgeRegistry instance = _Socks5BridgeRegistry._();

  _Socks5Bridge? _bridge;

  /// Возвращает мост для данного прокси. Если прокси сменился —
  /// старый мост закрывается, поднимается новый.
  _Socks5Bridge bridgeFor(ProxyConfig proxy) {
    final existing = _bridge;
    if (existing != null && existing.matches(proxy)) {
      return existing;
    }
    existing?.close();
    final bridge = _Socks5Bridge(proxy);
    _bridge = bridge;
    bridge.start();
    return bridge;
  }

  void shutdown() {
    _bridge?.close();
    _bridge = null;
  }
}

class _Socks5Bridge {
  final ProxyConfig proxy;
  ServerSocket? _server;
  int port = 0;

  _Socks5Bridge(this.proxy);

  bool matches(ProxyConfig other) => proxy.isSameServer(other);

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = _server!.port;
    logger.i('SOCKS5 bridge: слушаю 127.0.0.1:$port → ${proxy.host}:${proxy.port}');
    _server!.listen(_onClient, onError: (e) => logger.w('SOCKS5 bridge server error: $e'));
  }

  Future<void> close() async {
    try {
      await _server?.close();
    } catch (_) {}
    _server = null;
  }

  Future<void> _onClient(Socket client) async {
    client.timeout(const Duration(seconds: 15));
    try {
      // 1. Читаем HTTP CONNECT-запрос
      final reader = _SocketReader(client);
      final header = await reader.readUntil('\r\n\r\n');
      final firstLine = utf8.decode(header).split('\r\n').first;
      final parts = firstLine.split(' ');
      if (parts.length < 2 || parts[0].toUpperCase() != 'CONNECT') {
        client.add(utf8.encode('HTTP/1.1 405 Method Not Allowed\r\n\r\n'));
        await client.flush();
        client.destroy();
        return;
      }
      final target = parts[1].split(':');
      final host = target[0];
      final port = target.length > 1 ? int.tryParse(target[1]) ?? 443 : 443;

      // 2. SOCKS5-хендшейк с реальным прокси
      final upstream = await Socket.connect(
        proxy.host,
        proxy.port,
        timeout: const Duration(seconds: 10),
      );
      final up = _SocketReader(upstream);

      // greeting
      final useAuth = proxy.hasAuth;
      upstream.add(Uint8List.fromList(
          useAuth ? [0x05, 0x02, 0x00, 0x02] : [0x05, 0x01, 0x00]));
      await upstream.flush();
      final greeting = await up.readExactly(2);
      if (greeting[0] != 0x05) throw const SocketException('Неверная версия SOCKS');
      final method = greeting[1];

      if (method == 0x02) {
        // username/password auth (RFC 1929)
        final user = utf8.encode(proxy.username ?? '');
        final pass = utf8.encode(proxy.password ?? '');
        if (user.isEmpty || user.length > 255 || pass.length > 255) {
          throw const SocketException('Неверные учётные данные SOCKS5');
        }
        final authReq = <int>[0x01, user.length, ...user, pass.length, ...pass];
        upstream.add(Uint8List.fromList(authReq));
        await upstream.flush();
        final authReply = await up.readExactly(2);
        if (authReply[1] != 0x00) throw const SocketException('SOCKS5: аутентификация отклонена');
      } else if (method != 0x00) {
        throw const SocketException('SOCKS5: метод аутентификации не поддерживается');
      }

      // CONNECT-запрос (DOMAINNAME)
      final hostBytes = utf8.encode(host);
      final req = <int>[
        0x05, 0x01, 0x00, 0x03, hostBytes.length, ...hostBytes, port >> 8, port & 0xFF,
      ];
      upstream.add(Uint8List.fromList(req));
      await upstream.flush();

      // ответ: VER REP RSV ATYP + addr + port
      final head = await up.readExactly(4);
      if (head[1] != 0x00) {
        throw SocketException('SOCKS5: соединение отклонено (код ${head[1]})');
      }
      final atyp = head[3];
      var addrLen = 0;
      if (atyp == 0x01) {
        addrLen = 4;
      } else if (atyp == 0x03) {
        final lenByte = await up.readExactly(1);
        addrLen = lenByte[0];
      } else if (atyp == 0x04) {
        addrLen = 16;
      } else {
        throw const SocketException('SOCKS5: неизвестный тип адреса');
      }
      await up.readExactly(addrLen + 2); // адрес + порт — пропускаем

      // 3. Отвечаем HTTP-клиенту и переключаемся в режим проксирования
      client.add(utf8.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
      await client.flush();

      // остаток данных из буфера чтения upstream (если успели прилететь)
      final buffered = up.takeBuffered();
      if (buffered.isNotEmpty) client.add(buffered);
      final clientBuffered = reader.takeBuffered();
      if (clientBuffered.isNotEmpty) upstream.add(clientBuffered);

      client.listen(
        (data) => upstream.add(data),
        onDone: () => upstream.destroy(),
        onError: (_) => upstream.destroy(),
      );
      upstream.listen(
        (data) => client.add(data),
        onDone: () => client.destroy(),
        onError: (_) => client.destroy(),
      );
    } catch (e) {
      logger.w('SOCKS5 bridge: туннель не установлен: $e');
      try {
        client.add(utf8.encode('HTTP/1.1 502 Bad Gateway\r\n\r\n'));
        await client.flush();
      } catch (_) {}
      client.destroy();
    }
  }
}

/// Буферизованный читатель сокета: readExactly(n) / readUntil(marker)
class _SocketReader {
  final Socket socket;
  final StreamController<Uint8List> _buffered = StreamController<Uint8List>.broadcast();

  _SocketReader(this.socket) {
    // никакой подписки: слушаем через listen ниже
  }

  StreamSubscription<Uint8List>? _sub;
  final List<int> _pending = <int>[];
  final List<Completer<void>> _waiters = <Completer<void>>[];

  void _ensureListening() {
    _sub ??= socket.listen(
      (data) {
        _pending.addAll(data);
        _notify();
      },
      onDone: () {
        _notify();
      },
      onError: (_) {
        _notify();
      },
    );
  }

  void _notify() {
    while (_waiters.isNotEmpty) {
      final w = _waiters.removeAt(0);
      if (!w.isCompleted) w.complete();
    }
  }

  Future<Uint8List> readExactly(int count, {Duration timeout = const Duration(seconds: 15)}) async {
    _ensureListening();
    while (_pending.length < count) {
      if (_buffered.isClosed && _pending.isEmpty) {
        throw const SocketException('Соединение закрыто');
      }
      final completer = Completer<void>();
      _waiters.add(completer);
      await completer.future.timeout(timeout);
    }
    final result = Uint8List.fromList(_pending.sublist(0, count));
    _pending.removeRange(0, count);
    return result;
  }

  Future<Uint8List> readUntil(String marker, {Duration timeout = const Duration(seconds: 15)}) async {
    final markerBytes = utf8.encode(marker);
    _ensureListening();
    var deadline = DateTime.now().add(timeout);
    while (true) {
      final idx = _indexOfSublist(_pending, markerBytes);
      if (idx >= 0) {
        final result = Uint8List.fromList(_pending.sublist(0, idx));
        _pending.removeRange(0, idx + markerBytes.length);
        return result;
      }
      if (DateTime.now().isAfter(deadline)) {
        throw const SocketException('Таймаут чтения из сокета');
      }
      final completer = Completer<void>();
      _waiters.add(completer);
      try {
        await completer.future.timeout(deadline.difference(DateTime.now()) + const Duration(milliseconds: 100));
      } catch (_) {
        throw const SocketException('Таймаут чтения из сокета');
      }
    }
  }

  /// Данные, прочитанные «лишком рано» (после хендшейка) — отдать вызывающему.
  Uint8List takeBuffered() {
    final result = Uint8List.fromList(_pending);
    _pending.clear();
    return result;
  }

  int _indexOfSublist(List<int> list, List<int> sub) {
    if (sub.isEmpty || list.length < sub.length) return -1;
    for (var i = 0; i <= list.length - sub.length; i++) {
      var ok = true;
      for (var j = 0; j < sub.length; j++) {
        if (list[i + j] != sub[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return i;
    }
    return -1;
  }
}

// ─── DNS-over-HTTPS ─────────────────────────────────────────────

class _DohProvider {
  final String host;
  final List<String> bootstrapIps;
  const _DohProvider(this.host, this.bootstrapIps);
}

const _dohProviders = <String, _DohProvider>{
  'cloudflare': _DohProvider('cloudflare-dns.com', ['1.1.1.1', '1.0.0.1']),
  'google': _DohProvider('dns.google', ['8.8.8.8', '8.8.4.4']),
  'quad9': _DohProvider('dns.quad9.net', ['9.9.9.9', '149.112.112.112']),
};

class _DohEntry {
  final String ip;
  final DateTime expiresAt;
  _DohEntry(this.ip, this.expiresAt);

  bool get isValid => DateTime.now().isBefore(expiresAt);
}

class _DohHostMapper {
  final DohSettings settings;
  final Map<String, _DohEntry> _cache = <String, _DohEntry>{};

  _DohHostMapper(this.settings);

  /// Резолвит домен через DoH (bootstrap-подключение идёт на известные IP,
  /// сертификаты которых содержат эти же IP в SAN — TLS валиден штатно).
  Future<String?> resolve(String host) async {
    if (_isIp(host)) return host;
    final cached = _cache[host];
    if (cached != null && cached.isValid) return cached.ip;

    final provider = _dohProviders[settings.provider] ?? _dohProviders['cloudflare']!;
    for (final ip in provider.bootstrapIps) {
      try {
        final answer = await _query(ip, provider.host, host).timeout(
          const Duration(seconds: 5),
        );
        if (answer != null) {
          _cache[host] = _DohEntry(answer, DateTime.now().add(const Duration(minutes: 5)));
          return answer;
        }
      } catch (_) {
        // пробуем следующий bootstrap-IP
      }
    }
    return null;
  }

  Future<String?> _query(String bootstrapIp, String providerHost, String domain) async {
    final socket = await SecureSocket.connect(
      bootstrapIp,
      443,
      timeout: const Duration(seconds: 5),
    );
    try {
      final request =
          'GET /dns-query?name=${Uri.encodeQueryComponent(domain)}&type=A HTTP/1.1\r\n'
          'Host: $providerHost\r\n'
          'Accept: application/dns-json\r\n'
          'Connection: close\r\n\r\n';
      socket.write(request);
      await socket.flush();

      final body = await socket.map(utf8.decode).join().timeout(const Duration(seconds: 5));
      final splitAt = body.indexOf('\r\n\r\n');
      if (splitAt < 0) return null;
      final json = jsonDecode(body.substring(splitAt + 4));
      if (json is! Map) return null;
      final answers = json['Answer'];
      if (answers is! List) return null;
      for (final a in answers) {
        if (a is Map && a['type'] == 1 && a['data'] is String) {
          return a['data'] as String;
        }
      }
      return null;
    } finally {
      socket.destroy();
    }
  }

  /// Валидация сертификата при подключении по IP (SNI = IP → cert mismatch).
  /// Принимаем только если Subject содержит наш домен, а издатель —
  /// известный публичный CA. Самоподписанный сертификат TSPU не пройдёт.
  bool validateCertificate(X509Certificate cert, String host) {
    final expectedDomain = _expectedDomain;
    final subject = cert.subject.toLowerCase();
    final issuer = cert.issuer.toLowerCase();

    if (expectedDomain == null) return false;
    if (!subject.contains(expectedDomain)) return false;

    const knownCAs = [
      "let's encrypt", 'r3', 'e1', 'isrg',
      'google trust', 'gts ca',
      'digicert', 'cloudflare', 'globalsign', 'sectigo',
      'amazon', 'godaddy', 'comodo',
    ];
    return knownCAs.any(issuer.contains);
  }

  /// Домен, который мы ожидаем в сертификате (последние две метки хоста
  /// из baseUrl — например api.charo.chat → charo.chat).
  String? get _expectedDomain => _expectedHost;
  static String? _expectedHost;

  // устанавливается [_DohInterceptor] перед запросом
  // ignore: use_setters_to_change_properties
  void setExpectedHost(String host) {
    final parts = host.split('.');
    if (parts.length >= 2) {
      _expectedHost = parts.sublist(parts.length - 2).join('.').toLowerCase();
    } else {
      _expectedHost = host.toLowerCase();
    }
  }

  bool _isIp(String host) {
    try {
      InternetAddress.tryParse(host);
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Переписывает запросы на IP-адрес (резолв через DoH) с Host-заголовком.
class _DohInterceptor extends Interceptor {
  final _DohHostMapper mapper;
  _DohInterceptor(this.mapper);

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final uri = options.uri;
    final host = uri.host;

    if (mapper._isIp(host) || !uri.scheme.startsWith('http')) {
      handler.next(options);
      return;
    }

    try {
      final ip = await mapper.resolve(host);
      if (ip == null || ip == host) {
        handler.next(options);
        return;
      }
      mapper.setExpectedHost(host);
      options.headers['Host'] = host;
      options.baseUrl = '${uri.scheme}://$ip';
    } catch (_) {
      // DoH не сработал — идём как обычно
    }
    handler.next(options);
  }
}
