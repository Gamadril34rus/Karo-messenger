// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:shared_preferences/shared_preferences.dart';

import '../network/lan_direct.dart';
import '../nostr/nostr_service.dart';
import '../storage/local_db.dart' as db;
import '../storage/secure_storage.dart';

/// Автономный режим ЧАРО — мессенджер полностью работает без сервера.
///
/// Вход кнопкой «Автономный режим» на экране авторизации: создаётся
/// локальная сессия (маркерный токен, невалидный на сервере), в drift-БД
/// засеваются демо-чаты и контакты. Всё, что не требует второй стороны,
/// работает офлайн: темы, стикеры, языки, TTS, история сообщений.
/// Сообщения сохраняются в локальную базу, «ЧАРО Бот» отвечает из
/// локального набора реплик — сеть не используется вовсе.
class AutonomousService {
  /// Маркерный токен локальной сессии (сервер его никогда не валиден).
  static const String localToken = 'autonomous-local-session';

  /// ID локального пользователя. Генерируется один раз на устройство —
  /// уникален, чтобы устройства в прямом режиме различали друг друга.
  static String? _localUserId;

  /// ID текущего устройства (или заглушка до первого входа).
  static String get localUserId => _localUserId ?? 'local-user';

  /// Установить ID устройства (при восстановлении автономной сессии).
  static void setLocalUserId(String uid) => _localUserId = uid;

  /// Демо-чат с ботом — отвечает локально, без сети.
  static const String botChatId = 'chat-bot';

  /// Активен ли автономный режим. Выставляется при входе и при
  /// AuthCheckRequested, если в secure storage найден маркерный токен.
  static bool active = false;

  /// Надёжная проверка: static-флаг ИЛИ маркер в SharedPreferences.
  /// Читает обычный localStorage (без WebCrypto) — работает даже если
  /// восстановление сессии через secure storage не удалось.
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

  /// Восстановить автономную сессию после перезапуска приложения:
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

  /// Сбросить флаги автономного режима (при выходе).
  static Future<void> deactivate() async {
    active = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('autonomous_mode');
    } catch (_) {}
  }

  /// Войти в автономный режим: локальная сессия + демо-данные (idempotent).
  static Future<void> enter(
    SecureStorageHelper storage,
    db.AppDatabase localDb,
  ) async {
    // Уникальный ID устройства: генерируем один раз и храним
    final existing = await storage.getUserId();
    final uid =
        (existing == null || existing.isEmpty || existing == 'local-user')
        ? 'u${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
        : existing;
    _localUserId = uid;

    await storage.setAccessToken(localToken);
    await storage.setUserId(uid);
    _localUserId = uid;
    active = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('autonomous_mode', true);
      // Дублируем uid в prefs — страховка от потери secure storage
      await prefs.setString('autonomous_uid', uid);
    } catch (_) {}
    await seedDemoData(localDb);

    // Прямой режим: ищем устройства рядом (нативные платформы;
    // на вебе транспорт — заглушка и бездействует)
    try {
      await LanDirectTransport.instance.start(
        userId: uid,
        displayName: 'ЧАРО-пользователь',
      );
    } catch (_) {}

    // Интернет-связь: публичные Nostr-релеи, свой сервер не нужен
    try {
      await NostrService.instance.start();
    } catch (_) {}
  }

  // ─── Демо-данные ─────────────────────────────────────────────────

  /// Чаты, сообщения и контакты для первого запуска без сервера.
  /// insertOnConflictUpdate — повторный вход ничего не дублирует.
  static Future<void> seedDemoData(db.AppDatabase localDb) async {
    final now = DateTime.now();
    final t = now.subtract(const Duration(minutes: 3));

    final chats = <db.LocalChatsCompanion>[
      db.LocalChatsCompanion.insert(
        id: botChatId,
        type: const Value('private'),
        title: const Value('ЧАРО Бот'),
        lastMessage: Value('Отвечаю без сервера — напишите что-нибудь!'),
        lastMessageAt: Value(t.subtract(const Duration(minutes: 1))),
        updatedAt: t.subtract(const Duration(minutes: 1)),
        createdAt: now.subtract(const Duration(days: 2)),
        isPinned: const Value(true),
      ),
      db.LocalChatsCompanion.insert(
        id: 'chat-alice',
        type: const Value('private'),
        title: const Value('Алиса'),
        lastMessage: const Value('Скинь стикер из нового набора 🐼'),
        lastMessageAt: Value(t.subtract(const Duration(hours: 2))),
        updatedAt: t.subtract(const Duration(hours: 2)),
        createdAt: now.subtract(const Duration(days: 5)),
      ),
      db.LocalChatsCompanion.insert(
        id: 'chat-family',
        type: const Value('group'),
        title: const Value('Семья'),
        lastMessage: const Value('Не забудь позвонить бабушке!'),
        lastMessageAt: Value(t.subtract(const Duration(hours: 5))),
        updatedAt: t.subtract(const Duration(hours: 5)),
        createdAt: now.subtract(const Duration(days: 30)),
      ),
      db.LocalChatsCompanion.insert(
        id: 'chat-news',
        type: const Value('channel'),
        title: const Value('ЧАРО Новости'),
        lastMessage: const Value('ЧАРО 1.2 — P2P-файлы, 7 тем, 15 языков'),
        lastMessageAt: Value(t.subtract(const Duration(days: 1))),
        updatedAt: t.subtract(const Duration(days: 1)),
        createdAt: now.subtract(const Duration(days: 60)),
        isMuted: const Value(true),
      ),
    ];
    for (final chat in chats) {
      await localDb.insertChat(chat);
    }

    await localDb.insertMessages(_demoMessages(t));

    final contacts = <db.LocalContactsCompanion>[
      db.LocalContactsCompanion.insert(
        id: 'contact-bot',
        userId: localUserId,
        contactUserId: 'charo-bot',
        displayName: const Value('ЧАРО Бот'),
      ),
      db.LocalContactsCompanion.insert(
        id: 'contact-alice',
        userId: localUserId,
        contactUserId: 'user-alice',
        displayName: const Value('Алиса'),
      ),
      db.LocalContactsCompanion.insert(
        id: 'contact-family',
        userId: localUserId,
        contactUserId: 'user-mama',
        displayName: const Value('Мама'),
      ),
    ];
    for (final contact in contacts) {
      await localDb.insertContact(contact);
    }
  }

  static List<db.LocalMessagesCompanion> _demoMessages(DateTime t) {
    String id(String s) => 'demo-$s';
    return [
      // ─── ЧАРО Бот ───
      db.LocalMessagesCompanion.insert(
        id: id('bot-1'),
        chatId: botChatId,
        senderId: 'charo-bot',
        type: 'text',
        content: const Value(
          'Привет! Это ЧАРО в автономном режиме — я живу прямо в локальной базе, сервер не нужен.',
        ),
        createdAt: t.subtract(const Duration(days: 2)),
      ),
      db.LocalMessagesCompanion.insert(
        id: id('bot-2'),
        chatId: botChatId,
        senderId: 'me',
        type: 'text',
        content: const Value('Как это работает?'),
        createdAt: t.subtract(const Duration(days: 2, minutes: -2)),
      ),
      db.LocalMessagesCompanion.insert(
        id: id('bot-3'),
        chatId: botChatId,
        senderId: 'charo-bot',
        type: 'text',
        content: const Value(
          'Все данные — в SQLite прямо на устройстве. Темы, стикеры, языки и озвучка сообщений работают офлайн.',
        ),
        createdAt: t.subtract(const Duration(days: 2, minutes: -3)),
      ),
      db.LocalMessagesCompanion.insert(
        id: id('bot-4'),
        chatId: botChatId,
        senderId: 'charo-bot',
        type: 'text',
        content: const Value('Отвечаю без сервера — напишите что-нибудь!'),
        createdAt: t.subtract(const Duration(minutes: 1)),
      ),
      // ─── Алиса ───
      db.LocalMessagesCompanion.insert(
        id: id('alice-1'),
        chatId: 'chat-alice',
        senderId: 'user-alice',
        type: 'text',
        content: const Value('Ты видел новую тёмную тему ЧАРО? 🔥'),
        createdAt: t.subtract(const Duration(hours: 3)),
      ),
      db.LocalMessagesCompanion.insert(
        id: id('alice-2'),
        chatId: 'chat-alice',
        senderId: 'me',
        type: 'text',
        content: const Value('Да, AMOLED — просто космос!'),
        createdAt: t.subtract(const Duration(hours: 2, minutes: -1)),
      ),
      db.LocalMessagesCompanion.insert(
        id: id('alice-3'),
        chatId: 'chat-alice',
        senderId: 'user-alice',
        type: 'text',
        content: const Value('Скинь стикер из нового набора 🐼'),
        createdAt: t.subtract(const Duration(hours: 2)),
      ),
      // ─── Семья ───
      db.LocalMessagesCompanion.insert(
        id: id('family-1'),
        chatId: 'chat-family',
        senderId: 'user-mama',
        type: 'text',
        content: const Value('Не забудь позвонить бабушке!'),
        createdAt: t.subtract(const Duration(hours: 5)),
      ),
      db.LocalMessagesCompanion.insert(
        id: id('family-2'),
        chatId: 'chat-family',
        senderId: 'me',
        type: 'text',
        content: const Value('Уже набрал 🙂'),
        createdAt: t.subtract(const Duration(hours: 5, minutes: -1)),
      ),
      // ─── Новости ───
      db.LocalMessagesCompanion.insert(
        id: id('news-1'),
        chatId: 'chat-news',
        senderId: 'charo-news',
        type: 'text',
        content: const Value(
          'ЧАРО 1.2 — P2P-передача файлов напрямую между устройствами, 7 тем в духе Telegram, 15 языков и озвучка сообщений.',
        ),
        createdAt: t.subtract(const Duration(days: 1)),
      ),
    ];
  }

  // ─── Локальная реплика бота ──────────────────────────────────────

  static const List<String> _botReplies = [
    'Записал в локальную базу — ничего не потеряется, даже без интернета.',
    'А вы знали, что файлы можно передавать напрямую между устройствами (P2P)?',
    'Могу рассказать про темы, стикеры, языки или озвучку — просто спросите!',
    'Отлично! Локальный режим на то и локальный: сервер не нужен вовсе.',
  ];

  /// Ответ бота на сообщение пользователя — без сети.
  static String botReplyTo(String incoming) {
    final text = incoming.toLowerCase();
    if (text.contains('привет') || text.contains('здравств')) {
      return 'Привет! Работаю полностью офлайн — спросите про темы, стикеры или озвучку.';
    }
    if (text.contains('тем')) {
      return 'Темы: Настройки → Оформление. Попробуйте AMOLED — глубокий чёрный и экономия батареи.';
    }
    if (text.contains('стикер')) {
      return 'Стикеры: нажмите иконку смайлика у поля ввода — 15 встроенных наборов, 217 стикеров.';
    }
    if (text.contains('озвуч') ||
        text.contains('голос') ||
        text.contains('tts')) {
      return 'Озвучка: удерживайте сообщение → «Озвучить». Работает через системный TTS устройства.';
    }
    if (text.contains('язык') || text.contains('language')) {
      return 'Языки: Настройки → Язык. Русский регион и основные мировые — 15 языков.';
    }
    if (text.contains('сервер') ||
        text.contains('интернет') ||
        text.contains('сеть')) {
      return 'Сервер не нужен: локальная база SQLite хранит всё на устройстве. P2P-файлы идут напрямую.';
    }
    return _botReplies[incoming.hashCode.abs() % _botReplies.length];
  }

  // ─── Хелперы для блоков ─────────────────────────────────────────

  /// Сохранить сообщение в локальную БД (автономный режим).
  static Future<void> saveMessage(
    db.AppDatabase localDb, {
    required String chatId,
    required String senderId,
    required String type,
    String? content,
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
  }
}
