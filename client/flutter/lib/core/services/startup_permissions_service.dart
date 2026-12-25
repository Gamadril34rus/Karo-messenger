// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/logger.dart';

/// Запрос всех разрешений пачкой при первом входе.
///
/// Как в привычных мессенджерах: сразу после успешного логина
/// Android показывает все системные диалоги один за другим —
/// уведомления, контакты, камера, микрофон, геолокация, медиа.
/// Отказ не блокирует вход: функциям, которым не дали разрешение,
/// система сама покажет свой диалог в момент первого использования.
///
/// На десктопах и в вебе запрашивать нечего — методы тихо завершаются.
class StartupPermissionsService {
  StartupPermissionsService._();
  static final StartupPermissionsService instance =
      StartupPermissionsService._();

  static const String _prefKey = 'startup_permissions_requested';

  /// Запросить пачкой, если ещё не спрашивали. Вызывается из AuthBloc
  /// сразу после emit(AuthAuthenticated) — каждый из 5 путей входа.
  Future<void> requestIfFirstLogin() async {
    if (kIsWeb || Platform.isWindows || Platform.isLinux) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefKey) ?? false) return;
      await requestAll();
      await prefs.setBool(_prefKey, true);
    } catch (e) {
      logger.w('StartupPermissions: $e');
    }
  }

  /// Сам запрос: уведомления → камера → микрофон → контакты →
  /// геолокация → медиа. Порядок выбран по «важности» для мессенджера.
  Future<void> requestAll() async {
    if (kIsWeb || Platform.isWindows || Platform.isLinux) return;
    try {
      // Android 13+: уведомления без разрешения не приходят вовсе
      await Permission.notification.request();
      await Permission.camera.request();
      await Permission.microphone.request();
      await Permission.contacts.request();
      await Permission.locationWhenInUse.request();
      // Android 13+: гранулярный доступ к фото/видео
      await Permission.photos.request();
      await Permission.videos.request();
    } catch (e) {
      logger.w('StartupPermissions request: $e');
    }
  }
}
