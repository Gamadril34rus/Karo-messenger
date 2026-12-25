// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:shared_preferences/shared_preferences.dart';

import '../nostr/nostr_service.dart';
import '../storage/local_db.dart' as db;
import '../storage/secure_storage.dart';

/// Локальный аккаунт ЧАРО. Собственного сервера у мессенджера нет:
/// аккаунт живёт на устройстве (ключи и переписка — в локальной БД),
/// а связь с собеседниками идёт через публичные Nostr-релеи.
///
/// При регистрации пользователь вводит имя и номер телефона: номер
/// (в виде хеша) публикуется в каталог на релеях — по нему знакомые
/// из телефонной книги находят вас в ЧАРО без обмена ID вручную.
class AutonomousService {
  /// Маркерный токен локальной сессии.
  static const String localToken = 'autonomous-local-session';

  /// ID локального пользователя. Генерируется один раз на устройство.
  static String? _localUserId;

  /// ID текущего устройства (или заглушка до первого входа).
  static String get localUserId => _localUserId ?? 'local-user';

  /// Установить ID устройства (при восстановлении сессии).
  static void setLocalUserId(String uid) => _localUserId = uid;

  /// Активен ли локальный аккаунт. Выставляется при входе и при
  /// AuthCheckRequested, если в secure storage найден маркерный токен.
  static bool active = false;

  /// Надёжная проверка: static-флаг ИЛИ маркер в SharedPreferences.
  static Future<bool> isActive() async {
    if (active) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('autonomous_mode') ?? false) {
        active = true;
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Сбросить флаги локальной сессии (при выходе).
  static Future<void> deactivate() async {
    active = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('autonomous_mode');
    } catch (_) {}
  }

  /// Восстановить локальную сессию после перезапуска приложения:
  /// маркер в secure storage мог не прочитаться (Keystore/Keychain
  /// недоступны, восстановление бэкапа и т.п.) — тогда берём флаг из
  /// SharedPreferences и пересоздаём локальную сессию.
  static Future<void> restoreSession(SecureStorageHelper storage) async {
    if (!await isActive()) return;
    active = true;
    // ID устройства: сначала secure storage, затем prefs
    var uid = await storage.getUserId();
    if (uid == null || uid.isEmpty || uid == 'local-user') {
      try {
        final prefs = await SharedPreferences.getInstance();
        uid = prefs.getString('autonomous_uid');
      } catch (_) {}
      if (uid != null && uid.isNotEmpty) {
        await storage.setUserId(uid);
      }
    }
    if (uid != null && uid.isNotEmpty) {
      setLocalUserId(uid);
    }
    // Маркерного токена может не быть — пересоздаём, без него BLoC-и
    // считают сессию серверной и пытаются дёргать API.
    final token = await storage.getAccessToken();
    if (token == null || token.isEmpty) {
      await storage.setAccessToken(localToken);
    }
  }

  /// Имя профиля (с экрана регистрации).
  static Future<String> profileName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('profile_name') ?? 'Я';
    } catch (_) {
      return 'Я';
    }
  }

  /// Номер телефона профиля (нормализованные цифры, без плюса).
  static Future<String> profilePhone() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('profile_phone') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Создать локальный аккаунт: сессия + имя и телефон в профиле
  /// (idempotent, демо-данных больше нет — чистый старт как в WhatsApp).
  static Future<void> enter(
    SecureStorageHelper storage,
    db.AppDatabase localDb, {
    String name = '',
    String phone = '',
  }) async {
    // Уникальный ID устройства: генерируем один раз и храним
    final existing = await storage.getUserId();
    final uid =
        (existing == null || existing.isEmpty || existing == 'local-user')
        ? 'u${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
        : existing;
    _localUserId = uid;

    await storage.setAccessToken(localToken);
    await storage.setUserId(uid);
    active = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('autonomous_mode', true);
      // Дублируем uid в prefs — страховка от потери secure storage
      await prefs.setString('autonomous_uid', uid);
      if (name.isNotEmpty) await prefs.setString('profile_name', name);
      if (phone.isNotEmpty) await prefs.setString('profile_phone', phone);
    } catch (_) {}

    // Связь с собеседниками — через публичные Nostr-релеи
    try {
      await NostrService.instance.start();
    } catch (_) {}

    // Опубликовать номер в каталоге, чтобы знакомые нашли вас по телефону
    final myPhone = phone.isNotEmpty ? phone : await profilePhone();
    if (myPhone.isNotEmpty) {
      final myName = name.isNotEmpty ? name : await profileName();
      NostrService.instance
          .publishPhoneDirectory(myPhone, name: myName)
          .catchError((_) {});
    }
  }

  // ─── Хелперы для блоков ─────────────────────────────────────────

  /// Сохранить сообщение в локальную БД (локальные чаты/группы).
  ///
  /// Для входящих nostr-сообщений [markPeerDelivered]: ответ адресата
  /// доказывает, что его подписка забрала с релеев и наши исходящие —
  /// помечаем их delivered («две галочки»).
  static Future<void> saveMessage(
    db.AppDatabase localDb, {
    required String chatId,
    required String senderId,
    required String type,
    String? content,
    bool markPeerDelivered = false,
  }) async {
    final now = DateTime.now();
    await localDb.insertMessage(
      db.LocalMessagesCompanion.insert(
        id: 'm-${now.microsecondsSinceEpoch}-${senderId.hashCode.abs()}',
        chatId: chatId,
        senderId: senderId,
        type: type,
        content: Value(content),
        createdAt: now,
      ),
    );
    await localDb.insertChat(
      db.LocalChatsCompanion.insert(
        id: chatId,
        lastMessage: Value(content ?? ''),
        lastMessageAt: Value(now),
        updatedAt: now,
        createdAt: now,
      ),
    );
    if (markPeerDelivered && chatId.startsWith('nostr:')) {
      await localDb.markOutgoingDelivered(chatId);
    }
  }
}
