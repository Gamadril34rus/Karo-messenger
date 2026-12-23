// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:drift/drift.dart' show Value;
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/domain/charo_repository.dart';
import '../../../../core/network/api_client.dart' show CharoApiException;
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

final class ContactsSyncRequested extends ContactsEvent {}

final class ContactAdded extends ContactsEvent {
  final String identifier;
  ContactAdded({required this.identifier});
  @override
  List<Object?> get props => [identifier];
}

final class ContactDeleted extends ContactsEvent {
  final String userId;
  ContactDeleted({required this.userId});
  @override
  List<Object?> get props => [userId];
}

/// Импорт контактов устройства (после выдачи разрешения):
/// сохраняются локально — список контактов наполняется без сервера.
final class ContactsDeviceImported extends ContactsEvent {
  final List<DeviceContactEntry> entries;
  ContactsDeviceImported({required this.entries});
  @override
  List<Object?> get props => [entries];
}

/// Простейшая запись контакта устройства: имя + телефон.
class DeviceContactEntry {
  final String displayName;
  final String phone;
  const DeviceContactEntry({required this.displayName, required this.phone});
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
  ContactsLoaded({required this.contacts});
  @override
  List<Object?> get props => [contacts];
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

  ContactsBloc({required CharoRepository repository, db.AppDatabase? localDb})
    : _repository = repository,
      _localDb = localDb ?? db.AppDatabase(),
      super(ContactsInitial()) {
    on<ContactsLoadRequested>(_onLoadRequested);
    on<ContactsSyncRequested>(_onSyncRequested);
    on<ContactAdded>(_onContactAdded);
    on<ContactDeleted>(_onContactDeleted);
    on<ContactsDeviceImported>(_onDeviceImported);
  }

  Future<void> _onLoadRequested(
    ContactsLoadRequested event,
    Emitter<ContactsState> emit,
  ) async {
    emit(ContactsLoading());

    // Try loading from local cache first
    try {
      final cachedContacts = await _localDb.getAllContacts();
      if (cachedContacts.isNotEmpty) {
        emit(
          ContactsLoaded(
            contacts: cachedContacts.map(_localContactToItem).toList(),
          ),
        );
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

      emit(ContactsLoaded(contacts: contacts));
    } on CharoApiException catch (e) {
      // If we already have cached data, keep it — don't show error
      if (state is! ContactsLoaded) {
        emit(ContactsError(message: e.message));
      }
    }
  }

  Future<void> _onSyncRequested(
    ContactsSyncRequested event,
    Emitter<ContactsState> emit,
  ) async {
    await _repository.syncContacts([]);
    add(ContactsLoadRequested());
  }

  Future<void> _onContactAdded(
    ContactAdded event,
    Emitter<ContactsState> emit,
  ) async {
    // Автономный режим: контакт сохраняем локально (сервера нет)
    if (await AutonomousService.isActive()) {
      try {
        final id =
            'device-${event.identifier.replaceAll(RegExp(r'[^0-9+]'), '')}';
        await _localDb.insertContact(
          db.LocalContactsCompanion.insert(
            id: id,
            userId: id,
            contactUserId: id,
            displayName: Value(event.identifier),
          ),
        );
      } catch (e) {
        logger.w('Failed to add local contact: $e');
      }
      add(ContactsLoadRequested());
      return;
    }
    try {
      await _repository.addContact(event.identifier);
    } on CharoApiException catch (e) {
      logger.w('Add contact failed: ${e.message}');
    }
    add(ContactsLoadRequested());
  }

  Future<void> _onDeviceImported(
    ContactsDeviceImported event,
    Emitter<ContactsState> emit,
  ) async {
    // Сохраняем контакты устройства в локальную базу — они попадают
    // в общий список и в выбор участников чата.
    var saved = 0;
    for (final entry in event.entries) {
      try {
        final digits = entry.phone.replaceAll(RegExp(r'[^0-9]'), '');
        if (digits.length < 5) continue;
        final id = 'device-$digits';
        await _localDb.insertContact(
          db.LocalContactsCompanion.insert(
            id: id,
            userId: id,
            contactUserId: id,
            displayName: Value(entry.displayName),
          ),
        );
        saved++;
      } catch (_) {
        // дубликат или ошибка записи — пропускаем
      }
    }
    logger.i('Device contacts imported: $saved');
    add(ContactsLoadRequested());
  }

  Future<void> _onContactDeleted(
    ContactDeleted event,
    Emitter<ContactsState> emit,
  ) async {
    await _repository.deleteContact(event.userId);

    // Remove from local DB
    try {
      await _localDb.deleteContact(event.userId);
    } catch (e) {
      logger.w('Failed to delete contact from local DB: $e');
    }

    final current = state;
    if (current is ContactsLoaded) {
      emit(
        ContactsLoaded(
          contacts: current.contacts
              .where((c) => c.userId != event.userId)
              .toList(),
        ),
      );
    }
  }

  // ─── Persistence helpers ──────────────────────────────────────────

  Future<void> _persistContacts(List<ContactItem> contacts) async {
    try {
      await _localDb.deleteAllContacts();
      for (final contact in contacts) {
        await _localDb.insertContact(
          db.LocalContactsCompanion.insert(
            id: contact.userId,
            userId: contact.userId,
            contactUserId: contact.userId,
            displayName: Value(contact.displayName),
          ),
        );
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
