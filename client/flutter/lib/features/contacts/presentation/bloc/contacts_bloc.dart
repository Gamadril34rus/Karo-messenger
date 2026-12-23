// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import '../../../../core/domain/charo_repository.dart';
import '../../../../core/nostr/nostr_service.dart';
import '../../../../core/services/autonomous_service.dart';
import '../../../../core/storage/local_db.dart' as db;
import '../../../../core/utils/logger.dart';
import '../../data/contact_item.dart';

// Events
sealed class ContactsEvent extends Equatable {
  @override
  List<Object?> get props => [];
}

final class ContactsLoadRequested extends ContactsEvent {}

final class PhoneBookRequested extends ContactsEvent {}

final class ContactAdded extends ContactsEvent {
  final String identifier; // npub1… (ЧАРО-ID)
  final String name;
  ContactAdded({required this.identifier, this.name = ''});
  @override
  List<Object?> get props => [identifier, name];
}

final class ContactDeleted extends ContactsEvent {
  final String userId;
  ContactDeleted({required this.userId});
  @override
  List<Object?> get props => [userId];
}

// States
sealed class ContactsState extends Equatable {
  @override
  List<Object?> get props => [];
}

final class ContactsInitial extends ContactsState {}

final class ContactsLoading extends ContactsState {}

final class ContactsLoaded extends ContactsState {
  final List<ContactItem> contacts;

  /// Телефонная книга устройства + кто из неё уже в ЧАРО.
  final List<PhoneBookEntry> phoneBook;

  /// Ошибка загрузки телефонной книги (нет доступа, не телефон и т.п.).
  final String? phoneBookError;

  /// Телефонная книга загружена (не «загружается»).
  final bool phoneBookLoaded;

  /// Идёт проверка «кто из книги уже в ЧАРО» через каталог.
  final bool phoneBookLookupInProgress;
  ContactsLoaded({
    required this.contacts,
    this.phoneBook = const [],
    this.phoneBookError,
    this.phoneBookLoaded = false,
    this.phoneBookLookupInProgress = false,
  });

  ContactsLoaded copyWithPhoneBook({
    List<PhoneBookEntry>? phoneBook,
    String? phoneBookError,
    bool? phoneBookLoaded,
    bool? phoneBookLookupInProgress,
  }) {
    return ContactsLoaded(
      contacts: contacts,
      phoneBook: phoneBook ?? this.phoneBook,
      phoneBookError: phoneBookError,
      phoneBookLoaded: phoneBookLoaded ?? this.phoneBookLoaded,
      phoneBookLookupInProgress:
          phoneBookLookupInProgress ?? this.phoneBookLookupInProgress,
    );
  }

  @override
  List<Object?> get props => [
    contacts,
    phoneBook,
    phoneBookError,
    phoneBookLoaded,
    phoneBookLookupInProgress,
  ];
}

final class ContactsError extends ContactsState {
  final String message;
  ContactsError({required this.message});
  @override
  List<Object?> get props => [message];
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
  bool _lookupInProgress = false;

  /// Кэш каталога «нормализованный номер → пользователь ЧАРО».
  /// Живёт между открытиями экрана: второй заход мгновенный.
  static final Map<String, PhoneUser> _directoryCache = {};

  ContactsLoaded _loaded(List<ContactItem> contacts) => ContactsLoaded(
    contacts: contacts,
    phoneBook: _phoneBook,
    phoneBookError: _phoneBookError,
    phoneBookLoaded: _phoneBookLoaded,
    phoneBookLookupInProgress: _lookupInProgress,
  );

  ContactsBloc({required CharoRepository repository, db.AppDatabase? localDb})
    : _repository = repository,
      _localDb = localDb ?? db.AppDatabase(),
      super(ContactsInitial()) {
    on<ContactsLoadRequested>(_onLoadRequested);
    on<PhoneBookRequested>(_onPhoneBookRequested);
    on<ContactAdded>(_onContactAdded);
    on<ContactDeleted>(_onContactDeleted);
  }

  Future<void> _onLoadRequested(
    ContactsLoadRequested event,
    Emitter<ContactsState> emit,
  ) async {
    emit(ContactsLoading());
    // Локальные контакты (добавленные по ЧАРО-ID/QR) — единственный
    // источник: сервера у ЧАРО нет.
    try {
      final cachedContacts = await _localDb.getAllContacts();
      emit(_loaded(cachedContacts.map(_localContactToItem).toList()));
    } catch (e) {
      logger.w('Contacts local cache load failed: $e');
      emit(_loaded(const []));
    }
  }

  /// Телефонная книга устройства: кто уже в ЧАРО, кого позвать.
  /// Совпадения ищутся в каталоге на Nostr-релеях (хеш номера).
  /// Работает на Android/iPhone; в вебе и на десктопе честно
  /// сообщаем, что это функция телефона.
  Future<void> _onPhoneBookRequested(
    PhoneBookRequested event,
    Emitter<ContactsState> emit,
  ) async {
    final current = state is ContactsLoaded
        ? state as ContactsLoaded
        : _loaded(const []);

    void save({
      List<PhoneBookEntry>? phoneBook,
      String? phoneBookError,
      bool? phoneBookLoaded,
      bool? lookupInProgress,
    }) {
      _phoneBook = phoneBook ?? _phoneBook;
      _phoneBookError = phoneBookError;
      _phoneBookLoaded = phoneBookLoaded ?? _phoneBookLoaded;
      _lookupInProgress = lookupInProgress ?? _lookupInProgress;
      emit(
        current.copyWithPhoneBook(
          phoneBook: _phoneBook,
          phoneBookError: _phoneBookError,
          phoneBookLoaded: _phoneBookLoaded,
          phoneBookLookupInProgress: _lookupInProgress,
        ),
      );
    }

    // Платформенная проверка без обращения к плагину
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      save(
        phoneBookError:
            'Телефонная книга доступна в приложении на Android или iPhone',
      );
      return;
    }

    try {
      // Запрашиваем доступ к контактам, если его ещё нет
      try {
        final status = await FlutterContacts.permissions.request(
          PermissionType.read,
        );
        final ok =
            status == PermissionStatus.granted ||
            status == PermissionStatus.limited;
        if (!ok) {
          save(
            phoneBookError:
                'Нет доступа к контактам: разрешите его в настройках устройства',
          );
          return;
        }
      } catch (_) {
        /* настройка недоступна (например, в тестах) — идём дальше */
      }

      final contacts = await FlutterContacts.getAll(
        properties: {ContactProperty.phone},
      );
      final entries = <PhoneBookEntry>[];
      for (final c in contacts) {
        final phone = c.phones.isNotEmpty ? c.phones.first.number : '';
        if (phone.isEmpty) continue;
        entries.add(
          PhoneBookEntry(
            name: (c.displayName ?? '').isNotEmpty ? c.displayName! : phone,
            phone: phone,
          ),
        );
      }

      // Сначала показываем книгу как есть (кэш совпадений мог остаться)
      final initial = [
        for (final e in entries)
          PhoneBookEntry(
            name: e.name,
            phone: e.phone,
            charoUser: _directoryCache[_normalizePhone(e.phone)],
          ),
      ];
      save(
        phoneBook: initial,
        phoneBookLoaded: true,
        phoneBookError: entries.isEmpty
            ? 'В телефонной книге нет номеров'
            : null,
      );

      if (entries.isEmpty) return;

      // Проверяем каталог: кто из книги уже в ЧАРО (через Nostr-релеи)
      save(lookupInProgress: true);
      try {
        if (!NostrService.instance.isReady) {
          await NostrService.instance.start();
        }
      } catch (_) {}

      final toCheck = entries
          .map((e) => _normalizePhone(e.phone))
          .where((p) => p.length >= 10 && !_directoryCache.containsKey(p))
          .toSet()
          .take(120)
          .toList();
      // Пачками по 12 параллельно — не душим релеи и не ждём минуту
      for (var i = 0; i < toCheck.length; i += 12) {
        final chunk = toCheck.skip(i).take(12);
        await Future.wait(
          chunk.map((phone) async {
            final found = await NostrService.instance.lookupPhone(
              phone,
              timeout: const Duration(seconds: 3),
            );
            if (found != null) {
              _directoryCache[phone] = PhoneUser(
                userId: 'nostr:${found.npub}',
                displayName: found.name.isNotEmpty ? found.name : 'В ЧАРО',
                username: '',
                phone: phone,
                nostrNpub: found.npub,
              );
            }
          }),
        );
      }

      final withUsers = [
        for (final e in entries)
          PhoneBookEntry(
            name: e.name,
            phone: e.phone,
            charoUser: _directoryCache[_normalizePhone(e.phone)],
          ),
      ];
      _phoneBook = withUsers;
      _lookupInProgress = false;
      emit(
        current.copyWithPhoneBook(
          phoneBook: withUsers,
          phoneBookLoaded: true,
          phoneBookLookupInProgress: false,
        ),
      );
    } catch (e) {
      _lookupInProgress = false;
      _phoneBookError =
          'Нет доступа к контактам: разрешите его в настройках устройства';
      emit(
        current.copyWithPhoneBook(
          phoneBookError: _phoneBookError,
          phoneBookLookupInProgress: false,
        ),
      );
    }
  }

  /// Нормализация номера: только цифры, 8… → 7…, хвост из 10 цифр —
  /// так «+7 999 123-45-67», «89991234567» и «9991234567» совпадают.
  static String _normalizePhone(String raw) {
    var d = raw.replaceAll(RegExp(r'\D'), '');
    if (d.length == 11 && d.startsWith('8')) d = '7${d.substring(1)}';
    return d.length >= 10 ? d.substring(d.length - 10) : d;
  }

  /// Добавить контакт по ЧАРО-ID (npub1…) — локально, без сервера.
  Future<void> _onContactAdded(
    ContactAdded event,
    Emitter<ContactsState> emit,
  ) async {
    final id = event.identifier.trim();
    if (id.startsWith('npub1') && id.length >= 40) {
      final name = event.name.trim();
      await _localDb.insertContact(
        db.LocalContactsCompanion.insert(
          id: 'nostr:$id',
          userId: 'nostr:$id',
          contactUserId: 'nostr:$id',
          displayName: Value(name.isEmpty ? 'Собеседник' : name),
        ),
      );
    }
    add(ContactsLoadRequested());
  }

  Future<void> _onContactDeleted(
    ContactDeleted event,
    Emitter<ContactsState> emit,
  ) async {
    // Remove from local DB
    try {
      await _localDb.deleteContact(event.userId);
    } catch (e) {
      logger.w('Failed to delete contact from local DB: $e');
    }

    final current = state;
    if (current is ContactsLoaded) {
      emit(
        _loaded(
          current.contacts.where((c) => c.userId != event.userId).toList(),
        ),
      );
    }
  }

  // ─── Persistence helpers ──────────────────────────────────────────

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
