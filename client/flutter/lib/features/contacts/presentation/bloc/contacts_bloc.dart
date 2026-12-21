// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import '../../../../core/domain/charo_repository.dart';
import '../../../../core/network/api_client.dart' show CharoApiException;
import '../../../../core/services/autonomous_service.dart';
import '../../../../core/storage/local_db.dart' as db;
import '../../../../core/utils/logger.dart';
import '../../data/contact_item.dart';

// Events
sealed class ContactsEvent extends Equatable { @override List<Object?> get props => []; }
final class ContactsLoadRequested extends ContactsEvent {}
final class ContactsSyncRequested extends ContactsEvent {}
final class PhoneBookRequested extends ContactsEvent {}
final class ContactAdded extends ContactsEvent {
  final String identifier;
  ContactAdded({required this.identifier});
  @override List<Object?> get props => [identifier];
}
final class ContactDeleted extends ContactsEvent {
  final String userId;
  ContactDeleted({required this.userId});
  @override List<Object?> get props => [userId];
}

// States
sealed class ContactsState extends Equatable { @override List<Object?> get props => []; }
final class ContactsInitial extends ContactsState {}
final class ContactsLoading extends ContactsState {}
final class ContactsLoaded extends ContactsState {
  final List<ContactItem> contacts;
  /// Телефонная книга устройства + кто из неё уже в ЧАРО.
  final List<PhoneBookEntry> phoneBook;
  /// Ошибка загрузки телефонной книги (нет доступа, не телефон и т.п.).
  final String? phoneBookError;
  /// Телефонная книга загружена с сервера совпадениями (не «загружается»).
  final bool phoneBookLoaded;
  ContactsLoaded({
    required this.contacts,
    this.phoneBook = const [],
    this.phoneBookError,
    this.phoneBookLoaded = false,
  });

  ContactsLoaded copyWithPhoneBook({
    List<PhoneBookEntry>? phoneBook,
    String? phoneBookError,
    bool? phoneBookLoaded,
  }) {
    return ContactsLoaded(
      contacts: contacts,
      phoneBook: phoneBook ?? this.phoneBook,
      phoneBookError: phoneBookError,
      phoneBookLoaded: phoneBookLoaded ?? this.phoneBookLoaded,
    );
  }

  @override List<Object?> get props => [contacts, phoneBook, phoneBookError, phoneBookLoaded];
}
final class ContactsError extends ContactsState {
  final String message;
  ContactsError({required this.message});
  @override List<Object?> get props => [message];
}

// BLoC
class ContactsBloc extends Bloc<ContactsEvent, ContactsState> {
  final CharoRepository _repository;
  final db.AppDatabase _localDb;

  /// Телефонная книга живёт в полях: перезагрузка списка контактов
  /// не должна её затирать (она грузится отдельным событием).
  List<PhoneBookEntry> _phoneBook = const [];
  String? _phoneBookError;
  bool _phoneBookLoaded = false;

  ContactsLoaded _loaded(List<ContactItem> contacts) => ContactsLoaded(
        contacts: contacts,
        phoneBook: _phoneBook,
        phoneBookError: _phoneBookError,
        phoneBookLoaded: _phoneBookLoaded,
      );

  ContactsBloc({required CharoRepository repository, db.AppDatabase? localDb})
      : _repository = repository,
        _localDb = localDb ?? db.AppDatabase(),
        super(ContactsInitial()) {
    on<ContactsLoadRequested>(_onLoadRequested);
    on<ContactsSyncRequested>(_onSyncRequested);
    on<PhoneBookRequested>(_onPhoneBookRequested);
    on<ContactAdded>(_onContactAdded);
    on<ContactDeleted>(_onContactDeleted);
  }

  Future<void> _onLoadRequested(ContactsLoadRequested event, Emitter<ContactsState> emit) async {
    emit(ContactsLoading());

    // Try loading from local cache first
    try {
      final cachedContacts = await _localDb.getAllContacts();
      if (cachedContacts.isNotEmpty) {
        emit(_loaded(cachedContacts.map(_localContactToItem).toList()));
      }
    } catch (e) {
      logger.w('Contacts local cache load failed: $e');
    }

    // Then fetch from server via repository
    // Автономный режим: локальный кэш — единственный источник
    if (await AutonomousService.isActive()) return;
    try {
      final contacts = await _repository.getContacts();

      // Persist to local DB
      await _persistContacts(contacts);

      emit(_loaded(contacts));
    } on CharoApiException catch (e) {
      // If we already have cached data, keep it — don't show error
      if (state is! ContactsLoaded) {
        emit(ContactsError(message: e.message));
      }
    }
  }

  Future<void> _onSyncRequested(ContactsSyncRequested event, Emitter<ContactsState> emit) async {
    await _repository.syncContacts([]);
    add(ContactsLoadRequested());
  }

  /// Телефонная книга устройства: кто уже в ЧАРО (по номеру телефона),
  /// кого нужно пригласить. Работает на Android/iPhone; в вебе и на
  /// десктопе честно сообщаем, что это функция телефона.
  Future<void> _onPhoneBookRequested(PhoneBookRequested event, Emitter<ContactsState> emit) async {
    final current = state is ContactsLoaded
        ? state as ContactsLoaded
        : _loaded(const []);

    void save({
      List<PhoneBookEntry>? phoneBook,
      String? phoneBookError,
      bool? phoneBookLoaded,
    }) {
      _phoneBook = phoneBook ?? _phoneBook;
      _phoneBookError = phoneBookError;
      _phoneBookLoaded = phoneBookLoaded ?? _phoneBookLoaded;
      emit(current.copyWithPhoneBook(
        phoneBook: _phoneBook,
        phoneBookError: _phoneBookError,
        phoneBookLoaded: _phoneBookLoaded,
      ));
    }

    // Платформенная проверка без обращения к плагину
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      save(phoneBookError: 'Телефонная книга доступна в приложении на Android или iPhone');
      return;
    }

    try {
      // Запрашиваем доступ к контактам, если его ещё нет
      try {
        final status =
            await FlutterContacts.permissions.request(PermissionType.read);
        final ok = status == PermissionStatus.granted ||
            status == PermissionStatus.limited;
        if (!ok) {
          save(phoneBookError: 'Нет доступа к контактам: разрешите его в настройках устройства');
          return;
        }
      } catch (_) {/* настройка недоступна (например, в тестах) — идём дальше */}

      final contacts =
          await FlutterContacts.getAll(properties: {ContactProperty.phone});
      final entries = <PhoneBookEntry>[];
      for (final c in contacts) {
        final phone = c.phones.isNotEmpty ? c.phones.first.number : '';
        if (phone.isEmpty) continue;
        entries.add(PhoneBookEntry(
          name: (c.displayName ?? '').isNotEmpty ? c.displayName! : phone,
          phone: phone,
        ));
      }

      // Кто из этих номеров уже в ЧАРО (только чтение, ничего не добавляем)
      final byPhone = <String, PhoneUser>{};
      String? lookupError;
      if (entries.isNotEmpty) {
        try {
          final users = await _repository
              .lookupPhones(entries.map((e) => e.phone).take(1000).toList());
          for (final u in users) {
            byPhone[_normalizePhone(u.phone)] = u;
          }
        } on CharoApiException catch (e) {
          // Не вошли / нет сервера — книга всё равно показывается,
          // просто без статусов «в ЧАРО»
          logger.w('Phone lookup failed: ${e.message}');
          lookupError = 'Чтобы видеть, кто из книги уже в ЧАРО, войдите по номеру телефона';
        }
      }

      final withUsers = [
        for (final e in entries)
          PhoneBookEntry(
            name: e.name,
            phone: e.phone,
            charoUser: byPhone[_normalizePhone(e.phone)],
          ),
      ];

      emit(current.copyWithPhoneBook(
        phoneBook: withUsers,
        phoneBookLoaded: true,
        phoneBookError: entries.isEmpty
            ? 'В телефонной книге нет номеров'
            : lookupError,
      ));
      _phoneBook = withUsers;
      _phoneBookLoaded = true;
      _phoneBookError =
          entries.isEmpty ? 'В телефонной книге нет номеров' : lookupError;
    } catch (e) {
      _phoneBookError =
          'Нет доступа к контактам: разрешите его в настройках устройства';
      emit(current.copyWithPhoneBook(phoneBookError: _phoneBookError));
    }
  }

  /// Нормализация номера: только цифры, 8… → 7…, хвост из 10 цифр —
  /// так «+7 999 123-45-67», «89991234567» и «9991234567» совпадают.
  static String _normalizePhone(String raw) {
    var d = raw.replaceAll(RegExp(r'\D'), '');
    if (d.length == 11 && d.startsWith('8')) d = '7${d.substring(1)}';
    return d.length >= 10 ? d.substring(d.length - 10) : d;
  }

  Future<void> _onContactAdded(ContactAdded event, Emitter<ContactsState> emit) async {
    await _repository.addContact(event.identifier);
    add(ContactsLoadRequested());
  }

  Future<void> _onContactDeleted(ContactDeleted event, Emitter<ContactsState> emit) async {
    await _repository.deleteContact(event.userId);

    // Remove from local DB
    try {
      await _localDb.deleteContact(event.userId);
    } catch (e) {
      logger.w('Failed to delete contact from local DB: $e');
    }

    final current = state;
    if (current is ContactsLoaded) {
      emit(_loaded(current.contacts.where((c) => c.userId != event.userId).toList()));
    }
  }

  // ─── Persistence helpers ──────────────────────────────────────────

  Future<void> _persistContacts(List<ContactItem> contacts) async {
    try {
      await _localDb.deleteAllContacts();
      for (final contact in contacts) {
        await _localDb.insertContact(db.LocalContactsCompanion.insert(
          id: contact.userId,
          userId: contact.userId,
          contactUserId: contact.userId,
          displayName: Value(contact.displayName),
        ));
      }
    } catch (e) {
      logger.w('Failed to persist contacts to local DB: $e');
    }
  }

  ContactItem _localContactToItem(db.LocalContact c) {
    return ContactItem(
      userId: c.userId,
      displayName: c.displayName ?? 'Без имени',
      username: '',
      avatarUrl: null,
      isOnline: false,
    );
  }
}
