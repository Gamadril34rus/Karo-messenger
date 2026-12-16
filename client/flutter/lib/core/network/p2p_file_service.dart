// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../services/webrtc_config.dart';
import '../storage/local_db.dart';
import '../utils/logger.dart';
import 'api_client.dart';
import 'network_quality_monitor.dart';
import 'ws_client.dart';

/// P2pFileService — прямая передача файлов между устройствами (как в ICQ).
///
/// Байты файла идут напрямую между двумя устройствами через WebRTC
/// DataChannel (DTLS — сквозное шифрование, сервер ключей не видит).
/// Сервер используется ТОЛЬКО как сигнальный канал: offer/answer/reject/cancel
/// через WS `p2p.signal` или, когда WSS рвётся DPI/TSPU, через обычный
/// HTTPS POST /api/v1/sync/p2p-signal. Сами байты сервер не хранит и
/// не пересылает.
///
/// Протокол поверх DataChannel:
///   - текстовые JSON-сообщения: meta / ack / done / ok / err (управление)
///   - бинарные сообщения: сырые чанки файла по 16 КБ; порядок гарантирует
///     ordered-канал, целостность — SCTP (CRC32c + ретрансмиссии)
///
/// Надёжность (важно на медленных сетях):
///   - ICE без trickle: серверный сигнальный enum не предусматривает relay
///     ICE-кандидатов, поэтому ждём конца сбора кандидатов (или таймаут
///     5 с — STUN может быть заблокирован) и шлём полный SDP одним куском
///   - окно ~1 МБ неподтверждённых данных: получатель шлёт ack каждые
///     32 чанка, отправитель приостанавливается, пока не придёт ack
///   - финальное подтверждение: done → ok; только после ok передача
///     считается завершённой
///
/// Fallback: если P2P не удался (пир оффлайн, UDP заблокирован оператором,
/// сеть Edge/2G) — вызывающий код отправляет файл через серверный
/// FileUploadService как раньше. Единственное исключение: явный отказ
/// получателя (reject) — тогда fallback НЕ выполняется, уважаем выбор.
class P2pFileService {
  static P2pFileService? instance;

  static const String _channelLabel = 'charo-file';
  static const String _channelProtocol = 'charo-file-v1';

  /// Размер чанка. 16 КБ — безопасно для SCTP на всех платформах,
  /// включая старый Android и веб.
  static const int chunkSize = 16 * 1024;

  /// Получатель шлёт ack каждые N чанков (512 КБ).
  static const int _ackEveryChunks = 32;

  /// Отправитель не пускает в полёт больше N чанков подряд без паузы
  /// на ожидание ack (окно ~1 МБ).
  static const int _windowChunks = 64;

  /// Сколько ждать answer — получатель должен успеть нажать «Принять».
  static const Duration _answerTimeout = Duration(seconds: 60);

  /// Сколько ждать открытия DataChannel после answer.
  static const Duration _connectTimeout = Duration(seconds: 45);

  /// Сколько ждать очередного ack (медленная сеть у пира).
  static const Duration _ackTimeout = Duration(seconds: 60);

  /// Сколько показывать диалог приёма у получателя до авто-отклонения.
  static const Duration _offerExpiry = Duration(seconds: 55);

  /// Таймаут ожидания конца сбора ICE-кандидатов (non-trickle).
  static const Duration _iceGatherTimeout = Duration(seconds: 5);

  /// Общий потолок входящей передачи (защита от «висящих» сессий,
  /// если answer потерялся и канал никогда не открылся).
  static const Duration _incomingIdleTimeout = Duration(minutes: 10);

  final WsClient _wsClient;
  final ApiClient _apiClient;
  final AppDatabase? _localDb;
  final _uuid = const Uuid();

  /// Исходящие передачи (мы — отправитель).
  final _outgoing = <String, _OutgoingSession>{};

  /// Входящие активные передачи (мы — получатель, приняли оффер).
  final _incoming = <String, _IncomingSession>{};

  /// Входящие офферы, ждущие подтверждения пользователя.
  final _pendingOffers = <String, _PendingOffer>{};

  /// transferId → локальный путь принятого файла (переживает рестарт).
  final _localFiles = <String, String>{};

  final _requestsController = StreamController<P2pIncomingRequest>.broadcast();
  final _progressController = StreamController<P2pProgress>.broadcast();
  final _completedController = StreamController<P2pIncomingFile>.broadcast();

  StreamSubscription<WsEvent>? _wsSub;

  P2pFileService({
    required WsClient wsClient,
    required ApiClient apiClient,
    AppDatabase? localDb,
  })  : _wsClient = wsClient,
        _apiClient = apiClient,
        _localDb = localDb {
    instance = this;
  }

  // ─── Потоки для UI ─────────────────────────────────────────────

  /// Человекочитаемый размер файла (для диалогов и прогресса).
  static String formatSize(int bytes) => _fmtSize(bytes);

  /// Входящий оффер — показать диалог «Принять / Отклонить».
  Stream<P2pIncomingRequest> get incomingRequests => _requestsController.stream;

  /// Прогресс передач в обе стороны.
  Stream<P2pProgress> get progressEvents => _progressController.stream;

  /// Файл полностью принят напрямую.
  Stream<P2pIncomingFile> get completedTransfers => _completedController.stream;

  /// Инициализация: подписка на сигналы + восстановление реестра файлов.
  Future<void> initialize() async {
    _wsSub = _wsClient.messages.listen(
      _onWsEvent,
      onError: (Object e) => logger.w('P2P: ошибка потока WS: $e'),
    );
    await _loadRegistry();
    logger.i('P2P: сервис готов (в реестре ${_localFiles.length} файлов)');
  }

  // ─── Отправка (инициатор) ──────────────────────────────────────

  /// Отправить файл напрямую получателю.
  ///
  /// При неудаче вызывающий код решает, делать ли серверный fallback:
  /// [P2pFailReason.rejected] — получатель явно отказал, fallback не нужен;
  /// [P2pFailReason.io] — файл не читается, fallback не имеет смысла;
  /// остальные причины — fallback уместен.
  Future<P2pSendResult> sendFile({
    required String filePath,
    required String chatId,
    required String recipientId,
    String? mimeType,
    void Function(P2pProgress progress)? onProgress,
  }) async {
    // На Edge/2G или без сети WebRTC невозможен — сразу отдаём fallback,
    // не тратим минуту ожиданий.
    final link = NetworkQualityMonitor.instance.linkClass.value;
    if (link == LinkClass.offline || link == LinkClass.edge) {
      return const P2pSendResult(
        ok: false,
        reason: P2pFailReason.network,
        transferId: '',
        fileName: '',
        fileSize: 0,
      );
    }

    final file = File(filePath);
    if (!await file.exists()) {
      return const P2pSendResult(
        ok: false,
        reason: P2pFailReason.io,
        transferId: '',
        fileName: '',
        fileSize: 0,
      );
    }
    final fileSize = await file.length();
    final fileName = filePath.split(Platform.pathSeparator).last;

    final transferId = _uuid.v4();
    final session = _OutgoingSession(
      transferId: transferId,
      chatId: chatId,
      recipientId: recipientId,
      fileName: fileName,
      fileSize: fileSize,
      mimeType: mimeType,
      onProgress: onProgress,
    );
    _outgoing[transferId] = session;

    logger.i(
      'P2P → отправка "$fileName" (${_fmtSize(fileSize)}), '
      'transferId=$transferId',
    );

    try {
      await _runOutgoing(session, file);
      logger.i('P2P → файл "$fileName" доставлен напрямую');

      // Регистрируем исходный файл и у отправителя: после рестарта
      // chat_bloc резолвит transfer_id → локальный путь, и отправитель
      // видит своё медиа (и может его транскрибировать/переслушать).
      _localFiles[transferId] = filePath;
      _persistRegistry();

      return P2pSendResult(
        ok: true,
        transferId: transferId,
        fileName: fileName,
        fileSize: fileSize,
      );
    } on P2pAbort catch (e) {
      logger.w(
        'P2P → передача $transferId прервана: '
        '${session.failReason ?? e.reason ?? P2pFailReason.channel}',
      );
      return P2pSendResult(
        ok: false,
        reason: session.failReason ?? e.reason ?? P2pFailReason.channel,
        transferId: transferId,
        fileName: fileName,
        fileSize: fileSize,
      );
    } catch (e) {
      logger.e('P2P → ошибка передачи $transferId: $e');
      return P2pSendResult(
        ok: false,
        reason: P2pFailReason.channel,
        transferId: transferId,
        fileName: fileName,
        fileSize: fileSize,
      );
    } finally {
      await _teardownOutgoing(transferId);
    }
  }

  /// Отменить исходящую передачу (пользователь нажал «Отмена»).
  Future<void> cancelOutgoing(String transferId) async {
    final session = _outgoing[transferId];
    if (session == null) return;
    session.failReason = P2pFailReason.cancelled;
    try {
      await _sendSignal(session.recipientId, transferId, 'cancel');
    } catch (_) {}
    session.abort();
  }

  Future<void> _runOutgoing(_OutgoingSession session, File file) async {
    // 1. PeerConnection + DataChannel (канал создаётся ДО offer —
    //    иначе он не попадёт в SDP)
    final pc = await createPeerConnection(
      WebRTCConfig.peerConnectionConfiguration,
    );
    session.pc = pc;

    pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        session.abort();
      }
    };

    final dcInit = RTCDataChannelInit()
      ..ordered = true
      ..protocol = _channelProtocol;
    final dc = await pc.createDataChannel(_channelLabel, dcInit);
    session.dc = dc;

    dc.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
        if (!session.channelOpened.isCompleted) session.channelOpened.complete();
      } else if (state == RTCDataChannelState.RTCDataChannelClosed) {
        session.abort();
      }
    };
    dc.onMessage = (msg) => _onOutgoingChannelMessage(session, msg);

    // 2. Offer + non-trickle ICE: собираем кандидатов, шлём полный SDP
    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    await _waitForIceGathering(pc);
    final fullOffer = await pc.getLocalDescription();

    session.emitProgress(P2pPhase.waitingAccept);

    await _sendSignal(
      session.recipientId,
      session.transferId,
      'offer',
      payload: {
        'sdp': fullOffer?.sdp,
        'type': fullOffer?.type ?? 'offer',
        'chatId': session.chatId,
        'file': {
          'name': session.fileName,
          'size': session.fileSize,
          'mime': session.mimeType,
        },
      },
    );

    // 3. Ждём answer (или reject / timeout)
    final answer = await session.answer.future.timeout(
      _answerTimeout,
      onTimeout: () => throw const P2pAbort(P2pFailReason.timeout),
    );
    if (answer.rejected) {
      session.failReason = P2pFailReason.rejected;
      throw const P2pAbort(P2pFailReason.rejected);
    }

    // 4. Answer → соединение устанавливается, ждём открытия канала
    session.emitProgress(P2pPhase.connecting);
    await pc.setRemoteDescription(RTCSessionDescription(answer.sdp, 'answer'));
    await session.channelOpened.future.timeout(
      _connectTimeout,
      onTimeout: () => throw const P2pAbort(P2pFailReason.timeout),
    );

    // 5. meta → чанки с окном → done → ждём ok
    session.emitProgress(P2pPhase.transferring);
    await dc.send(
      RTCDataChannelMessage(
        jsonEncode({
          'v': 1,
          't': 'meta',
          'name': session.fileName,
          'size': session.fileSize,
          'mime': session.mimeType,
        }),
      ),
    );

    final raf = await file.open(mode: FileMode.read);
    session.raf = raf;
    try {
      var chunksInFlight = 0;
      while (true) {
        final chunk = await raf.read(chunkSize);
        if (chunk.isEmpty) break;

        if (chunksInFlight >= _windowChunks) {
          await session.ackReady.future.timeout(
            _ackTimeout,
            onTimeout: () => throw const P2pAbort(P2pFailReason.timeout),
          );
          session.resetAck();
          chunksInFlight = 0;
        }

        await dc.send(RTCDataChannelMessage.fromBinary(chunk));
        chunksInFlight++;
        session.bytesSent += chunk.length;
        session.emitProgress(P2pPhase.transferring);
      }

      await dc.send(RTCDataChannelMessage(jsonEncode({'v': 1, 't': 'done'})));
      session.emitProgress(P2pPhase.finishing);

      // 6. Финальное подтверждение получателя
      await session.doneOk.future.timeout(
        _ackTimeout,
        onTimeout: () => throw const P2pAbort(P2pFailReason.timeout),
      );
    } finally {
      try {
        await raf.close();
      } catch (_) {}
    }
  }

  void _onOutgoingChannelMessage(
    _OutgoingSession session,
    RTCDataChannelMessage msg,
  ) {
    if (msg.isBinary) return; // отправителю бинарные данные не приходят
    try {
      final json = jsonDecode(msg.text) as Map<String, dynamic>;
      switch (json['t'] as String?) {
        case 'ack':
          if (!session.ackReady.isCompleted) session.ackReady.complete();
          break;
        case 'ok':
          if (!session.doneOk.isCompleted) session.doneOk.complete();
          break;
        case 'err':
          session.abort();
          break;
      }
    } catch (e) {
      logger.w('P2P → некорректное управляющее сообщение: $e');
    }
  }

  // ─── Приём (получатель) ────────────────────────────────────────

  /// Получатель принял передачу — устанавливаем WebRTC-соединение.
  Future<void> acceptIncoming(String transferId) async {
    final pending = _pendingOffers.remove(transferId);
    if (pending == null) return;
    pending.expiryTimer?.cancel();

    final session = _IncomingSession(
      transferId: transferId,
      chatId: pending.chatId,
      fromUserId: pending.fromUserId,
      fileName: pending.fileName,
      fileSize: pending.fileSize,
      mimeType: pending.mimeType,
    );
    _incoming[transferId] = session;

    // Потолок: если канал так и не открылся (answer потерялся) —
    // не держим сессию вечно.
    session.idleTimer = Timer(_incomingIdleTimeout, () {
      if (!session.doneReceived.isCompleted) {
        logger.w('P2P ← входящая передача $transferId зависла — закрываем');
        session.abort();
        _teardownIncoming(transferId);
      }
    });

    try {
      final pc = await createPeerConnection(
        WebRTCConfig.peerConnectionConfiguration,
      );
      session.pc = pc;

      pc.onConnectionState = (state) {
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state ==
                RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          session.abort();
          _teardownIncoming(transferId);
        }
      };

      pc.onDataChannel = (channel) {
        session.dc = channel;
        channel.onDataChannelState = (state) {
          if (state == RTCDataChannelState.RTCDataChannelClosed) {
            session.abort();
            _teardownIncoming(transferId);
          }
        };
        channel.onMessage = (msg) => _onIncomingChannelMessage(session, msg);
      };

      session.emitProgress(P2pPhase.connecting);

      // Non-trickle ICE: полный SDP с кандидатами — в answer
      await pc.setRemoteDescription(
        RTCSessionDescription(pending.offerSdp, 'offer'),
      );
      final answer = await pc.createAnswer();
      await pc.setLocalDescription(answer);
      await _waitForIceGathering(pc);
      final fullAnswer = await pc.getLocalDescription();

      await _sendSignal(
        pending.fromUserId,
        transferId,
        'answer',
        payload: {
          'sdp': fullAnswer?.sdp,
          'type': fullAnswer?.type ?? 'answer',
        },
      );
    } catch (e) {
      logger.e('P2P ← не удалось принять передачу $transferId: $e');
      session.abort();
      _teardownIncoming(transferId);
    }
  }

  /// Получатель отклонил передачу (кнопкой или по таймауту диалога).
  Future<void> declineIncoming(String transferId) async {
    final pending = _pendingOffers.remove(transferId);
    if (pending == null) return;
    pending.expiryTimer?.cancel();
    try {
      await _sendSignal(pending.fromUserId, transferId, 'reject');
    } catch (_) {}
    logger.i('P2P ← передача $transferId отклонена');
  }

  Future<void> _onIncomingChannelMessage(
    _IncomingSession session,
    RTCDataChannelMessage msg,
  ) async {
    try {
      if (msg.isBinary) {
        await session.writeChunk(msg.binary);
        if (session.chunksReceived % _ackEveryChunks == 0) {
          await session.dc?.send(
            RTCDataChannelMessage(
              jsonEncode({
                'v': 1,
                't': 'ack',
                'i': session.chunksReceived - 1,
                'r': session.bytesReceived,
              }),
            ),
          );
        }
        session.emitProgress(P2pPhase.transferring);
        return;
      }

      final json = jsonDecode(msg.text) as Map<String, dynamic>;
      switch (json['t'] as String?) {
        case 'meta':
          await session.openTarget();
          break;
        case 'done':
          final localPath = await session.finishFile();
          await session.dc?.send(
            RTCDataChannelMessage(jsonEncode({'v': 1, 't': 'ok'})),
          );
          if (!session.doneReceived.isCompleted) {
            session.doneReceived.complete();
          }
          session.idleTimer?.cancel();
          _localFiles[session.transferId] = localPath;
          _persistRegistry();
          _completedController.add(
            P2pIncomingFile(
              transferId: session.transferId,
              chatId: session.chatId,
              fromUserId: session.fromUserId,
              fileName: session.fileName,
              fileSize: session.bytesReceived,
              localPath: localPath,
            ),
          );
          logger.i(
            'P2P ← файл "${session.fileName}" '
            '(${_fmtSize(session.bytesReceived)}) принят напрямую',
          );
          _teardownIncoming(session.transferId);
          break;
        case 'err':
          session.abort();
          _teardownIncoming(session.transferId);
          break;
      }
    } catch (e) {
      logger.e('P2P ← ошибка приёма ${session.transferId}: $e');
      try {
        await session.dc?.send(
          RTCDataChannelMessage(jsonEncode({'v': 1, 't': 'err', 'm': '$e'})),
        );
      } catch (_) {}
      session.abort();
      _teardownIncoming(session.transferId);
    }
  }

  // ─── Локальный файл по transferId (для рендера в чате) ─────────

  /// Путь к принятому P2P-файлу на этом устройстве (или null).
  String? localPathForTransfer(String transferId) => _localFiles[transferId];

  // ─── Сигналинг ─────────────────────────────────────────────────

  /// Маршрут сигнала: WSS, если жив; иначе обычный HTTPS POST —
  /// проходит даже когда DPI рвёт WebSocket-соединение.
  Future<void> _sendSignal(
    String targetUserId,
    String transferId,
    String signal, {
    Map<String, dynamic>? payload,
  }) async {
    final data = <String, dynamic>{
      'targetUserId': targetUserId,
      'transferId': transferId,
      'signal': signal,
      if (payload != null) 'payload': payload,
    };

    if (_wsClient.activeTransport == WsTransport.websocket &&
        _wsClient.isConnected) {
      _wsClient.send('p2p.signal', data);
      return;
    }

    await _apiClient.post('/api/v1/sync/p2p-signal', data: data);
  }

  void _onWsEvent(WsEvent event) {
    if (event.type != 'p2p.signal') return;
    final data = event.data;
    final transferId = data['transferId'] as String?;
    final signal = data['signal'] as String?;
    final from = data['from'] as String? ?? '';
    final payload = data['payload'] as Map<String, dynamic>?;

    if (transferId == null || signal == null) return;

    switch (signal) {
      case 'offer':
        _onIncomingOffer(transferId, from, payload);
        break;
      case 'answer':
        final session = _outgoing[transferId];
        if (session != null &&
            !session.answer.isCompleted &&
            payload != null) {
          session.answer.complete(
            _AnswerSignal(sdp: payload['sdp'] as String? ?? '', rejected: false),
          );
        }
        break;
      case 'reject':
        final session = _outgoing[transferId];
        if (session != null && !session.answer.isCompleted) {
          session.answer.complete(
            const _AnswerSignal(sdp: '', rejected: true),
          );
        }
        break;
      case 'cancel':
        // Отправитель передумал — чистим всё, что успели создать
        _pendingOffers.remove(transferId)?.expiryTimer?.cancel();
        final incoming = _incoming.remove(transferId);
        if (incoming != null) {
          incoming.abort();
        }
        logger.i('P2P ← отправитель отменил передачу $transferId');
        break;
    }
  }

  Future<void> _onIncomingOffer(
    String transferId,
    String fromUserId,
    Map<String, dynamic>? payload,
  ) async {
    if (_pendingOffers.containsKey(transferId) ||
        _incoming.containsKey(transferId) ||
        _localFiles.containsKey(transferId)) {
      return; // дубликат сигнала — уже обрабатываем/обработали
    }

    final sdp = payload?['sdp'] as String?;
    final fileInfo = payload?['file'] as Map<String, dynamic>?;
    if (sdp == null || fileInfo == null) {
      logger.w('P2P ← некорректный offer для $transferId');
      return;
    }

    final chatId = payload?['chatId'] as String? ?? '';
    final fileName = fileInfo['name'] as String? ?? 'file';
    final fileSize = (fileInfo['size'] as num?)?.toInt() ?? 0;

    final pending = _PendingOffer(
      transferId: transferId,
      fromUserId: fromUserId,
      chatId: chatId,
      offerSdp: sdp,
      fileName: fileName,
      fileSize: fileSize,
      mimeType: fileInfo['mime'] as String?,
      senderName: await _resolveSenderName(chatId),
    );
    _pendingOffers[transferId] = pending;

    // Пользователь не отреагировал — отклоняем, чтобы отправитель
    // быстрее ушёл в серверный fallback
    pending.expiryTimer = Timer(_offerExpiry, () {
      if (_pendingOffers.remove(transferId) != null) {
        logger.i('P2P ← оффер $transferId истёк без ответа — отклоняем');
        declineIncoming(transferId);
      }
    });

    logger.i(
      'P2P ← входящий файл "$fileName" (${_fmtSize(fileSize)}) от $fromUserId',
    );
    _requestsController.add(
      P2pIncomingRequest(
        transferId: transferId,
        fromUserId: fromUserId,
        chatId: chatId,
        senderName: pending.senderName,
        fileName: fileName,
        fileSize: fileSize,
        mimeType: pending.mimeType,
      ),
    );
  }

  /// Имя отправителя = название чата из локального кэша (у получателя
  /// личный чат почти всегда озаглавлен именем собеседника).
  Future<String> _resolveSenderName(String chatId) async {
    if (chatId.isEmpty || _localDb == null) return 'Пользователь';
    try {
      final chats = await _localDb!.getAllChats();
      final chat = chats.where((c) => c.id == chatId).firstOrNull;
      final title = chat?.title;
      if (title != null && title.isNotEmpty) return title;
    } catch (_) {}
    return 'Пользователь';
  }

  // ─── ICE (non-trickle) ─────────────────────────────────────────

  /// Ждём конца сбора ICE-кандидатов. Таймаут обязателен: если STUN
  /// заблокирован (DPI/ЧС), gathering может не завершиться никогда —
  /// тогда шлём что есть (host-кандидаты для LAN обычно уже собраны).
  Future<void> _waitForIceGathering(RTCPeerConnection pc) async {
    final completer = Completer<void>();
    Timer? timer;
    pc.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !completer.isCompleted) {
        timer?.cancel();
        completer.complete();
      }
    };
    timer = Timer(_iceGatherTimeout, () {
      if (!completer.isCompleted) completer.complete();
    });
    try {
      await completer.future;
    } finally {
      timer.cancel();
    }
  }

  // ─── Реестр локальных файлов ───────────────────────────────────

  Future<Directory> _p2pDir() async {
    final dir = await getApplicationDocumentsDirectory();
    final p2pDir = Directory('${dir.path}/p2p');
    if (!await p2pDir.exists()) {
      await p2pDir.create(recursive: true);
    }
    return p2pDir;
  }

  Future<void> _loadRegistry() async {
    try {
      final dir = await _p2pDir();
      final file = File('${dir.path}/registry.json');
      if (!await file.exists()) return;
      final map = jsonDecode(await file.readAsString());
      if (map is Map<String, dynamic>) {
        // Выкидываем записи, чьи файлы пользователь уже удалил
        map.forEach((id, relPath) {
          if (relPath is String && File(relPath).existsSync()) {
            _localFiles[id] = relPath;
          }
        });
      }
    } catch (e) {
      logger.w('P2P: не удалось прочитать реестр файлов: $e');
    }
  }

  Future<void> _persistRegistry() async {
    try {
      final dir = await _p2pDir();
      final file = File('${dir.path}/registry.json');
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(_localFiles),
        flush: true,
      );
    } catch (e) {
      logger.w('P2P: не удалось сохранить реестр: $e');
    }
  }

  // ─── Очистка ───────────────────────────────────────────────────

  Future<void> _teardownOutgoing(String transferId) async {
    final session = _outgoing.remove(transferId);
    if (session == null) return;
    try {
      await session.dc?.close();
    } catch (_) {}
    try {
      await session.pc?.close();
    } catch (_) {}
    try {
      await session.raf?.close();
    } catch (_) {}
  }

  Future<void> _teardownIncoming(String transferId) async {
    final session = _incoming.remove(transferId);
    if (session == null) return;
    session.idleTimer?.cancel();
    try {
      await session.dc?.close();
    } catch (_) {}
    try {
      await session.pc?.close();
    } catch (_) {}
    try {
      await session.raf?.close();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _wsSub?.cancel();
    for (final id in _outgoing.keys.toList()) {
      await _teardownOutgoing(id);
    }
    for (final id in _incoming.keys.toList()) {
      await _teardownIncoming(id);
    }
    for (final pending in _pendingOffers.values) {
      pending.expiryTimer?.cancel();
    }
    _pendingOffers.clear();
    await _requestsController.close();
    await _progressController.close();
    await _completedController.close();
    if (identical(instance, this)) instance = null;
  }
}

// ─── Внутренние сессии ─────────────────────────────────────────────

/// Внутреннее исключение — обрыв передачи (reason поясняет причину).
class P2pAbort {
  final P2pFailReason? reason;
  const P2pAbort([this.reason]);
}

class _AnswerSignal {
  final String sdp;
  final bool rejected;
  const _AnswerSignal({required this.sdp, required this.rejected});
}

class _PendingOffer {
  final String transferId;
  final String fromUserId;
  final String chatId;
  final String offerSdp;
  final String fileName;
  final int fileSize;
  final String? mimeType;
  final String senderName;
  Timer? expiryTimer;

  _PendingOffer({
    required this.transferId,
    required this.fromUserId,
    required this.chatId,
    required this.offerSdp,
    required this.fileName,
    required this.fileSize,
    required this.mimeType,
    required this.senderName,
  });
}

class _OutgoingSession {
  final String transferId;
  final String chatId;
  final String recipientId;
  final String fileName;
  final int fileSize;
  final String? mimeType;
  final void Function(P2pProgress progress)? onProgress;

  RTCPeerConnection? pc;
  RTCDataChannel? dc;
  RandomAccessFile? raf;

  final answer = Completer<_AnswerSignal>();
  final channelOpened = Completer<void>();
  final doneOk = Completer<void>();
  Completer<void> ackReady = Completer<void>();

  int bytesSent = 0;
  P2pFailReason? failReason;

  _OutgoingSession({
    required this.transferId,
    required this.chatId,
    required this.recipientId,
    required this.fileName,
    required this.fileSize,
    required this.mimeType,
    this.onProgress,
  });

  /// Готовим следующий awaiter для ack (предыдущий «съеден»).
  void resetAck() {
    if (ackReady.isCompleted) ackReady = Completer<void>();
  }

  void emitProgress(P2pPhase phase) {
    final progress = P2pProgress(
      transferId: transferId,
      chatId: chatId,
      fileName: fileName,
      fileSize: fileSize,
      bytesTransferred: bytesSent,
      incoming: false,
      phase: phase,
    );
    onProgress?.call(progress);
    P2pFileService.instance?._progressController.add(progress);
  }

  void abort() {
    failReason ??= P2pFailReason.channel;
    if (!answer.isCompleted) {
      answer.completeError(const P2pAbort());
    }
    if (!channelOpened.isCompleted) {
      channelOpened.completeError(const P2pAbort());
    }
    if (!ackReady.isCompleted) {
      ackReady.completeError(const P2pAbort());
    }
    if (!doneOk.isCompleted) {
      doneOk.completeError(const P2pAbort());
    }
  }
}

class _IncomingSession {
  final String transferId;
  final String chatId;
  final String fromUserId;
  final String fileName;
  final int fileSize;
  final String? mimeType;

  RTCPeerConnection? pc;
  RTCDataChannel? dc;
  RandomAccessFile? raf;
  Timer? idleTimer;

  late String partPath;
  late String targetPath;

  /// Флаг «успешно докачали» (не future-контракт, просто состояние).
  final doneReceived = Completer<void>();

  int chunksReceived = 0;
  int bytesReceived = 0;

  _IncomingSession({
    required this.transferId,
    required this.chatId,
    required this.fromUserId,
    required this.fileName,
    required this.fileSize,
    required this.mimeType,
  });

  /// Открываем временный файл под поток чанков.
  Future<void> openTarget() async {
    final dir = await _p2pDirStatic();
    final safeName = fileName.replaceAll(RegExp(r'[/\\]'), '_');
    partPath = '${dir.path}/$transferId.part';
    targetPath = '${dir.path}/${transferId}_$safeName';
    raf = await File(partPath).open(mode: FileMode.write);
  }

  Future<void> writeChunk(Uint8List chunk) async {
    await raf!.writeFrom(chunk);
    chunksReceived++;
    bytesReceived += chunk.length;
  }

  /// Финализируем: flush, close, rename .part → итоговое имя.
  /// Возвращает путь к готовому файлу.
  Future<String> finishFile() async {
    await raf!.flush();
    await raf!.close();
    raf = null;
    final partFile = File(partPath);
    if (await partFile.exists()) {
      await partFile.rename(targetPath);
    }
    return targetPath;
  }

  void abort() {
    idleTimer?.cancel();
    if (!doneReceived.isCompleted) doneReceived.complete();
    try {
      raf?.close();
    } catch (_) {}
    raf = null;
    try {
      pc?.close();
    } catch (_) {}
    deletePartial();
  }

  void deletePartial() {
    try {
      final partFile = File(partPath);
      if (partFile.existsSync()) partFile.deleteSync();
    } catch (_) {}
  }

  void emitProgress(P2pPhase phase) {
    P2pFileService.instance?._progressController.add(
      P2pProgress(
        transferId: transferId,
        chatId: chatId,
        fileName: fileName,
        fileSize: fileSize,
        bytesTransferred: bytesReceived,
        incoming: true,
        phase: phase,
      ),
    );
  }
}

Future<Directory> _p2pDirStatic() async {
  final dir = await getApplicationDocumentsDirectory();
  final p2pDir = Directory('${dir.path}/p2p');
  if (!await p2pDir.exists()) {
    await p2pDir.create(recursive: true);
  }
  return p2pDir;
}

// ─── Публичные модели ──────────────────────────────────────────────

/// Фаза прямой передачи.
enum P2pPhase {
  waitingAccept('Ожидание подтверждения'),
  connecting('Соединение'),
  transferring('Передача'),
  finishing('Завершение');

  final String label;
  const P2pPhase(this.label);
}

/// Прогресс прямой передачи.
class P2pProgress {
  final String transferId;
  final String? chatId;
  final String fileName;
  final int fileSize;
  final int bytesTransferred;
  final bool incoming;
  final P2pPhase phase;

  const P2pProgress({
    required this.transferId,
    required this.chatId,
    required this.fileName,
    required this.fileSize,
    required this.bytesTransferred,
    required this.incoming,
    required this.phase,
  });

  double get fraction =>
      fileSize <= 0 ? 1.0 : (bytesTransferred / fileSize).clamp(0.0, 1.0);
}

/// Причина неудачи прямой отправки.
enum P2pFailReason {
  /// Получатель явно отклонил — серверный fallback НЕ делать.
  rejected,

  /// Пир не ответил / не в сети — fallback уместен.
  timeout,

  /// Наша сеть не подходит для P2P (Edge/2G/офлайн) — fallback уместен.
  network,

  /// Соединение оборвалось — fallback уместен.
  channel,

  /// Файл не читается — fallback не имеет смысла.
  io,

  /// Отправитель отменил сам.
  cancelled,
}

/// Результат прямой отправки.
class P2pSendResult {
  final bool ok;
  final P2pFailReason? reason;
  final String transferId;
  final String fileName;
  final int fileSize;

  const P2pSendResult({
    required this.ok,
    required this.transferId,
    required this.fileName,
    required this.fileSize,
    this.reason,
  });
}

/// Входящий запрос на прямую передачу (нужно подтверждение пользователя).
class P2pIncomingRequest {
  final String transferId;
  final String fromUserId;
  final String chatId;
  final String senderName;
  final String fileName;
  final int fileSize;
  final String? mimeType;

  const P2pIncomingRequest({
    required this.transferId,
    required this.fromUserId,
    required this.chatId,
    required this.senderName,
    required this.fileName,
    required this.fileSize,
    this.mimeType,
  });
}

/// Принятый напрямую файл.
class P2pIncomingFile {
  final String transferId;
  final String chatId;
  final String fromUserId;
  final String fileName;
  final int fileSize;
  final String localPath;

  const P2pIncomingFile({
    required this.transferId,
    required this.chatId,
    required this.fromUserId,
    required this.fileName,
    required this.fileSize,
    required this.localPath,
  });
}

String _fmtSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}
