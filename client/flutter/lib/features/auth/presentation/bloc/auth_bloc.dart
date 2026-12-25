// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';

import '../../../../core/domain/charo_repository.dart';
import '../../../../core/e2ee/e2ee_manager.dart';
import '../../../../core/network/api_client.dart' show CharoApiException;
import '../../../../core/storage/secure_storage.dart';
import '../../../../core/network/ws_client.dart';
import '../../../../core/audio/notification_service.dart';
import '../../../../core/nostr/nostr_service.dart';
import '../../../../core/services/autonomous_service.dart';
import '../../../../core/services/startup_permissions_service.dart';
import '../../../../core/storage/local_db.dart' as db;
import '../../../../core/utils/logger.dart';

// ─── События ──────────────────────────────────────────────────────

sealed class AuthEvent extends Equatable {
  @override
  List<Object?> get props => [];
}

/// Проверка текущей авторизации при запуске
final class AuthCheckRequested extends AuthEvent {}

/// Запрос входа (телефон/email)
final class AuthLoginRequested extends AuthEvent {
  final String identifier;
  final String method; // 'phone' | 'email'

  AuthLoginRequested({required this.identifier, required this.method});

  @override
  List<Object?> get props => [identifier, method];
}

/// Верификация OTP-кода
final class AuthOtpSubmitted extends AuthEvent {
  final String identifier;
  final String code;
  final String method;

  AuthOtpSubmitted({
    required this.identifier,
    required this.code,
    required this.method,
  });

  @override
  List<Object?> get props => [identifier, code, method];
}

/// Запрос регистрации
final class AuthRegisterRequested extends AuthEvent {
  final String username;
  final String displayName;
  final String? phone;
  final String? email;
  final bool consentGiven;
  final bool ageConfirmed;
  final bool termsAccepted;

  AuthRegisterRequested({
    required this.username,
    required this.displayName,
    this.phone,
    this.email,
    required this.consentGiven,
    required this.ageConfirmed,
    required this.termsAccepted,
  });

  @override
  List<Object?> get props => [
    username,
    displayName,
    phone,
    email,
    consentGiven,
    ageConfirmed,
    termsAccepted,
  ];
}

/// OAuth авторизация
final class AuthOAuthRequested extends AuthEvent {
  final String provider; // 'google' | 'apple'

  AuthOAuthRequested({required this.provider});

  @override
  List<Object?> get props => [provider];
}

/// Включение 2FA
final class Auth2faEnabled extends AuthEvent {
  final String code;

  Auth2faEnabled({required this.code});

  @override
  List<Object?> get props => [code];
}

/// Верификация 2FA при входе (после OTP или пароля)
final class Auth2faVerifyRequested extends AuthEvent {
  final String tempToken;
  final String code;

  Auth2faVerifyRequested({required this.tempToken, required this.code});

  @override
  List<Object?> get props => [tempToken, code];
}

/// Выход
final class AuthLogoutRequested extends AuthEvent {}

/// Регистрация локального аккаунта: имя и телефон. Сервера у ЧАРО нет —
/// аккаунт живёт на устройстве, связь идёт через Nostr-релеи.
final class AuthLocalSignupRequested extends AuthEvent {
  final String name;
  final String phone;

  AuthLocalSignupRequested({required this.name, required this.phone});

  @override
  List<Object?> get props => [name, phone];
}

/// Регистрация+вход на СВОЁМ сервере (server-lite): создаём аккаунт
/// (username генерируется из имени), затем запрашиваем код — код
/// придёт в ответе /auth/login и покажется на экране ввода.
final class AuthServerSignupRequested extends AuthEvent {
  final String name;
  final String phone;

  AuthServerSignupRequested({required this.name, required this.phone});

  @override
  List<Object?> get props => [name, phone];
}

/// Удаление аккаунта
final class AuthDeleteAccountRequested extends AuthEvent {
  final String confirmation; // Пользователь должен ввести "DELETE"

  AuthDeleteAccountRequested({required this.confirmation});

  @override
  List<Object?> get props => [confirmation];
}

/// Обновление токена
final class AuthRefreshRequested extends AuthEvent {}

/// Восстановление удалённого аккаунта (30-дневный grace period)
final class AuthAccountRecoveryRequested extends AuthEvent {
  final String accountId;
  final String recoveryCode;

  AuthAccountRecoveryRequested({
    required this.accountId,
    required this.recoveryCode,
  });

  @override
  List<Object?> get props => [accountId, recoveryCode];
}

// ─── Состояния ────────────────────────────────────────────────────

sealed class AuthState extends Equatable {
  @override
  List<Object?> get props => [];
}

/// Начальное состояние
final class AuthInitial extends AuthState {}

/// Загрузка
final class AuthLoading extends AuthState {}

/// Пользователь авторизован
final class AuthAuthenticated extends AuthState {
  final String userId;
  final String username;
  final String? displayName;
  final String? avatarUrl;

  AuthAuthenticated({
    required this.userId,
    required this.username,
    this.displayName,
    this.avatarUrl,
  });

  @override
  List<Object?> get props => [userId, username, displayName, avatarUrl];
}

/// Пользователь не авторизован
final class AuthUnauthenticated extends AuthState {}

/// OTP отправлен — ожидаем ввод кода
final class AuthOtpSent extends AuthState {
  final String identifier;
  final String method;
  final int expiresIn; // секунды

  /// Код из ответа сервера (свой server-lite: SMS не отправляется,
  /// код приходит прямо в API-ответе и показывается на экране).
  final String? devCode;

  AuthOtpSent({
    required this.identifier,
    required this.method,
    this.expiresIn = 120,
    this.devCode,
  });

  @override
  List<Object?> get props => [identifier, method, expiresIn, devCode];
}

/// Ошибка
final class AuthError extends AuthState {
  final String message;

  AuthError({required this.message});

  @override
  List<Object?> get props => [message];
}

/// Аккаунт удалён — ожидание подтверждения удаления (recovery code returned)
final class AuthAccountDeleted extends AuthState {
  final String accountId;
  final String recoveryCode;

  AuthAccountDeleted({required this.accountId, required this.recoveryCode});

  @override
  List<Object?> get props => [accountId, recoveryCode];
}

/// Аккаунт восстановлен (30-дневный grace period)
final class AuthAccountRecovered extends AuthState {}

/// 2FA требуется — ожидаем ввод TOTP-кода
final class Auth2faRequired extends AuthState {
  final String tempToken;
  final String identifier;

  Auth2faRequired({required this.tempToken, required this.identifier});

  @override
  List<Object?> get props => [tempToken, identifier];
}

// ─── BLoC ─────────────────────────────────────────────────────────

class AuthBloc extends Bloc<AuthEvent, AuthState> {
  final CharoRepository _repository;
  final SecureStorageHelper _secureStorage;
  final WsClient _wsClient;

  AuthBloc({
    required CharoRepository repository,
    required SecureStorageHelper secureStorage,
    required WsClient wsClient,
  }) : _repository = repository,
       _secureStorage = secureStorage,
       _wsClient = wsClient,
       super(AuthInitial()) {
    on<AuthCheckRequested>(_onCheckRequested);
    on<AuthLoginRequested>(_onLoginRequested);
    on<AuthOtpSubmitted>(_onOtpSubmitted);
    on<AuthRegisterRequested>(_onRegisterRequested);
    on<AuthOAuthRequested>(_onOAuthRequested);
    on<AuthLogoutRequested>(_onLogoutRequested);
    on<AuthLocalSignupRequested>(_onLocalSignupRequested);
    on<AuthServerSignupRequested>(_onServerSignupRequested);
    on<AuthDeleteAccountRequested>(_onDeleteAccountRequested);
    on<AuthRefreshRequested>(_onRefreshRequested);
    on<AuthAccountRecoveryRequested>(_onAccountRecoveryRequested);
    on<Auth2faVerifyRequested>(_on2faVerifyRequested);
  }

  // ─── Проверка авторизации ──────────────────────────────────────
  Future<void> _onCheckRequested(
    AuthCheckRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      var token = await _secureStorage.getAccessToken();

      // Локальная сессия могла «потерять» маркер в secure storage
      // (Keystore недоступен, восстановление бэкапа) — восстанавливаем
      // по флагу в SharedPreferences и продолжаем без сервера.
      if (token == null || token.isEmpty) {
        await AutonomousService.restoreSession(_secureStorage);
        token = await _secureStorage.getAccessToken();
      }

      if (token == null || token.isEmpty) {
        emit(AuthUnauthenticated());
        return;
      }

      // Автономный режим: маркерный токен — серверные вызовы не нужны
      if (token == AutonomousService.localToken) {
        AutonomousService.active = true;
        // Интернет-связь: без этого после перезапуска приложения
        // входящие сообщения не приходили, пока не откроешь «Контакты»
        // (guard есть только в initState экрана контактов).
        if (!NostrService.instance.isReady) {
          NostrService.instance.start().catchError((_) {});
        }
        final uid = await _secureStorage.getUserId();
        if (uid != null && uid.isNotEmpty) {
          AutonomousService.setLocalUserId(uid);
        }
        emit(
          AuthAuthenticated(
            userId: AutonomousService.localUserId,
            username: 'me',
            displayName: await AutonomousService.profileName(),
          ),
        );
        // Первый вход: спрашиваем все разрешения пачкой (уведомления,
        // камера, микрофон, контакты, гео, медиа) — как в привычных
        // мессенджерах. Не блокирует вход: диалоги поверх логина.
        unawaited(
          StartupPermissionsService.instance.requestIfFirstLogin(),
        );
        return;
      }

      // Проверяем валидность токена через профиль
      final profile = await _repository.getMyProfile();

      // Подключаем WebSocket
      await _wsClient.connect();

      // Инициализация E2EE
      await E2EEKeyManager.instance.initialize(profile.userId);

      // Инициализация звуков уведомлений
      await NotificationService.instance.initialize();

      emit(
        AuthAuthenticated(
          userId: profile.userId,
          username: profile.username,
          displayName: profile.displayName,
          avatarUrl: profile.avatarUrl,
        ),
      );
      unawaited(
        StartupPermissionsService.instance.requestIfFirstLogin(),
      );
    } catch (e) {
      logger.w('Auth check failed: $e');
      // Пробуем обновить токен
      try {
        await _refreshTokens();
        add(AuthCheckRequested());
      } catch (_) {
        emit(AuthUnauthenticated());
      }
    }
  }

  // ─── Вход ──────────────────────────────────────────────────────
  Future<void> _onLoginRequested(
    AuthLoginRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      final result = await _repository.login(event.identifier, event.method);

      emit(AuthOtpSent(
        identifier: event.identifier,
        method: event.method,
        devCode: result.devCode,
      ));
    } on CharoApiException catch (e) {
      emit(AuthError(message: e.message));
    } catch (e) {
      emit(AuthError(message: 'Неизвестная ошибка: $e'));
    }
  }

  // ─── Верификация OTP ───────────────────────────────────────────
  Future<void> _onOtpSubmitted(
    AuthOtpSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      final result = await _repository.verifyOtp(
        event.identifier,
        event.code,
        event.method,
      );

      // Check if 2FA is required
      if (result.requires2fa) {
        emit(
          Auth2faRequired(
            tempToken: result.tempToken ?? '',
            identifier: event.identifier,
          ),
        );
        return;
      }

      await _saveTokens(
        accessToken: result.accessToken,
        refreshToken: result.refreshToken,
      );

      // Подключаем WebSocket
      await _wsClient.connect();

      // Инициализация E2EE
      await E2EEKeyManager.instance.initialize(result.userId);
      await _secureStorage.setUserId(result.userId);

      // Инициализация звуков уведомлений
      await NotificationService.instance.initialize();

      emit(
        AuthAuthenticated(
          userId: result.userId,
          username: result.username,
          displayName: result.displayName,
          avatarUrl: result.avatarUrl,
        ),
      );
      unawaited(
        StartupPermissionsService.instance.requestIfFirstLogin(),
      );
    } on CharoApiException catch (e) {
      emit(AuthError(message: e.message));
    }
  }

  // ─── Регистрация ───────────────────────────────────────────────
  Future<void> _onRegisterRequested(
    AuthRegisterRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      await _repository.register(
        username: event.username,
        displayName: event.displayName,
        phone: event.phone,
        email: event.email,
        consentGiven: event.consentGiven,
        ageConfirmed: event.ageConfirmed,
        termsAccepted: event.termsAccepted,
      );

      // После регистрации отправляем OTP
      if (event.phone != null) {
        emit(AuthOtpSent(identifier: event.phone!, method: 'phone'));
      } else if (event.email != null) {
        emit(AuthOtpSent(identifier: event.email!, method: 'email'));
      }
    } on CharoApiException catch (e) {
      emit(AuthError(message: e.message));
    }
  }

  // ─── OAuth ─────────────────────────────────────────────────────
  Future<void> _onOAuthRequested(
    AuthOAuthRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      final oauthResult = await _repository.getOAuthUrl(event.provider);

      // Store OAuth state for callback verification
      await _secureStorage.setOAuthState(
        provider: event.provider,
        state: oauthResult.state,
      );

      // The BLoC fetches the redirect URL — UI layer handles the actual redirect
      logger.i(
        'OAuth ${event.provider}: redirect URL received — UI handles redirect',
      );
    } on CharoApiException catch (e) {
      emit(AuthError(message: e.message));
    }
  }

  // ─── Выход ─────────────────────────────────────────────────────
  Future<void> _onLogoutRequested(
    AuthLogoutRequested event,
    Emitter<AuthState> emit,
  ) async {
    await AutonomousService.deactivate();
    try {
      await _repository.logout();
    } catch (_) {}

    await _wsClient.disconnect();
    await E2EEKeyManager.instance.wipeAllKeys();
    await _secureStorage.clearAll();
    emit(AuthUnauthenticated());
  }

  /// Локальная регистрация: имя и телефон, сессия на устройстве.
  /// Номер публикуется (в виде хеша) в каталог на Nostr-релеях —
  /// по нему вас найдут знакомые из телефонной книги.
  Future<void> _onLocalSignupRequested(
    AuthLocalSignupRequested event,
    Emitter<AuthState> emit,
  ) async {
    final name = event.name.trim();
    if (name.isEmpty) {
      emit(AuthError(message: 'Введите имя'));
      return;
    }
    if (event.phone.replaceAll(RegExp(r'\D'), '').length < 10) {
      emit(AuthError(message: 'Введите номер телефона'));
      return;
    }
    emit(AuthLoading());
    try {
      // Общий синглтон БД из DI — тот же инстанс, что у блоков экранов
      await AutonomousService.enter(
        _secureStorage,
        GetIt.instance<db.AppDatabase>(),
        name: name,
        phone: event.phone.replaceAll(RegExp(r'\D'), ''),
      );
      emit(
        AuthAuthenticated(
          userId: AutonomousService.localUserId,
          username: 'me',
          displayName: name,
        ),
      );
      unawaited(
        StartupPermissionsService.instance.requestIfFirstLogin(),
      );
    } catch (e) {
      logger.e('Local signup error: $e');
      emit(AuthError(message: 'Не удалось создать аккаунт'));
    }
  }

  // ─── Регистрация на своём сервере (server-lite) ────────────────
  Future<void> _onServerSignupRequested(
    AuthServerSignupRequested event,
    Emitter<AuthState> emit,
  ) async {
    final name = event.name.trim();
    if (name.isEmpty) {
      emit(AuthError(message: 'Введите имя'));
      return;
    }
    final phoneDigits = event.phone.replaceAll(RegExp(r'\D'), '');
    if (phoneDigits.length < 10) {
      emit(AuthError(message: 'Введите номер телефона'));
      return;
    }
    emit(AuthLoading());
    try {
      // username: транслит не нужен — латиница/цифры из имени,
      // короткие имена дополняем, в конце хвост телефона для уникальности
      var base = name
          .replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')
          .replaceAll(RegExp(r'_+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '')
          .toLowerCase();
      if (base.length < 3) base = 'charo_$base';
      if (base.length > 24) base = base.substring(0, 24);
      final finalUsername = '${base}_${phoneDigits.substring(phoneDigits.length - 4)}';

      // Регистрируем (409 = уже есть — это нормально, просто войдём)
      try {
        await _repository.register(
          username: finalUsername,
          displayName: name,
          phone: event.phone,
          consentGiven: true,
          ageConfirmed: true,
          termsAccepted: true,
        );
      } on CharoApiException catch (e) {
        // «занят» — ок, продолжаем вход; прочее — ошибка входа не критична,
        // login всё равно скажет, есть ли пользователь
        if (!e.message.contains('занят') && !e.message.contains('registered')) {
          logger.w('Server signup register: ${e.message}');
        }
      }

      // Логин — код придёт в ответе (свой сервер не шлёт SMS)
      final result = await _repository.login(event.phone, 'phone');
      emit(AuthOtpSent(
        identifier: event.phone,
        method: 'phone',
        devCode: result.devCode,
      ));
    } on CharoApiException catch (e) {
      emit(AuthError(message: e.message));
    } catch (e) {
      logger.e('Server signup error: $e');
      emit(AuthError(message: 'Сервер недоступен. Проверьте адрес и что server.js запущен.'));
    }
  }

  // ─── Удаление аккаунта ─────────────────────────────────────────
  Future<void> _onDeleteAccountRequested(
    AuthDeleteAccountRequested event,
    Emitter<AuthState> emit,
  ) async {
    if (event.confirmation != 'DELETE') {
      emit(AuthError(message: 'Введите DELETE для подтверждения'));
      return;
    }

    emit(AuthLoading());
    try {
      final result = await _repository.deleteAccount(event.confirmation);

      await _wsClient.disconnect();
      await _secureStorage.clearAll();
      emit(
        AuthAccountDeleted(
          accountId: result.accountId,
          recoveryCode: result.recoveryCode,
        ),
      );
    } on CharoApiException catch (e) {
      emit(AuthError(message: e.message));
    }
  }

  // ─── Восстановление аккаунта ───────────────────────────────────
  Future<void> _onAccountRecoveryRequested(
    AuthAccountRecoveryRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      final result = await _repository.recoverAccount(
        event.accountId,
        event.recoveryCode,
      );

      await _saveTokens(
        accessToken: result.accessToken,
        refreshToken: result.refreshToken,
      );

      // After recovery, fetch user profile
      final profile = await _repository.getMyProfile();
      await _secureStorage.setUserId(profile.userId);
      await _wsClient.connect();
      await E2EEKeyManager.instance.initialize(profile.userId);
      await NotificationService.instance.initialize();

      emit(
        AuthAuthenticated(
          userId: profile.userId,
          username: profile.username,
          displayName: profile.displayName,
          avatarUrl: profile.avatarUrl,
        ),
      );
      unawaited(
        StartupPermissionsService.instance.requestIfFirstLogin(),
      );
    } on CharoApiException catch (e) {
      emit(AuthError(message: e.message));
    } catch (e) {
      emit(AuthError(message: 'Неизвестная ошибка: $e'));
    }
  }

  // ─── Обновление токена ─────────────────────────────────────────
  Future<void> _onRefreshRequested(
    AuthRefreshRequested event,
    Emitter<AuthState> emit,
  ) async {
    try {
      await _refreshTokens();
      add(AuthCheckRequested());
    } catch (e) {
      emit(AuthUnauthenticated());
    }
  }

  // ─── Верификация 2FA ────────────────────────────────────────────
  Future<void> _on2faVerifyRequested(
    Auth2faVerifyRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      final result = await _repository.verify2fa(event.tempToken, event.code);

      await _saveTokens(
        accessToken: result.accessToken,
        refreshToken: result.refreshToken,
      );

      // Подключаем WebSocket
      await _wsClient.connect();

      // Инициализация E2EE
      await E2EEKeyManager.instance.initialize(result.userId);
      await _secureStorage.setUserId(result.userId);

      // Инициализация звуков уведомлений
      await NotificationService.instance.initialize();

      emit(
        AuthAuthenticated(
          userId: result.userId,
          username: result.username,
          displayName: result.displayName,
          avatarUrl: result.avatarUrl,
        ),
      );
      unawaited(
        StartupPermissionsService.instance.requestIfFirstLogin(),
      );
    } on CharoApiException catch (e) {
      emit(AuthError(message: e.message));
    }
  }

  // ─── Вспомогательные методы ────────────────────────────────────
  Future<void> _saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    await _secureStorage.setAccessToken(accessToken);
    await _secureStorage.setRefreshToken(refreshToken);
  }

  Future<void> _refreshTokens() async {
    final refreshToken = await _secureStorage.getRefreshToken();
    if (refreshToken == null) throw Exception('No refresh token');

    final result = await _repository.refreshTokens();
    await _saveTokens(
      accessToken: result.accessToken,
      refreshToken: result.refreshToken,
    );
  }
}

// CharoApiException imported from api_client.dart above
