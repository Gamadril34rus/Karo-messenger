import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:charo_messenger/core/utils/country_codes.dart';

void main() {
  group('detectCountryFromLocale', () {
    test('Россия: ru_RU → +7', () {
      final c = detectCountryFromLocale(const Locale('ru', 'RU'));
      expect(c, isNotNull);
      expect(c!.iso, 'RU');
      expect(c.dial, '+7');
      expect(c.nameRu, 'Россия');
    });

    test('Германия: de_DE → +49', () {
      final c = detectCountryFromLocale(const Locale('de', 'DE'));
      expect(c!.dial, '+49');
    });

    test('локаль без страны → null', () {
      expect(detectCountryFromLocale(const Locale('ru')), isNull);
    });

    test('СНГ-страны: KZ → +7, BY → +375', () {
      expect(detectCountryFromLocale(const Locale('kk', 'KZ'))!.dial, '+7');
      expect(detectCountryFromLocale(const Locale('be', 'BY'))!.dial, '+375');
    });
  });

  group('findCountry', () {
    test('по диал-коду', () {
      expect(findCountry('+7')!.iso, 'RU');
      expect(findCountry('7')!.iso, 'RU');
    });

    test('по ISO', () {
      expect(findCountry('US')!.dial, '+1');
    });

    test('неизвестный код → null', () {
      expect(findCountry('ZZ'), isNull);
    });
  });

  group('CountryCode.flag', () {
    test('RU → эмодзи-флаг', () {
      const ru = CountryCode('RU', '+7', 'Россия');
      expect(ru.flag, '🇷🇺');
    });
  });
}
