// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import '../../../../core/domain/charo_repository.dart';
import '../../../../core/nostr/nostr_service.dart';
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

/// Глобальный поиск по каталогу ЧАРО: username / имя / номер.
/// Пустая строка — сброс результатов.
final class ContactSearchRequested extends ContactsEvent {
  final String query;
  ContactSearchRequested({required this.query});
  @override
  List<Object?> get props => [query];
}

/// identifier — ЧАРО-ID (npub1…, добавляется локально) либо username
/// / UUID пользователя сервера (добавляется в контакты на сервере).
final class ContactAdded extends ContactsEvent {
  final String identifier;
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

  /// Результаты глобального поиска по каталогу (username / номер).
  final List<PhoneUser> searchResults;

  /// Идёт глобальный поиск.
  final bool searchInProgress;
  ContactsLoaded({
    required this.contacts,
    this.phoneBook = const [],
    this.phoneBookError,
    this.phoneBookLoaded = false,
    this.phoneBookLookupInProgress = false,
    this.searchResults = const [],
    this.searchInProgress = false,
  });

  ContactsLoaded copyWith({
    List<ContactItem>? contacts,
    List<PhoneBookEntry>? phoneBook,
    String? phoneBookError,
    bool? phoneBookLoaded,
    bool? phoneBookLookupInProgress,
    List<PhoneUser>? searchResults,
    bool? searchInProgress,
  }) {
    return ContactsLoaded(
      contacts: contacts ?? this.contacts,
      phoneBook: phoneBook ?? this.phoneBook,
      phoneBookError: phoneBookError,
      phoneBookLoaded: phoneBookLoaded ?? this.phoneBookLoaded,
      phoneBookLookupInProgress:
          phoneBookLookupInProgress ?? this.phoneBookLookupInProgress,
      searchResults: searchResults ?? this.searchResults,
      searchInProgress: searchInProgress ?? this.searchInProgress,
    );
  }

  @override
  List<Object?> get props => [
    contacts,
    phoneBook,
    phoneBookError,
    phoneBookLoaded,
    phoneBookLookupInProgress,
    searchResults,
    searchInProgress,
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

  /// Последний удачный список контактов — переживает закрытие экрана
  /// (блок создаётся заново на каждый заход). Без этого при медленном
  /// сервере — холодный старт хостинга занимает десятки секунд —
  /// новый экземпляр блока показывал «Контактов пока нет», и список
  /// «пропадал» до ручного нажатия «Обновить».
  static List<ContactItem> _lastContacts = const [];

  ContactsBloc({required CharoRepository repository, db.AppDatabase? localDb})
    : _repository = repository,
      _localDb = localDb ?? db.AppDatabase(),
      super(ContactsInitial()) {
    on<ContactsLoadRequested>(_onLoadRequested);
    on<PhoneBookRequested>(_onPhoneBookRequested);
    on<ContactSearchRequested>(_onContactSearchRequested);
    on<ContactAdded>(_onContactAdded);
    on<ContactDeleted>(_onContactDeleted);
  }

  ContactsLoaded _loaded(List<ContactItem> contacts) => ContactsLoaded(
    contacts: contacts,
    phoneBook: _phoneBook,
    phoneBookError: _phoneBookError,
    phoneBookLoaded: _phoneBookLoaded,
    phoneBookLookupInProgress: _lookupInProgress,
  );

  /// ВАЖНО: emit строится от ЖИВОГО state, а не от снимка, сделанного
  /// в начале обработчика. ContactsLoadRequested и PhoneBookRequested
  /// летят пачкой из initState экрана и выполняются параллельно:
  /// обработчик книги, державший устаревший снимок, перезатирал уже
  /// загруженный список контактов пустым — контакты «пропадали».
  ContactsLoaded _now() => state is ContactsLoaded
      ? state as ContactsLoaded
      : _loaded(const []);

  /// Локальные контакты (офлайн-резерв) + контакты с сервера.
  /// Как в привычных мессенджерах: контакт, добавленный при синхро-
  /// низации телефонной книги, появляется в списке у всех источников.
  Future<void> _onLoadRequested(
    ContactsLoadRequested event,
    Emitter<ContactsState> emit,
  ) async {
    // Спиннер — только когда показывать нечего (первое открытие).
    // При повторных заходах список не мигает: сразу виден прошлый
    // результат, поверх тихо догружается свежий.
    final hasSomething = _lastContacts.isNotEmpty ||
        _phoneBookLoaded ||
        _phoneBook.isNotEmpty;
    if (!hasSomething) emit(ContactsLoading());

    // 1. Локальные контакты (добавленные по ЧАРО-ID/QR) + прошлый
    //    удачный список — сразу, чтобы список был виден даже без сети
    //    и пока сервер отвечает (холодный старт хостинга — до минуты).
    List<ContactItem> local = const [];
    try {
      final cachedContacts = await _localDb.getAllContacts();
      local = cachedContacts.map(_localContactToItem).toList();
    } catch (e) {
      logger.w('Contacts local cache load failed: $e');
    }
    final base = _mergeContacts(_lastContacts, local);
    emit(_loaded(base));

    // 2. Контакты с сервера (включая добавленные синхронизацией книги)
    //    поверх локальных — у них есть username, аватар и «онлайн».
    //    При сбое сети список НЕ очищается: остаётся то, что уже есть
    //    (прошлый удачный + локальные) — как в привычных мессенджерах.
    try {
      final server = await _repository.getContacts();
      final merged = _mergeContacts(server, local);
      _lastContacts = merged;
      emit(_loaded(merged));
    } catch (e) {
      // Сервер недоступен — показываем то, что уже есть.
      logger.w('Contacts server load failed (offline?): $e');
    }
  }

  /// Серверные записи приоритетнее локальных (больше данных о человеке),
  /// повторяющиеся userId не дублируются.
  List<ContactItem> _mergeContacts(
    List<ContactItem> server,
    List<ContactItem> local,
  ) {
    final byId = <String, ContactItem>{};
    for (final c in local) {
      byId[c.userId] = c;
    }
    for (final c in server) {
      if (c.userId.isNotEmpty) byId[c.userId] = c;
    }
    final items = byId.values.toList();
    items.sort((a, b) => a.displayName.toLowerCase().compareTo(
      b.displayName.toLowerCase(),
    ));
    return items;
  }

  /// Телефонная книга устройства: кто уже в ЧАРО, кого позвать.
  /// Как в привычных мессенджерах:
  ///  1) номера уходят на сервер — он возвращает тех, кто уже
  ///     зарегистрирован, и САМ добавляет их в ваши контакты;
  ///  2) если сервер недоступен — резервный поиск по каталогу
  ///     на Nostr-релеях (по ЧАРО-ID).
  Future<void> _onPhoneBookRequested(
    PhoneBookRequested event,
    Emitter<ContactsState> emit,
  ) async {
    void save({
      List<ContactItem>? contacts,
      List<PhoneBookEntry>? phoneBook,
      String? phoneBookError,
      bool? phoneBookLoaded,
      bool? lookupInProgress,
    }) {
      _phoneBook = phoneBook ?? _phoneBook;
      // null не должен затирать прежнюю ошибку: copyWith(phoneBookError: …)
      // здесь используется как «установить значение», поэтому отличаем
      // «сбросить ошибку» (пустая строка) от «не трогать» (null).
      if (phoneBookError != null) _phoneBookError = phoneBookError;
      _phoneBookLoaded = phoneBookLoaded ?? _phoneBookLoaded;
      _lookupInProgress = lookupInProgress ?? _lookupInProgress;
      emit(
        _now().copyWith(
          contacts: contacts,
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
      // Запрашиваем доступ к контактам, если его ещё нет. Запрос
      // повторяется при каждом заходе на экран: если пользователь
      // отказал случайно — следующее открытие (или «Обновить» в
      // меню) снова покажет системный диалог.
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
                'Нет доступа к контактам. Нажмите «Обновить» в меню ⋮ — '
                'появится запрос доступа. Или разрешите доступ в настройках '
                'устройства',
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
        // Пустая строка = «сбросить прежнюю ошибку» (см. save): книга
        // успешно прочитана, старое «нет доступа» больше неактуально.
        phoneBookError: entries.isEmpty ? 'В телефонной книге нет номеров' : '',
      );

      if (entries.isEmpty) return;

      save(lookupInProgress: true);

      final rawPhones = entries.map((e) => e.phone).toList();

      // ── 1. Сервер: синхронизация телефонной книги ──────────────────
      // Сервер возвращает всех зарегистрированных владельцев номеров
      // и сам добавляет их в контакты — как только человек установил
      // ЧАРО и указал номер, он появляется у вас в списке.
      var serverOk = false;
      try {
        final synced = await _repository.syncContacts(rawPhones);
        serverOk = true;
        logger.i(
          'Phone book synced: ${synced['added']} новых контактов из ${synced['total']}',
        );

        // Обновляем основной список: совпавшие уже в контактах.
        await _reloadContacts(emit);

        final matched = await _repository.lookupPhones(rawPhones);
        final byPhone = <String, PhoneUser>{};
        for (final u in matched) {
          final norm = _normalizePhone(u.phone);
          if (norm.isNotEmpty) byPhone[norm] = u;
        }

        final withUsers = [
          for (final e in entries)
            PhoneBookEntry(
              name: e.name,
              phone: e.phone,
              charoUser:
                  byPhone[_normalizePhone(e.phone)] ??
                  _directoryCache[_normalizePhone(e.phone)],
            ),
        ];
        _phoneBook = withUsers;
        _lookupInProgress = false;
        emit(
          _now().copyWith(
            phoneBook: withUsers,
            phoneBookLoaded: true,
            phoneBookLookupInProgress: false,
          ),
        );
        return; // сервер всё сделал — Nostr-поиск не нужен
      } catch (e) {
        logger.w('Contacts server sync/lookup failed (offline?): $e');
      }

      // ── 2. Резерв: каталог на Nostr-релеях (по ЧАРО-ID) ────────────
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

      // Найденных по каталогу сохраняем как локальные контакты —
      // они остаются в списке «Контакты в ЧАРО» и без телефонной книги.
      var addedLocal = 0;
      for (final e in withUsers) {
        final u = e.charoUser;
        final npub = u?.nostrNpub;
        if (u != null && npub != null && npub.startsWith('npub1')) {
          try {
            await _localDb.insertContact(
              db.LocalContactsCompanion.insert(
                id: u.userId,
                userId: u.userId,
                contactUserId: u.userId,
                displayName: Value(
                  (u.displayName.isNotEmpty ? u.displayName : e.name),
                ),
              ),
            );
            addedLocal++;
          } catch (_) {}
        }
      }

      List<ContactItem>? refreshed;
      if (addedLocal > 0) {
        try {
          final cached = await _localDb.getAllContacts();
          refreshed = cached.map(_localContactToItem).toList();
        } catch (_) {}
      }

      emit(
        _now().copyWith(
          contacts: refreshed,
          phoneBook: withUsers,
          phoneBookLoaded: true,
          phoneBookLookupInProgress: false,
        ),
      );
    } catch (e) {
      _lookupInProgress = false;
      _phoneBookError =
          'Нет доступа к контактам. Нажмите «Обновить» в меню ⋮ — '
          'появится запрос доступа. Или разрешите доступ в настройках '
          'устройства';
      emit(
        _now().copyWith(
          phoneBookError: _phoneBookError,
          phoneBookLookupInProgress: false,
        ),
      );
    }
  }

  /// Перечитывает контакты (сервер + локальные) и обновляет список,
  /// не трогая секции телефонной книги.
  Future<void> _reloadContacts(Emitter<ContactsState> emit) async {
    List<ContactItem> local = const [];
    try {
      final cached = await _localDb.getAllContacts();
      local = cached.map(_localContactToItem).toList();
    } catch (_) {}
    List<ContactItem> server = const [];
    try {
      server = await _repository.getContacts();
    } catch (_) {}
    final merged = _mergeContacts(server, local);
    _lastContacts = merged;
    emit(
      _now().copyWith(
        contacts: merged,
        phoneBookLoaded: true,
      ),
    );
  }

  /// Глобальный поиск: username / имя / номер по каталогу ЧАРО —
  /// можно найти человека, которого ещё нет в контактах.
  Future<void> _onContactSearchRequested(
    ContactSearchRequested event,
    Emitter<ContactsState> emit,
  ) async {
    final q = event.query.trim();
    if (state is! ContactsLoaded) return;
    if (q.isEmpty) {
      emit((state as ContactsLoaded).copyWith(
        searchResults: const [],
        searchInProgress: false,
      ));
      return;
    }
    emit((state as ContactsLoaded).copyWith(searchInProgress: true));
    try {
      final results = await _repository.searchUsers(q);
      final mapped = [
        for (final u in results)
          PhoneUser(
            userId: u.userId,
            displayName:
                (u.displayName?.isNotEmpty ?? false) ? u.displayName! : u.username,
            username: u.username,
            avatarUrl: u.avatarUrl,
          ),
      ];
      final existing = (state as ContactsLoaded)
          .contacts
          .map((c) => c.userId)
          .toSet();
      final filtered = mapped
          .where((u) => u.userId.isNotEmpty && !existing.contains(u.userId))
          .toList();
      emit((state as ContactsLoaded).copyWith(
        searchResults: filtered,
        searchInProgress: false,
      ));
    } catch (e) {
      logger.w('Global user search failed: $e');
      emit((state as ContactsLoaded).copyWith(
        searchResults: const [],
        searchInProgress: false,
      ));
    }
  }

  /// Нормализация номера: только цифры, 8… → 7…, хвост из 10 цифр —
  /// так «+7 999 123-45-67», «89991234567» и «9991234567» совпадают.
  static String _normalizePhone(String raw) {
    var d = raw.replaceAll(RegExp(r'\D'), '');
    if (d.length == 11 && d.startsWith('8')) d = '7${d.substring(1)}';
    return d.length >= 10 ? d.substring(d.length - 10) : d;
  }

  /// Добавить контакт: ЧАРО-ID (npub1…) — локально; username / UUID —
  /// в контакты на сервере (появится у обоих списков).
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
    } else if (id.isNotEmpty) {
      try {
        await _repository.addContact(id);
      } catch (e) {
        logger.w('Server contact add failed: $e');
      }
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
    // И с сервера — если это серверный контакт (UUID)
    if (!event.userId.startsWith('nostr:')) {
      try {
        await _repository.deleteContact(event.userId);
      } catch (_) {}
    }

    final current = state;
    if (current is ContactsLoaded) {
      final remaining = current.contacts
          .where((c) => c.userId != event.userId)
          .toList();
      _lastContacts = remaining;
      emit(
        current.copyWith(
          contacts: remaining,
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
