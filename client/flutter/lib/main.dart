// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'core/theme/app_theme.dart';
import 'core/routing/app_router.dart';
import 'core/constants/app_constants.dart';
import 'core/network/api_client.dart';
import 'core/network/network_quality_monitor.dart';
import 'core/network/ws_client.dart';
import 'core/network/p2p_file_service.dart';
import 'core/storage/secure_storage.dart';
import 'core/storage/local_db.dart';
import 'core/domain/charo_repository.dart';
import 'core/data/charo_api_repository.dart';
import 'core/e2ee/e2ee_manager.dart';
import 'core/nostr/nostr_service.dart';
import 'core/services/autonomous_service.dart';
import 'core/audio/notification_service.dart';
import 'core/utils/logger.dart';
import 'i18n/localizations_delegate.dart';

// Desktop support
import 'core/desktop/desktop_initializer.dart';
import 'core/desktop/desktop_hotkeys.dart';
import 'core/desktop/desktop_platform.dart';

import 'core/services/emergency_mode_service.dart';
import 'core/services/offline_sync_service.dart';
import 'core/services/push_notification_service.dart';
import 'core/services/voice_message_service.dart';
import 'core/services/disappearing_messages_service.dart';
import 'core/services/presence_service.dart';
import 'core/services/block_list_service.dart';
import 'core/services/group_management_service.dart';
import 'core/services/email_verification_service.dart';
import 'core/services/crash_reporting_service.dart';
import 'core/services/tts_service.dart';
import 'core/services/transcription_service.dart';

import 'features/calls/presentation/screens/incoming_call_screen.dart';
import 'features/calls/data/call_history_service.dart';
import 'features/calls/data/call_item.dart';

import 'features/auth/presentation/bloc/auth_bloc.dart';
import 'features/chat/presentation/bloc/chat_list/chat_bloc.dart';
import 'features/chat/presentation/bloc/chat_detail/chat_bloc.dart';
import 'features/contacts/presentation/bloc/contacts_bloc.dart';
import 'features/calls/presentation/bloc/calls_bloc.dart';
import 'features/stories/presentation/bloc/stories_bloc.dart';
import 'features/profile/presentation/bloc/profile_bloc.dart';
import 'features/settings/presentation/bloc/settings_bloc.dart';
import 'features/ai_assistant/presentation/bloc/ai_assistant_bloc.dart';

final sl = GetIt.instance;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Платформенная инициализация (окно/трей/хоткеи на десктопе, ориентация
  // и системная строка состояния на мобильных). На вебе всё это no-op,
  // но ошибка здесь тоже не должна мешать запуску UI.
  try {
    // Десктопная инициализация (окно, трей, хоткеи)
    if (DesktopPlatform.isDesktop) {
      await DesktopInitializer.instance.initialize();
      DesktopHotkeys.instance.initialize();
    }

    // Строгая ориентация для мобильных
    if (DesktopPlatform.isMobile) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }

    // Строка состояния
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
      ),
    );
  } catch (e, st) {
    logger.e('$e\n$st');
  }

  // Инициализация хранилищ и зависимостей.
  //
  // Всё, что может упасть на старте (Hive, drift/sqlite3 на вебе, secure
  // storage, регистрация сервисов), обёрнуто в try/catch: runApp() должен
  // выполниться в любом случае, иначе пользователь видит бесконечную
  // заставку загрузки, а причина остаётся безымянным Uncaught Error
  // в main.dart.js.
  Object? startupError;
  StackTrace? startupStackTrace;

  try {
    await Hive.initFlutter();
    final secureStorage = SecureStorageHelper();
    final localDb = AppDatabase();

    // Регистрация зависимостей
    await _setupDependencies(secureStorage, localDb);

    logger.i('🚀 ЧАРО v${AppConstants.appVersion} запущен');
  } catch (e, st) {
    startupError = e;
    startupStackTrace = st;
    logger.e('$e\n$st');
  }

  if (startupError == null) {
    runApp(const AppCharoApp());
  } else {
    runApp(StartupErrorApp(
      error: startupError!,
      stackTrace: startupStackTrace,
    ));
  }
}

/// Экран критической ошибки запуска.
///
/// Показывается вместо белого экрана/вечной заставки, если инициализация
/// приложения не удалась. Полный текст ошибки продублирован в консоли
/// (`logger.e`).
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({
    super.key,
    required this.error,
    this.stackTrace,
  });

  final Object error;
  final StackTrace? stackTrace;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ЧАРО',
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF2563EB),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'ЧАРО не удалось запустить',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Подробности ошибки также выведены в консоль.',
                    style: TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                  const SizedBox(height: 20),
                  SelectableText(
                    '$error',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontFamily: 'monospace',
                    ),
                  ),
                  if (stackTrace != null) ...[
                    const SizedBox(height: 16),
                    SelectableText(
                      '$stackTrace',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _setupDependencies(
  SecureStorageHelper secureStorage,
  AppDatabase localDb,
) async {
  // Core
  sl.registerLazySingleton<SecureStorageHelper>(() => secureStorage);
  sl.registerLazySingleton<AppDatabase>(() => localDb);

  // Network
  final apiClient = ApiClient(sl());
  sl.registerLazySingleton<ApiClient>(() => apiClient);
  // ApiClient внутри WsClient: без него REST long-polling fallback
  // (когда DPI рвёт WSS) не может включиться
  sl.registerLazySingleton<WsClient>(() => WsClient(sl(), apiClient: apiClient));

  // Repository — абстрактный слой для замены сервера
  sl.registerLazySingleton<CharoRepository>(() => CharoApiRepository(
    apiClient: sl(), wsClient: sl(),
  ));

  // E2EE — connect to ApiClient for server key publishing
  E2EEKeyManager.instance.setApiClient(apiClient);

  // ─── Сервисы ──────────────────────────────────────────────────────

  // Offline-First: синхронизация очереди и gap-filling
  sl.registerLazySingleton<OfflineSyncService>(() => OfflineSyncService.instance);

  // Push-уведомления (FCM/APNS)
  sl.registerLazySingleton<PushNotificationService>(() => PushNotificationService.instance);

  // Голосовые сообщения (запись через record package)
  sl.registerLazySingleton<VoiceMessageService>(() => VoiceMessageService.instance);

  // Исчезающие сообщения (клиентские таймеры)
  sl.registerLazySingleton<DisappearingMessagesService>(() => DisappearingMessagesService.instance);

  // Присутствие (online/offline, «был(а) в сети»)
  sl.registerLazySingleton<PresenceService>(() => PresenceService.instance);

  // Чёрный список
  sl.registerLazySingleton<BlockListService>(() => BlockListService(repository: sl()));

  // Управление группами
  sl.registerLazySingleton<GroupManagementService>(() => GroupManagementService(repository: sl()));

  // Верификация email
  sl.registerLazySingleton<EmailVerificationService>(() => EmailVerificationService(apiClient: sl()));

  // Crash reporting (Sentry)
  sl.registerLazySingleton<CrashReportingService>(() => CrashReportingService.instance);

  // P2P-передача файлов напрямую между устройствами (WebRTC DataChannel,
  // как в ICQ). Сервер видит только сигналы offer/answer, сами байты
  // идут напрямую и зашифрованы DTLS — без этого экземпляра
  // P2pFileService.instance == null и прямые передачи не работают.
  final p2pFiles = P2pFileService(
    wsClient: sl<WsClient>(),
    apiClient: sl<ApiClient>(),
    localDb: sl<AppDatabase>(),
  );
  sl.registerLazySingleton<P2pFileService>(() => p2pFiles);

  // Озвучивание сообщений системным TTS-движком (бесплатно, офлайн)
  sl.registerLazySingleton<TtsService>(() => TtsService.instance);

  // Распознавание голосовых в текст (серверный Whisper + кэш)
  sl.registerLazySingleton<TranscriptionService>(() => TranscriptionService.instance);

  // ─── Инициализация сервисов ──────────────────────────────────────

  // Disappearing messages — привязка к локальной БД
  sl<DisappearingMessagesService>().initialize(localDb);

  // Presence — подписка на WS events
  sl<PresenceService>().initialize(sl<WsClient>());

  // Push-уведомления — инициализация
  await sl<PushNotificationService>().initialize();

  // Crash reporting — Sentry
  await sl<CrashReportingService>().initialize();

  // P2P-передача: подписка на сигналы + восстановление реестра
  // принятых файлов (переживает рестарт)
  await sl<P2pFileService>().initialize();

  // TTS + транскрипция голосовых
  await sl<TtsService>().initialize();
  await sl<TranscriptionService>().initialize();

  // Режим ЧС: восстановление состояния + монитор качества сети —
  // автодетекция «резаной» сети (H/Edge) при беспилотной опасности
  await EmergencyModeService.instance.initialize();
  NetworkQualityMonitor.instance.initialize(apiClient);

  // ─── Bridge: WsClient → OfflineSyncService ────────────────────────
  // При восстановлении WS-соединения — помечаем онлайн и flush queue
  sl<WsClient>().connectionState.listen((wsState) {
    final offlineSync = sl<OfflineSyncService>();
    if (wsState == WsConnectionState.connected) {
      offlineSync.setOnline(true);
      // Gap-fill sync при reconnect
      offlineSync.syncAllChats(sl<ApiClient>(), sl<AppDatabase>());
    } else if (wsState == WsConnectionState.disconnected ||
               wsState == WsConnectionState.error ||
               wsState == WsConnectionState.failed) {
      offlineSync.setOnline(false);
    }
  });

  // ─── Bridge: P2pFileService → диалог приёма файла ──────────────────
  // Пир хочет отправить файл напрямую: спрашиваем пользователя.
  // Без UI (нет контекста) — отклоняем, отправитель уйдёт в fallback.
  sl<P2pFileService>().incomingRequests.listen((req) {
    final navigatorKey = AppRouter.router.configuration.navigatorKey;
    final context = navigatorKey.currentContext;
    if (context == null) {
      sl<P2pFileService>().declineIncoming(req.transferId);
      return;
    }
    showDialog<void>(
      context: context,
      barrierDismissible: false, // решение осознанное, мимо не тапнешь
      builder: (ctx) => AlertDialog(
        title: const Text('Прямая передача файла'),
        content: Text(
          '${req.senderName} хочет отправить напрямую файл '
          '«${req.fileName}» (${P2pFileService.formatSize(req.fileSize)}).\n\n'
          'Файл пойдёт напрямую между устройствами (зашифрован), '
          'сервер его не увидит.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              sl<P2pFileService>().declineIncoming(req.transferId);
            },
            child: const Text('Отклонить'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              sl<P2pFileService>().acceptIncoming(req.transferId);
            },
            child: const Text('Принять'),
          ),
        ],
      ),
    );
  });

  // ─── Bridge: P2pFileService → снекбар «файл получен» ───────────────
  sl<P2pFileService>().completedTransfers.listen((file) {
    final navigatorKey = AppRouter.router.configuration.navigatorKey;
    final context = navigatorKey.currentContext;
    if (context == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Файл «${file.fileName}» (${P2pFileService.formatSize(file.fileSize)}) '
          'получен напрямую',
        ),
        duration: const Duration(seconds: 4),
      ),
    );
  });

  // ─── Bridge: WsClient → Incoming / Outgoing Call ──────────────────
  // call.incoming — показываем экран входящего звонка; call.created —
  // исходящий: сервер вернул callId, открываем экран активного звонка.
  String? _lastOutgoingCallId;
  DateTime _lastOutgoingCallAt = DateTime.fromMillisecondsSinceEpoch(0);
  sl<WsClient>().messages.listen((event) {
    if (event.type == 'call.incoming') {
      final callId = event.data['callId'] as String? ?? '';
      final callerId = event.data['callerId'] as String? ?? '';
      final callType = event.data['type'] as String? ?? 'voice';
      final callerName =
          event.data['callerName'] as String? ?? 'Неизвестный';
      // Локальная история: входящий звонок фиксируется сразу —
      // вкладка «Звонки» не пустая даже без сервера.
      if (callId.isNotEmpty) {
        CallHistoryService.record(CallItem(
          id: callId,
          name: callerName,
          avatarUrl: event.data['callerAvatarUrl'] as String?,
          type: callType == 'video' ? 'video' : 'voice',
          direction: 'incoming',
          status: 'active',
          time: DateTime.now(),
        ));
      }
      // Navigate to incoming call screen via global navigator
      final navigatorKey = AppRouter.router.configuration.navigatorKey;
      final context = navigatorKey.currentContext;
      if (context != null) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => IncomingCallScreen(
              callId: callId,
              callerId: callerId,
              callerName: callerName,
              callerAvatarUrl: event.data['callerAvatarUrl'] as String?,
              isVideo: callType == 'video',
            ),
          ),
        );
      }
    } else if (event.type == 'call.created') {
      // Исходящий звонок принят сервером: открываем экран звонка
      // (isOutgoing: true → WebRTC-offer создаёт звонящий).
      final callId = event.data['callId'] as String? ?? '';
      if (callId.isEmpty) return;
      // Защита от двойного пуша (повторное событие того же звонка)
      final now = DateTime.now();
      if (_lastOutgoingCallId == callId &&
          now.difference(_lastOutgoingCallAt) < const Duration(seconds: 10)) {
        return;
      }
      _lastOutgoingCallId = callId;
      _lastOutgoingCallAt = now;

      // Локальная история: исходящий звонок фиксируется сразу.
      CallHistoryService.record(CallItem(
        id: callId,
        name: event.data['targetName'] as String? ?? 'Собеседник',
        avatarUrl: event.data['targetAvatarUrl'] as String?,
        type: (event.data['type'] as String? ?? 'voice') == 'video'
            ? 'video'
            : 'voice',
        direction: 'outgoing',
        status: 'active',
        time: DateTime.now(),
      ));

      AppRouter.router.push('/call/$callId', extra: {
        'recipientName':
            event.data['targetName'] as String? ?? 'Собеседник',
        'recipientAvatarUrl':
            event.data['targetAvatarUrl'] as String? ?? '',
        'isVideo': (event.data['type'] as String? ?? 'voice') == 'video',
        'isOutgoing': true,
      });
    }
  });

  // ─── BLoCs ────────────────────────────────────────────────────────
  // Все BLoC-и работают через CharoRepository — замена сервера
  // требует только новой реализации CharoRepository

  // Интернет-сообщения (Nostr): глобальный слушатель. ChatDetailBloc
  // слушает поток только пока открыт экран чата, ChatListBloc — factory
  // и создаётся позже бэклога; без этого слушателя входящие из
  // интернета терялись, пока пользователь не откроет чат.
  NostrService.instance.messages.listen((msg) async {
    try {
      final db = sl<AppDatabase>();
      await AutonomousService.saveMessage(db,
          chatId: 'nostr:${msg.fromNpub}',
          senderId: msg.fromNpub,
          type: 'text',
          content: msg.text,
          // Входящее от адресата: он подписан и забрал с релеев
          // бэклог — наши исходящие в этом чате доставлены.
          markPeerDelivered: true);
      logger.i('Nostr: входящее от ${msg.fromNpub.substring(0, 10)}…');
    } catch (e) {
      logger.e('Nostr incoming (global): $e');
    }
  });

  // «Прочитано» (read receipt): собеседник открыл наш чат — мои
  // исходящие в переписке с ним помечаются read («зелёные галочки»).
  NostrService.instance.readReceipts.listen((npub) async {
    try {
      // Помечаем только СВОИ исходящие (senderId = 'me' — так их
      // пишет saveMessage): сообщения адресата не трогаем.
      await sl<AppDatabase>().markOutgoingRead('nostr:$npub', senderId: 'me');
      logger.i('Nostr: прочитано собеседником ${npub.substring(0, 10)}…');
    } catch (e) {
      logger.e('Nostr read receipt: $e');
    }
  });

  sl.registerFactory(() => AuthBloc(
        repository: sl(),
        secureStorage: sl(),
        wsClient: sl(),
      ));
  sl.registerFactory(() => ChatListBloc(
        repository: sl(),
        wsClient: sl(),
        localDb: sl(),
      ));
  sl.registerFactory(() => ChatDetailBloc(
        repository: sl(),
        wsClient: sl(),
        localDb: sl(),
      ));
  sl.registerFactory(() => ContactsBloc(repository: sl(), localDb: sl()));
  sl.registerFactory(() => CallsBloc(repository: sl(), wsClient: sl()));
  sl.registerFactory(() => StoriesBloc(repository: sl()));
  sl.registerFactory(() => ProfileBloc(repository: sl(), wsClient: sl()));
  sl.registerFactory(() => SettingsBloc(repository: sl()));
  sl.registerFactory(() => AiAssistantBloc(repository: sl()));
}

class AppCharoApp extends StatelessWidget {
  const AppCharoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => sl<AuthBloc>()..add(AuthCheckRequested())),
        BlocProvider(create: (_) => sl<SettingsBloc>()..add(SettingsLoadRequested())),
      ],
        child: BlocBuilder<SettingsBloc, SettingsState>(
          builder: (context, settingsState) {
            // Акцент применяется ко всем темам; AMOLED — полностью чёрная
            final accent = AppTheme.accentFromKey(settingsState.themeAccent);
            final isAmoled = settingsState.themeMode == 'amoled';
            return MaterialApp.router(
              title: 'ЧАРО',
              debugShowCheckedModeBanner: false,

              // Тема
              theme: isAmoled ? AppTheme.amoled(accent) : AppTheme.light(accent),
              darkTheme: isAmoled ? AppTheme.amoled(accent) : AppTheme.dark(accent),
              themeMode: _resolveThemeMode(settingsState.themeMode),

              // Локализация
              locale: _resolveLocale(settingsState.language),
              supportedLocales: AppConstants.supportedLocales,
              localizationsDelegates: [
                ...AppConstants.localizationDelegates,
                CharoLocalizations.delegate,
              ],

              // Навигация
              routerConfig: AppRouter.router,

              // Производительность
              builder: (context, child) {
                return MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(
                      settingsState.textScale,
                    ),
                  ),
                  child: child ?? const SizedBox.shrink(),
                );
              },
            );
          },
        ),
    );
  }

  ThemeMode _resolveThemeMode(String mode) {
    switch (mode) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      case 'amoled':
        return ThemeMode.dark; // AMOLED обрабатывается в AppTheme
      case 'system':
      default:
        return ThemeMode.system;
    }
  }

  Locale _resolveLocale(String language) {
    if (language == 'system') {
      return WidgetsBinding.instance.platformDispatcher.locale;
    }
    // Язык мог быть удалён из поддерживаемых — fallback на русский
    if (!AppConstants.supportedLanguages.containsKey(language)) {
      return const Locale('ru');
    }
    return Locale(language);
  }
}
