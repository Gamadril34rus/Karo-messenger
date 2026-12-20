import 'package:flutter_test/flutter_test.dart';
import 'package:charo_messenger/core/services/autonomous_service.dart';

void main() {
  group('AutonomousService.botReplyTo', () {
    test('greets back', () {
      final reply = AutonomousService.botReplyTo('Привет!');
      expect(reply, contains('Привет'));
    });

    test('knows about themes', () {
      expect(
        AutonomousService.botReplyTo('Расскажи про темы'),
        contains('Оформление'),
      );
    });

    test('knows about stickers', () {
      expect(
        AutonomousService.botReplyTo('Как отправить стикер?'),
        contains('Стикеры'),
      );
    });

    test('knows about offline nature', () {
      expect(
        AutonomousService.botReplyTo('Нужен ли сервер?'),
        contains('не нужен'),
      );
    });

    test('falls back to a generic reply', () {
      final reply = AutonomousService.botReplyTo('абракадабра');
      expect(reply, isNotEmpty);
    });
  });

  group('AutonomousService markers', () {
    test('local token does not look like a server JWT', () {
      // Маркерный токен не должен быть похож на JWT (две точки),
      // иначе ApiClient примет его за серверный access-токен.
      expect(AutonomousService.localToken.contains('.'), isFalse);
    });

    test('flags are off by default', () {
      expect(AutonomousService.active, isFalse);
    });
  });
}
