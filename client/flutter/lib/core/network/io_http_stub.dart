// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:dio/dio.dart';

import 'proxy_config.dart';

/// Веб-заглушка: на веб-платформе прокси и DNS управляются браузером,
/// приложение не может перехватить сокеты.
void configureDioNetwork(Dio dio, ProxyConfig proxy, DohSettings doh) {
  // no-op on web
}
