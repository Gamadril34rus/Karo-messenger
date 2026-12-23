// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:get_it/get_it.dart';

import '../domain/charo_repository.dart';
import '../utils/logger.dart';

/// Фоновая синхронизация телефонной книги с каталогом ЧАРО — как в
/// привычных мессенджерах: сразу после входа номера уходят на сервер
/// один раз за сессию. Кто-то установил ЧАРО и указал свой номер —
/// он появится в ваших контактах уже к следующему открытию списка,
/// даже если экран «Контакты» вы не открывали.
class PhoneBookSyncService {
  PhoneBookSyncService._();

  static bool _syncedThisSession = false;

  /// Запустить в фоне (fire-and-forget). Первый вызов за сессию
  /// выполняет синхронизацию, повторные — игнорируются.
  static void syncInBackground() {
    if (_syncedThisSession) return;
    _syncedThisSession = true;
    _sync().catchError((_) {});
  }

  /// Сброс флага (например, после выхода из аккаунта — следующий
  /// вход синхронизирует книгу заново).
  static void resetSession() {
    _syncedThisSession = false;
  }

  static Future<void> _sync() async {
    // Телефонная книга есть только на телефонах
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }

    try {
      final status =
          await FlutterContacts.permissions.request(PermissionType.read);
      final ok =
          status == PermissionStatus.granted ||
          status == PermissionStatus.limited;
      if (!ok) {
        logger.i('PhoneBookSync: нет доступа к контактам — пропуск');
        return;
      }

      final contacts =
          await FlutterContacts.getAll(properties: {ContactProperty.phone});
      final phones = <String>[];
      for (final c in contacts) {
        if (c.phones.isNotEmpty) phones.add(c.phones.first.number);
      }
      if (phones.isEmpty) return;

      final repo = GetIt.instance<CharoRepository>();
      final result = await repo.syncContacts(phones);
      logger.i(
        'PhoneBookSync: совпавших ${result['total'] ?? 0}, '
        'добавлено в контакты ${result['added'] ?? 0}',
      );
    } catch (e) {
      // Сервер может быть недоступен — это не ошибка приложения,
      // экран «Контакты» повторит попытку при открытии.
      logger.w('PhoneBookSync failed (offline?): $e');
    }
  }
}
