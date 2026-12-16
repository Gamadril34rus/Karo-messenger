// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
//
// Точка входа настройки сети для Dio. На нативных платформах подключает
// реальную реализацию (прокси + DoH), на вебе — заглушку: браузер
// управляет прокси и DNS самостоятельно.
export 'io_http_stub.dart' if (dart.library.io) 'io_http_native.dart';
