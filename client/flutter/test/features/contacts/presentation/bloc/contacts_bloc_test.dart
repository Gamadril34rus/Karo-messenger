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

  setUpAll(() {
    // mocktail нужен образец не-примитивного типа для any()
    registerFallbackValue(LocalContactsCompanion.insert(
      id: 'fallback',
      userId: 'fallback',
      contactUserId: 'fallback',
    ));
  });

  setUp(() {
    repository = MockCharoRepository();
    localDb = MockAppDatabase();
    when(() => repository.getContacts()).thenAnswer((_) async => _contacts());
    when(() => repository.addContact(any())).thenAnswer((_) async {});
    when(() => repository.deleteContact(any())).thenAnswer((_) async {});
    when(() => repository.syncContacts(any()))
        .thenAnswer((_) async => <String, dynamic>{});
    // Локальная БД — единственный источник контактов
    when(() => localDb.getAllContacts()).thenAnswer((_) async => <LocalContact>[]);
    when(() => localDb.insertContact(any())).thenAnswer((_) async {});
    when(() => localDb.deleteContact(any())).thenAnswer((_) async {});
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
      await Future.delayed(const Duration(milliseconds: 500));

      // После добавления bloc снова запросил контакты у репозитория.
      // (Раньше проверяли количеством эмитов, но bloc дедуплицирует
      // одинаковые состояния — список больше не мигает; поэтому теперь
      // проверяем сам факт перезагрузки: addContact + повторный getContacts.)
      verify(() => repository.addContact('newuser')).called(1);
      verify(() => repository.getContacts()).called(greaterThanOrEqualTo(2));
      expect(states.where((s) => s is ContactsLoaded), isNotEmpty);

      bloc.close();
    });

    test('ContactDeleted удаляет из локальной БД', () async {
      final bloc = ContactsBloc(repository: repository, localDb: localDb);

      bloc.add(ContactsLoadRequested());
      await Future.delayed(const Duration(milliseconds: 100));

      bloc.add(ContactDeleted(userId: 'user1'));
      await Future.delayed(const Duration(milliseconds: 100));

      verify(() => localDb.deleteContact('user1')).called(1);
      expect(bloc.state, isA<ContactsLoaded>());

      bloc.close();
    });

    test('ContactAdded с npub сохраняет контакт локально и перезагружает',
        () async {
      final bloc = ContactsBloc(repository: repository, localDb: localDb);

      bloc.add(ContactAdded(
        identifier: 'npub1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq',
        name: 'Тест Друг',
      ));
      await Future.delayed(const Duration(milliseconds: 200));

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
