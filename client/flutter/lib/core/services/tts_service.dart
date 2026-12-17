// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/logger.dart';

/// ─── TTS Service ─────────────────────────────────────────────────
/// Озвучивание текстовых сообщений системным движком устройства
/// (Android TalkBack-движок, iOS AVSpeechSynthesizer, настольные ОС).
///
/// Бесплатно и офлайн: никакого облака, текст не покидает устройство —
/// важно в режиме ЧС, когда сеть урезана до Edge, а прочитать
/// сообщение глазами невозможно (за рулём, руки заняты).
///
/// Язык подбирается автоматически: сначала язык текста (эвристика по
/// кириллице), затем язык интерфейса приложения, затем системная
/// локаль. Скорость и тон — пользовательские, переживают рестарт.

class TtsService {
  static TtsService? _instance;
  static TtsService get instance => _instance ??= TtsService._();

  TtsService._();

  final FlutterTts _tts = FlutterTts();

  /// Говорит ли движок прямо сейчас.
  final _speakingController = StreamController<bool>.broadcast();
  Stream<bool> get speaking => _speakingController.stream;

  bool _isSpeaking = false;
  bool _initialized = false;
  bool _engineAvailable = false;

  String _language = 'ru-RU';
  double _rate = 0.5; // 0.0 — очень медленно, 1.0 — очень быстро
  double _pitch = 1.0;

  static const _prefsKeyEnabled = 'tts_enabled';
  static const _prefsKeyRate = 'tts_rate';
  static const _prefsKeyPitch = 'tts_pitch';

  bool get isSpeaking => _isSpeaking;
  bool get isEngineAvailable => _engineAvailable;
  double get rate => _rate;
  double get pitch => _pitch;

  /// Инициализация: движок, колбэки состояния, сохранённые настройки.
  Future<void> initialize() async {
    if (_initialized) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      _rate = prefs.getDouble(_prefsKeyRate) ?? 0.5;
      _pitch = prefs.getDouble(_prefsKeyPitch) ?? 1.0;

      _tts.setStartHandler(() {
        _isSpeaking = true;
        _speakingController.add(true);
      });

      _tts.setCompletionHandler(() {
        _isSpeaking = false;
        _speakingController.add(false);
      });

      _tts.setCancelHandler(() {
        _isSpeaking = false;
        _speakingController.add(false);
      });

      _tts.setErrorHandler((msg) {
        logger.w('TTS: ошибка движка: $msg');
        _isSpeaking = false;
        _speakingController.add(false);
      });

      // Доступные языки движка — чтобы не молчать при
      // setLanguage('ru-RU') на устройстве без русского голоса
      final languages = await _tts.getLanguages;
      if (languages is List && languages.isNotEmpty) {
        _engineAvailable = true;
        logger.i('TTS: движок готов, языков: ${languages.length}');
      } else {
        _engineAvailable = true; // списки пусты не везде — всё равно пробуем
      }

      _initialized = true;
    } catch (e) {
      // TTS — необязательная функция: недоступность движка не должна
      // мешать работе мессенджера
      logger.w('TTS: движок недоступен: $e');
      _engineAvailable = false;
      _initialized = true;
    }
  }

  /// Озвучить текст. Повторный вызов во время речи перебивает текущую.
  ///
  /// [languageTag] — BCP-47 (ru-RU, en-US...); если не задан,
  /// определяется по тексту и настройкам приложения.
  Future<void> speak(String text, {String? languageTag}) async {
    final clean = text.trim();
    if (clean.isEmpty) return;

    await initialize();
    if (!_engineAvailable) {
      logger.w('TTS: движок недоступен — озвучка пропущена');
      return;
    }

    try {
      if (_isSpeaking) {
        await _tts.stop();
        _isSpeaking = false;
        _speakingController.add(false);
      }

      final lang = languageTag ?? _detectLanguage(clean);
      if (lang != _language) {
        await _tts.setLanguage(lang);
        _language = lang;
      }
      await _tts.setSpeechRate(_rate);
      await _tts.setPitch(_pitch);

      await _tts.speak(clean);
    } catch (e) {
      logger.e('TTS: не удалось озвучить: $e');
      _isSpeaking = false;
      _speakingController.add(false);
    }
  }

  /// Прервать озвучивание.
  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
    _isSpeaking = false;
    _speakingController.add(false);
  }

  /// Скорость речи (0.0–1.0). Сохраняется.
  Future<void> setRate(double value) async {
    _rate = value.clamp(0.0, 1.0);
    await _tts.setSpeechRate(_rate);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_prefsKeyRate, _rate);
  }

  /// Тон голоса (0.5–2.0). Сохраняется.
  Future<void> setPitch(double value) async {
    _pitch = value.clamp(0.5, 2.0);
    await _tts.setPitch(_pitch);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_prefsKeyPitch, _pitch);
  }

  /// Язык интерфейса приложения → язык озвучки.
  Future<void> setAppLanguage(String languageCode) async {
    final tag = _languageCodeToTag(languageCode);
    if (tag == null) return;
    try {
      await _tts.setLanguage(tag);
      _language = tag;
    } catch (e) {
      logger.w('TTS: язык $tag недоступен на устройстве: $e');
    }
  }

  // ─── Определение языка ─────────────────────────────────────────

  /// Эвристика: кириллица → ru, иврит → he, деванагари → hi,
  /// иначе en. Для мессенджера этого достаточно: промах почти
  /// невозможен на паре «русская/английская» переписка.
  String _detectLanguage(String text) {
    final cyrillic = RegExp(r'[а-яА-ЯёЁ]');
    if (cyrillic.hasMatch(text)) return 'ru-RU';

    final hebrew = RegExp(r'[\u0590-\u05FF]');
    if (hebrew.hasMatch(text)) return 'he-IL';

    final arabic = RegExp(r'[\u0600-\u06FF]');
    if (arabic.hasMatch(text)) return 'ar-SA';

    final cjk = RegExp(r'[\u4E00-\u9FFF]');
    if (cjk.hasMatch(text)) return 'zh-CN';

    return 'en-US';
  }

  String? _languageCodeToTag(String code) {
    switch (code.toLowerCase()) {
      case 'ru':
        return 'ru-RU';
      case 'en':
        return 'en-US';
      case 'de':
        return 'de-DE';
      case 'fr':
        return 'fr-FR';
      case 'es':
        return 'es-ES';
      case 'it':
        return 'it-IT';
      case 'pt':
        return 'pt-BR';
      case 'tr':
        return 'tr-TR';
      case 'zh':
        return 'zh-CN';
      case 'ja':
        return 'ja-JP';
      case 'ko':
        return 'ko-KR';
      case 'ar':
        return 'ar-SA';
      case 'he':
        return 'he-IL';
      case 'hi':
        return 'hi-IN';
      case 'uk':
        return 'uk-UA';
      case 'be':
        return 'be-BY';
      case 'kk':
        return 'kk-KZ';
      case 'uz':
        return 'uz-UZ';
      case 'system':
      default:
        return null; // системная локаль — движок разберётся сам
    }
  }

  Future<void> dispose() async {
    await stop();
    await _speakingController.close();
  }
}
