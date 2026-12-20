import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:charo_messenger/core/domain/charo_repository.dart';
import 'package:charo_messenger/core/services/group_management_service.dart';
import 'package:charo_messenger/features/chat/data/chat_item.dart';

class MockCharoRepository extends Mock implements CharoRepository {}

void main() {
  late MockCharoRepository repository;
  late GroupManagementService service;

  setUp(() {
    repository = MockCharoRepository();
    service = GroupManagementService(repository: repository);
  });

  group('GroupManagementService', () {
    test('createGroup delegates to createChat with type group', () async {
      final chat = ChatItem(id: 'chat-1', type: 'group', title: 'Test Group');
      when(() => repository.createChat('group', 'Test Group', ['u1', 'u2']))
          .thenAnswer((_) async => chat);

      final created = await service.createGroup(
        title: 'Test Group',
        memberIds: ['u1', 'u2'],
      );

      expect(created.id, 'chat-1');
      expect(created.title, 'Test Group');
      verify(() => repository.createChat('group', 'Test Group', ['u1', 'u2'])).called(1);
    });

    test('createChannel delegates with type channel and no members', () async {
      final chat = ChatItem(id: 'chat-2', type: 'channel', title: 'Test Channel');
      when(() => repository.createChat('channel', 'Test Channel', null))
          .thenAnswer((_) async => chat);

      final created = await service.createChannel(title: 'Test Channel');

      expect(created.id, 'chat-2');
      verify(() => repository.createChat('channel', 'Test Channel', null)).called(1);
    });

    test('updateGroupInfo passes title and avatarUrl', () async {
      when(() => repository.updateGroupInfo('chat-1',
              title: 'New', avatarUrl: 'https://example.com/a.png'))
          .thenAnswer((_) async {});

      await service.updateGroupInfo(
        chatId: 'chat-1',
        title: 'New',
        avatarUrl: 'https://example.com/a.png',
      );

      verify(() => repository.updateGroupInfo('chat-1',
              title: 'New', avatarUrl: 'https://example.com/a.png'))
          .called(1);
    });

    test('addMember wraps single userId into a list', () async {
      when(() => repository.addChatMembers('chat-1', ['u1']))
          .thenAnswer((_) async {});

      await service.addMember(chatId: 'chat-1', userId: 'u1');

      verify(() => repository.addChatMembers('chat-1', ['u1'])).called(1);
    });

    test('removeMember, leaveGroup and deleteGroup delegate', () async {
      when(() => repository.removeMember('chat-1', 'u1')).thenAnswer((_) async {});
      when(() => repository.leaveGroup('chat-1')).thenAnswer((_) async {});
      when(() => repository.deleteGroup('chat-1')).thenAnswer((_) async {});

      await service.removeMember(chatId: 'chat-1', userId: 'u1');
      await service.leaveGroup('chat-1');
      await service.deleteGroup('chat-1');

      verify(() => repository.removeMember('chat-1', 'u1')).called(1);
      verify(() => repository.leaveGroup('chat-1')).called(1);
      verify(() => repository.deleteGroup('chat-1')).called(1);
    });
  });
}
