// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../network/api_client.dart';
import '../utils/logger.dart';

/// ─── Transcription Service ───────────────────────────────────────
/// Распознавание голосовых сообщений в текст.
///
/// Отправляет аудио на серверный Whisper (POST /api/v1/ai/transcribe),
/// результат кэшируется по messageId и переживает рестарт — повторных
/// запросов за одним и тем же текстом не будет.
///
/// Работает и с файлами, принятыми напрямую (P2P-передача): локальный
/// путь отправляется так же, как и URL с сервера.

enum TranscriptionStatus { pending, completed, error }

class TranscriptionResult {
  final String text;
  final TranscriptionStatus status;
  final double confidence;

  const TranscriptionResult({
    required this.text,
    required this.status,
    this.confidence = 0,
  });

  bool get isUsable => status == TranscriptionStatus.completed && text.isNotEmpty;

  Map<String, dynamic> toJson() => {
        't': text,
        's': status.index,
        'c': confidence,
      };

  factory TranscriptionResult.fromJson(Map<String, dynamic> json) {
    final statusIndex = (json['s'] as num?)?.toInt() ?? 0;
    return TranscriptionResult(
      text: json['t'] as String? ?? '',
      status: TranscriptionStatus.values[statusIndex.clamp(0, 2)],
      confidence: (json['c'] as num?)?.toDouble() ?? 0,
    );
  }
}

class TranscriptionService {
  static TranscriptionService? _instance;
  static TranscriptionService get instance => _instance ??= TranscriptionService._();

  TranscriptionService._();

  static const _prefsKey = 'voice_transcripts';

  /// messageId → распознанный текст (в памяти + SharedPreferences).
  final _cache = <String, TranscriptionResult>{};

  /// Запросы в полёте: параллельные вызовы по одному сообщению
  /// не должны дублировать поход на сервер.
  final _inFlight = <String, Future<TranscriptionResult?>>{};

  final _updatesController = StreamController<String>.broadcast();

  /// Идентификаторы сообщений, для которых появился новый транскрипт
  /// (баблы слушают и перерисовываются).
  Stream<String> get updates => _updatesController.stream;

  TranscriptionResult? cached(String messageId) => _cache[messageId];

  /// Кэшированный текст или null — для мгновенного рендера без await.
  String? cachedText(String messageId) {
    final r = _cache[messageId];
    return r != null && r.isUsable ? r.text : null;
  }

  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        final map = jsonDecode(raw);
        if (map is Map<String, dynamic>) {
          map.forEach((id, value) {
            if (value is Map<String, dynamic>) {
              _cache[id] = TranscriptionResult.fromJson(value);
            }
          });
        }
      }
      logger.i('Transcription: загружено ${_cache.length} транскриптов');
    } catch (e) {
      logger.w('Transcription: не удалось загрузить кэш: $e');
    }
  }

  /// Распознать голосовое сообщение.
  ///
  /// [mediaUrl] — http(s)-URL файла на сервере, локальный путь
  /// (P2P-передача или ещё не отправленная запись) или null.
  Future<TranscriptionResult?> transcribe({
    required String messageId,
    String? mediaUrl,
  }) async {
    final cachedResult = _cache[messageId];
    if (cachedResult != null &&
        cachedResult.status == TranscriptionStatus.completed) {
      return cachedResult;
    }

    final inflight = _inFlight[messageId];
    if (inflight != null) return inflight;

    final future = _doTranscribe(messageId, mediaUrl);
    _inFlight[messageId] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(messageId);
    }
  }

  Future<TranscriptionResult?> _doTranscribe(
    String messageId,
    String? mediaUrl,
  ) async {
    try {
      final filePath = await _resolveLocalFile(mediaUrl);
      if (filePath == null) {
        logger.w('Transcription: аудио недоступно для $messageId');
        return null;
      }

      final apiClient = GetIt.instance<ApiClient>();
      final formData = FormData.fromMap({
        'file': await MultipartFile.fromFile(
          filePath,
          filename: 'voice_$messageId.m4a',
        ),
      });

      final response = await apiClient.post(
        '/api/v1/ai/transcribe',
        data: formData,
      );

      final data = response.asMap;
      final text = data['text'] as String? ?? '';
      final statusStr = data['status'] as String? ?? 'completed';

      final result = TranscriptionResult(
        text: text,
        status: statusStr == 'completed'
            ? TranscriptionStatus.completed
            : statusStr == 'error'
                ? TranscriptionStatus.error
                : TranscriptionStatus.pending,
        confidence: (data['confidence'] as num?)?.toDouble() ?? 0,
      );

      _cache[messageId] = result;
      await _persist();
      _updatesController.add(messageId);

      logger.i('Transcription: $messageId → «${text.length > 40 ? '${text.substring(0, 40)}…' : text}»');
      return result;
    } catch (e) {
      logger.e('Transcription: ошибка для $messageId: $e');

      final result = TranscriptionResult(
        text: 'Не удалось распознать сообщение',
        status: TranscriptionStatus.error,
      );
      _cache[messageId] = result;
      await _persist();
      _updatesController.add(messageId);
      return result;
    }
  }

  // ─── Достать аудио в локальный файл ────────────────────────────

  /// Серверный URL → скачать во временную папку; локальный путь →
  /// использовать как есть.
  Future<String?> _resolveLocalFile(String? mediaUrl) async {
    if (mediaUrl == null || mediaUrl.isEmpty) return null;

    if (mediaUrl.startsWith('http://') || mediaUrl.startsWith('https://')) {
      try {
        final dir = await getTemporaryDirectory();
        final fileName =
            'transcribe_${mediaUrl.hashCode}${_extOf(mediaUrl)}';
        final savePath = '${dir.path}/$fileName';

        final file = File(savePath);
        if (await file.exists()) return savePath;

        final dio = Dio();
        await dio.download(mediaUrl, savePath);
        return savePath;
      } catch (e) {
        logger.e('Transcription: не удалось скачать аудио: $e');
        return null;
      }
    }

    // Локальный путь (P2P-файл или свежая запись)
    if (await File(mediaUrl).exists()) return mediaUrl;
    return null;
  }

  String _extOf(String url) {
    final dot = url.lastIndexOf('.');
    final slash = url.lastIndexOf('/');
    if (dot > slash && dot >= 0 && url.length - dot <= 5) {
      return url.substring(dot); // '.m4a'
    }
    return '.m4a';
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, dynamic>{};
      _cache.forEach((id, r) => map[id] = r.toJson());
      await prefs.setString(_prefsKey, jsonEncode(map));
    } catch (e) {
      logger.w('Transcription: не удалось сохранить кэш: $e');
    }
  }

  Future<void> dispose() async {
    await _updatesController.close();
  }
}
