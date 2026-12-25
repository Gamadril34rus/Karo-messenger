// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'local_db.g.dart';

/// Имя локальной БД (файл `$name.sqlite` на нативных платформах,
/// имя OPFS/IndexedDB-хранилища в браузере)
const String kLocalDbName = 'charo_messenger';

/// Подключение к локальной БД для текущей платформы.
///
/// На вебе drift не может загрузить sqlite3 сам: ему нужны скомпилированный
/// модуль `sqlite3.wasm` и воркер `drift_worker.js`. Оба файла лежат в
/// `web/` и попадают в сборку рядом с `index.html`, поэтому пути указываем
/// относительными — они разрешаются от `<base href>` (для GitHub Pages это
/// `/Karo-messenger/`).
///
/// Важно: без параметра `web` drift_flutter бросает
/// `ArgumentError('When compiling to the web, the `web` parameter needs to be
/// set.')` прямо в конструкторе `AppDatabase()`, то есть ещё до `runApp()` —
/// именно из-за этого веб-версия зависала на заставке загрузки.
DatabaseConnection _openLocalDb() {
  return driftDatabase(
    name: kLocalDbName,
    web: DriftWebOptions(
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ),
  );
}

/// Локальная база данных (Drift/SQLite) — кэш сообщений и чатов
@DriftDatabase(tables: [
  LocalChats,
  LocalMessages,
  LocalUsers,
  LocalContacts,
  LocalMedia,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openLocalDb());

  /// Для юнит-тестов: подключение снаружи (NativeDatabase.inMemory()).
  AppDatabase.forTesting(DatabaseConnection connection) : super(connection);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
    },
    onUpgrade: (Migrator m, int from, int to) async {
      // Будущие миграции
    },
  );

  // ─── Chats ──────────────────────────────────────────────────────

  Future<List<LocalChat>> getAllChats() => select(localChats).get();

  Stream<List<LocalChat>> watchAllChats() {
    final query = select(localChats)
      ..orderBy([
        (t) => OrderingTerm.desc(t.updatedAt),
      ]);
    return query.watch();
  }

  Future<void> insertChat(LocalChatsCompanion chat) =>
      into(localChats).insertOnConflictUpdate(chat);

  Future<void> deleteChat(String id) =>
      (delete(localChats)..where((t) => t.id.equals(id))).go();

  // ─── Messages ───────────────────────────────────────────────────

  Stream<List<LocalMessage>> watchMessages(String chatId) {
    final query = select(localMessages)
      ..where((t) => t.chatId.equals(chatId))
      ..orderBy([
        (t) => OrderingTerm.asc(t.createdAt),
      ]);
    return query.watch();
  }

  Future<List<LocalMessage>> getMessages(String chatId) {
    final query = select(localMessages)
      ..where((t) => t.chatId.equals(chatId))
      ..orderBy([
        (t) => OrderingTerm.asc(t.createdAt),
      ]);
    return query.get();
  }

  Future<void> insertMessage(LocalMessagesCompanion message) =>
      into(localMessages).insertOnConflictUpdate(message);

  Future<void> insertMessages(List<LocalMessagesCompanion> messages) =>
      batch((b) => b.insertAllOnConflictUpdate(localMessages, messages));

  Future<void> markMessageRead(String id) =>
      (update(localMessages)..where((t) => t.id.equals(id))).write(
        const LocalMessagesCompanion(isRead: Value(true)),
      );

  /// Доставка подтверждена (ответ адресата в nostr-чате): все мои
  /// исходящие в этом чате до момента ответа — delivered. Апдейт
  /// только status: время и прочитанность не трогаем.
  Future<void> markOutgoingDelivered(String chatId) =>
      (update(localMessages)
            ..where((t) => t.chatId.equals(chatId) & t.status.equals('sent')))
          .write(const LocalMessagesCompanion(
        status: Value('delivered'),
      ));

  /// Прочитано (read receipt от адресата): мои исходящие со статусом
  /// sent/delivered → read («две зелёные галочки»). Отправитель видит
  /// подтверждение, что собеседник открыл чат. Только СВОИ исходящие:
  /// сообщения самого адресата «read» не помечаются (это его статусы
  /// доставки, не наши).
  Future<void> markOutgoingRead(String chatId, {String? senderId}) =>
      (update(localMessages)
            ..where((t) => t.chatId.equals(chatId) &
                t.status.isIn(['sent', 'delivered']) &
                (senderId == null
                    ? const Constant(true)
                    : t.senderId.equals(senderId))))
          .write(const LocalMessagesCompanion(
        status: Value('read'),
      ));

  Future<void> deleteMessage(String id) =>
      (delete(localMessages)..where((t) => t.id.equals(id))).go();

  Future<void> deleteMessagesForChat(String chatId) =>
      (delete(localMessages)..where((t) => t.chatId.equals(chatId))).go();

  Future<LocalMessage?> getLastMessage(String chatId) {
    final query = select(localMessages)
      ..where((t) => t.chatId.equals(chatId))
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
      ..limit(1);
    return query.getSingleOrNull();
  }

  // ─── Users ──────────────────────────────────────────────────────

  Future<void> upsertUser(LocalUsersCompanion user) =>
      into(localUsers).insertOnConflictUpdate(user);

  // ─── Contacts ───────────────────────────────────────────────────

  Future<List<LocalContact>> getAllContacts() => select(localContacts).get();

  Future<void> insertContact(LocalContactsCompanion contact) =>
      into(localContacts).insertOnConflictUpdate(contact);

  Future<void> deleteContact(String contactUserId) =>
      (delete(localContacts)..where((t) => t.contactUserId.equals(contactUserId))).go();

  Future<void> deleteAllContacts() => delete(localContacts).go();

  // ─── Очистка ────────────────────────────────────────────────────

  Future<void> clearAll() async {
    await delete(localChats).go();
    await delete(localMessages).go();
    await delete(localUsers).go();
    await delete(localContacts).go();
    await delete(localMedia).go();
  }
}

// ─── Таблицы ───────────────────────────────────────────────────────

class LocalChats extends Table {
  TextColumn get id => text()();
  TextColumn get type => text().withDefault(const Constant('private'))();
  TextColumn get title => text().nullable()();
  TextColumn get avatarUrl => text().nullable()();
  TextColumn get lastMessage => text().nullable()();
  TextColumn get lastMessageSender => text().nullable()();
  DateTimeColumn get lastMessageAt => dateTime().nullable()();
  IntColumn get unreadCount => integer().withDefault(const Constant(0))();
  BoolColumn get isMuted => boolean().withDefault(const Constant(false))();
  BoolColumn get isPinned => boolean().withDefault(const Constant(false))();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class LocalMessages extends Table {
  TextColumn get id => text()();
  TextColumn get chatId => text()();
  TextColumn get senderId => text()();
  TextColumn get type => text()();
  TextColumn get content => text().nullable()();
  TextColumn get replyToId => text().nullable()();
  BoolColumn get isEdited => boolean().withDefault(const Constant(false))();
  BoolColumn get isRead => boolean().withDefault(const Constant(false))();
  TextColumn get status => text().withDefault(const Constant('sent'))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class LocalUsers extends Table {
  TextColumn get id => text()();
  TextColumn get username => text()();
  TextColumn get displayName => text().nullable()();
  TextColumn get avatarUrl => text().nullable()();
  TextColumn get bio => text().nullable()();
  BoolColumn get isOnline => boolean().withDefault(const Constant(false))();
  DateTimeColumn get lastSeen => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class LocalContacts extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get contactUserId => text()();
  TextColumn get displayName => text().nullable()();
  BoolColumn get isBlocked => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class LocalMedia extends Table {
  TextColumn get id => text()();
  TextColumn get messageId => text().nullable()();
  TextColumn get type => text()();
  TextColumn get url => text()();
  TextColumn get localPath => text().nullable()();
  TextColumn get thumbnailUrl => text().nullable()();
  IntColumn get sizeBytes => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
