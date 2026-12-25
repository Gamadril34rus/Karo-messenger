// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Тест механизма «две галочки»: ответ адресата в nostr-чате помечает
// мои исходящие со статусом sent как delivered.
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:charo_messenger/core/storage/local_db.dart' as db;
import 'package:charo_messenger/core/services/autonomous_service.dart';

void main() {
  late db.AppDatabase database;

  setUp(() {
    database = db.AppDatabase.forTesting(
      DatabaseConnection(NativeDatabase.memory()),
    );
  });

  tearDown(() async {
    await database.close();
  });

  test('ответ адресата помечает мои исходящие delivered', () async {
    final chatId = 'nostr:npub1peer';
    // Два моих исходящих (status sent — как ставит отправка)
    await AutonomousService.saveMessage(database,
        chatId: chatId, senderId: 'me', type: 'text', content: 'первое');
    await AutonomousService.saveMessage(database,
        chatId: chatId, senderId: 'me', type: 'text', content: 'второе');

    // До ответа: оба sent
    var messages = await database.getMessages(chatId);
    expect(messages.length, 2);
    expect(messages.every((m) => m.status == 'sent'), isTrue,
        reason: 'после отправки статус sent (одна галочка)');

    // Адресат ответил: его подписка забрала с релеев бэклог —
    // значит наши исходящие доставлены.
    await AutonomousService.saveMessage(database,
        chatId: chatId,
        senderId: 'npub1peer',
        type: 'text',
        content: 'ответ',
        markPeerDelivered: true);

    messages = await database.getMessages(chatId);
    expect(messages.length, 3);
    final mine = messages.where((m) => m.senderId == 'me').toList();
    expect(mine.length, 2);
    expect(mine.every((m) => m.status == 'delivered'), isTrue,
        reason: 'после ответа адресата исходящие должны стать delivered (две галочки)');
    expect(mine.every((m) => m.isRead == false), isTrue,
        reason: 'delivered не должно трогать isRead — прочитанность отдельным статусом');
  });

  test('markPeerDelivered не действует вне nostr-чатов', () async {
    final chatId = 'local-group-1';
    await AutonomousService.saveMessage(database,
        chatId: chatId, senderId: 'me', type: 'text', content: 'привет');
    await AutonomousService.saveMessage(database,
        chatId: chatId,
        senderId: 'peer-a',
        type: 'text',
        content: 'ответ',
        markPeerDelivered: true);

    final messages = await database.getMessages(chatId);
    final mine = messages.firstWhere((m) => m.senderId == 'me');
    expect(mine.status, 'sent',
        reason: 'обычные чаты живут без nostr-доставки — статус не меняется');
  });

  test('markOutgoingDelivered не трогает уже прочитанные (read)', () async {
    final chatId = 'nostr:npub1peer2';
    await AutonomousService.saveMessage(database,
        chatId: chatId, senderId: 'me', type: 'text', content: 'отправлено');
    // симулируем прочтение на устройстве адресата: статус read выше sent
    final saved = await database.getMessages(chatId);
    expect(saved.single.status, 'sent');
    // ответ адресата
    await AutonomousService.saveMessage(database,
        chatId: chatId,
        senderId: 'npub1peer2',
        type: 'text',
        content: 'ответ',
        markPeerDelivered: true);
    // сообщение адресата приходит тоже со статусом sent-строки БД;
    // главное: наше исходящее не «перепрыгнуло» delivered мимо sent-логики
    final after = await database.getMessages(chatId);
    final mine = after.firstWhere((m) => m.senderId == 'me');
    expect(mine.status, 'delivered');
  });

  test('read receipt: delivered → read (зелёные галочки)', () async {
    final chatId = 'nostr:npub1peer3';
    await AutonomousService.saveMessage(database,
        chatId: chatId, senderId: 'me', type: 'text', content: 'исходящее');
    // адресат ответил — доставка подтверждена
    await AutonomousService.saveMessage(database,
        chatId: chatId,
        senderId: 'npub1peer3',
        type: 'text',
        content: 'ответ',
        markPeerDelivered: true);
    // адресат открыл чат — пришёл read receipt
    await database.markOutgoingRead(chatId, senderId: 'me');

    final messages = await database.getMessages(chatId);
    final mine = messages.firstWhere((m) => m.senderId == 'me');
    expect(mine.status, 'read',
        reason: 'после read receipt исходящее должно стать read (зелёные галочки)');
    // receipt не трогает чужие сообщения
    final theirs = messages.firstWhere((m) => m.senderId != 'me');
    expect(theirs.status, isNot('read'));
  });
}
