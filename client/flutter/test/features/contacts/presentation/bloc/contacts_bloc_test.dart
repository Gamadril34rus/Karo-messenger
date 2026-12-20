import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:charo_messenger/core/domain/charo_repository.dart';
import 'package:charo_messenger/core/storage/local_db.dart';
import 'package:charo_messenger/features/contacts/data/contact_item.dart';
import 'package:charo_messenger/features/contacts/presentation/bloc/contacts_bloc.dart';

class MockCharoRepository extends Mock implements CharoRepository {}
class MockAppDatabase extends Mock implements AppDatabase {}

List<ContactItem> _contacts() => const [
      ContactItem(
        userId: 'user1',
        displayName: 'Alice',
        username: 'alice',
        isOnline: true,
      ),
      ContactItem(
        userId: 'user2',
        displayName: 'Bob',
        username: 'bob',
        isOnline: false,
      ),
    ];

/// Тесты ContactsBloc — загрузка, добавление, удаление контактов
void main() {
  late MockCharoRepository repository;
  late MockAppDatabase localDb;

  setUp(() {
    repository = MockCharoRepository();
    localDb = MockAppDatabase();
    when(() => repository.getContacts()).thenAnswer((_) async => _contacts());
    when(() => repository.addContact(any())).thenAnswer((_) async {});
    when(() => repository.deleteContact(any())).thenAnswer((_) async {});
    when(() => repository.syncContacts(any())).thenAnswer((_) async {});
  });

  group('ContactsBloc', () {
    test('initial state is ContactsInitial', () {
      final bloc = ContactsBloc(repository: repository, localDb: localDb);
      expect(bloc.state, isA<ContactsInitial>());
      bloc.close();
    });

    test('ContactsLoadRequested emits loading then loaded', () async {
      final bloc = ContactsBloc(repository: repository, localDb: localDb);

      final states = <ContactsState>[];
      bloc.stream.listen(states.add);

      bloc.add(ContactsLoadRequested());
      await Future.delayed(const Duration(milliseconds: 100));

      expect(states.any((s) => s is ContactsLoading), isTrue);
      expect(states.any((s) => s is ContactsLoaded), isTrue);

      bloc.close();
    });

    test('ContactAdded triggers reload', () async {
      final bloc = ContactsBloc(repository: repository, localDb: localDb);

      final states = <ContactsState>[];
      bloc.stream.listen(states.add);

      // Load first
      bloc.add(ContactsLoadRequested());
      await Future.delayed(const Duration(milliseconds: 100));

      // Add contact
      bloc.add(ContactAdded(identifier: 'newuser'));
      await Future.delayed(const Duration(milliseconds: 200));

      // Should have loaded again after add
      expect(states.where((s) => s is ContactsLoaded).length, greaterThanOrEqualTo(2));

      bloc.close();
    });

    test('ContactDeleted removes from list', () async {
      final bloc = ContactsBloc(repository: repository, localDb: localDb);

      // Load first
      bloc.add(ContactsLoadRequested());
      await Future.delayed(const Duration(milliseconds: 100));

      // Delete
      bloc.add(ContactDeleted(userId: 'user1'));
      await Future.delayed(const Duration(milliseconds: 100));

      final loadedState = bloc.state;
      expect(loadedState, isA<ContactsLoaded>());
      if (loadedState is ContactsLoaded) {
        expect(loadedState.contacts.any((c) => c.userId == 'user1'), isFalse);
        expect(loadedState.contacts.length, 1);
      }

      bloc.close();
    });

    test('ContactsSyncRequested triggers reload', () async {
      final bloc = ContactsBloc(repository: repository, localDb: localDb);

      bloc.add(ContactsSyncRequested());
      await Future.delayed(const Duration(milliseconds: 200));

      // Should have loaded after sync
      expect(bloc.state, isA<ContactsLoaded>());

      bloc.close();
    });
  });

  group('ContactItem', () {
    test('default values', () {
      const item = ContactItem(
        userId: 'test',
        displayName: 'Test User',
        username: 'testuser',
      );
      expect(item.isOnline, isFalse);
      expect(item.avatarUrl, isNull);
    });
  });
}
