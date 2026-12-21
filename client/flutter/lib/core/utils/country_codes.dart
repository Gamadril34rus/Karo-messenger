// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:ui' show Locale;

/// Данные телефонных кодов стран — встроенные, без внешних пакетов.
/// Флаг — эмодзи (из ISO-кода), названия — на русском (целевая аудитория).
class CountryCode {
  final String iso;
  final String dial;
  final String nameRu;

  const CountryCode(this.iso, this.dial, this.nameRu);

  /// Эмодзи-флаг (RU → 🇷🇺) через региональные индикаторы.
  String get flag {
    final base = 0x1F1E6;
    return String.fromCharCodes(
        iso.toUpperCase().codeUnits.map((c) => base + c - 0x41));
  }

  @override
  String toString() => '$nameRu ($dial)';
}

/// Встроенный справочник: приоритет — регион РФ и СНГ, далее по алфавиту.
const List<CountryCode> kCountryCodes = [
  CountryCode('RU', '+7', 'Россия'),
  CountryCode('BY', '+375', 'Беларусь'),
  CountryCode('KZ', '+7', 'Казахстан'),
  CountryCode('UA', '+380', 'Украина'),
  CountryCode('UZ', '+998', 'Узбекистан'),
  CountryCode('AM', '+374', 'Армения'),
  CountryCode('AZ', '+994', 'Азербайджан'),
  CountryCode('GE', '+995', 'Грузия'),
  CountryCode('KG', '+996', 'Кыргызстан'),
  CountryCode('MD', '+373', 'Молдова'),
  CountryCode('TJ', '+992', 'Таджикистан'),
  CountryCode('TM', '+993', 'Туркменистан'),
  CountryCode('AB', '+7', 'Абхазия'),
  // ─── Мир ───────────────────────────────────────────────────────
  CountryCode('AR', '+54', 'Аргентина'),
  CountryCode('AU', '+61', 'Австралия'),
  CountryCode('AT', '+43', 'Австрия'),
  CountryCode('BD', '+880', 'Бангладеш'),
  CountryCode('BE', '+32', 'Бельгия'),
  CountryCode('BR', '+55', 'Бразилия'),
  CountryCode('BG', '+359', 'Болгария'),
  CountryCode('GB', '+44', 'Великобритания'),
  CountryCode('HU', '+36', 'Венгрия'),
  CountryCode('VN', '+84', 'Вьетнам'),
  CountryCode('DE', '+49', 'Германия'),
  CountryCode('GR', '+30', 'Греция'),
  CountryCode('DK', '+45', 'Дания'),
  CountryCode('EG', '+20', 'Египет'),
  CountryCode('IL', '+972', 'Израиль'),
  CountryCode('IN', '+91', 'Индия'),
  CountryCode('ID', '+62', 'Индонезия'),
  CountryCode('ES', '+34', 'Испания'),
  CountryCode('IT', '+39', 'Италия'),
  CountryCode('CA', '+1', 'Канада'),
  CountryCode('CY', '+357', 'Кипр'),
  CountryCode('CN', '+86', 'Китай'),
  CountryCode('KR', '+82', 'Южная Корея'),
  CountryCode('LV', '+371', 'Латвия'),
  CountryCode('LT', '+370', 'Литва'),
  CountryCode('MY', '+60', 'Малайзия'),
  CountryCode('MX', '+52', 'Мексика'),
  CountryCode('AE', '+971', 'ОАЭ'),
  CountryCode('PL', '+48', 'Польша'),
  CountryCode('PT', '+351', 'Португалия'),
  CountryCode('SA', '+966', 'Саудовская Аравия'),
  CountryCode('RS', '+381', 'Сербия'),
  CountryCode('SG', '+65', 'Сингапур'),
  CountryCode('SK', '+421', 'Словакия'),
  CountryCode('SI', '+386', 'Словения'),
  CountryCode('US', '+1', 'США'),
  CountryCode('TH', '+66', 'Таиланд'),
  CountryCode('TR', '+90', 'Турция'),
  CountryCode('FI', '+358', 'Финляндия'),
  CountryCode('FR', '+33', 'Франция'),
  CountryCode('HR', '+385', 'Хорватия'),
  CountryCode('CZ', '+420', 'Чехия'),
  CountryCode('CH', '+41', 'Швейцария'),
  CountryCode('SE', '+46', 'Швеция'),
  CountryCode('EE', '+372', 'Эстония'),
  CountryCode('JP', '+81', 'Япония'),
];

/// Код страны по умолчанию — основной рынок приложения.
const CountryCode kDefaultCountry = CountryCode('RU', '+7', 'Россия');

/// Определить страну по локали устройства (ru_RU → RU → +7).
/// Возвращает [CountryCode] или null, если локаль не содержит страны.
CountryCode? detectCountryFromLocale(Locale locale) {
  final country = locale.countryCode?.toUpperCase();
  if (country == null || country.length != 2) return null;
  try {
    return kCountryCodes.firstWhere((c) => c.iso == country);
  } catch (_) {
    return null;
  }
}

/// Найти код по ISO или диал-коду.
CountryCode? findCountry(String isoOrDial) {
  final q = isoOrDial.trim().toUpperCase();
  for (final c in kCountryCodes) {
    if (c.iso == q || c.dial == q || c.dial == '+$q') return c;
  }
  return null;
}
