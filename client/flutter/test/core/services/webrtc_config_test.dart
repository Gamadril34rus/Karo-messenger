import 'package:flutter_test/flutter_test.dart';
import 'package:charo_messenger/core/services/webrtc_config.dart';

void main() {
  group('WebRTCConfig', () {
    test('defaultIceServers: STUN Cloudflare + Google', () {
      expect(WebRTCConfig.defaultIceServers.length, 6);
      final urls =
          WebRTCConfig.defaultIceServers.map((s) => s['urls'] as String).toList();
      expect(urls, contains('stun:stun.cloudflare.com:3478'));
      expect(urls, contains('stun:stun.l.google.com:19302'));
    });

    test('productionIceServers ОБЯЗАН включать TURN (звонки за NAT)', () {
      final servers = WebRTCConfig.productionIceServers;
      final hasTurn = servers.any((s) {
        final u = s['urls'];
        return u is String
            ? u.startsWith('turn:')
            : u is List && u.any((x) => x.toString().startsWith('turn'));
      });
      expect(hasTurn, isTrue,
          reason: 'Без TURN звонки не работают за симметричным NAT '
              '(мобильные сети). Мёртвый turn.charo.chat заменён на '
              'публичный Open Relay Project.');
      expect(servers.length, greaterThanOrEqualTo(8));
    });

    test('defaultIceServers all have stun: URLs', () {
      for (final server in WebRTCConfig.defaultIceServers) {
        expect(server['urls'] as String, startsWith('stun:stun'));
      }
    });

    test('productionIceServers includes default STUN servers', () {
      final servers = WebRTCConfig.productionIceServers;
      expect(servers.length, greaterThanOrEqualTo(5));
    });

    test('peerConnectionConfiguration has iceServers', () {
      final config = WebRTCConfig.peerConnectionConfiguration;
      expect(config.containsKey('iceServers'), isTrue);
      expect(config['sdpSemantics'], 'unified-plan');
      expect(config['iceCandidatePoolSize'], 10);
    });

    test('audioOnlyConstraints has audio enabled', () {
      expect(WebRTCConfig.audioOnlyConstraints['audio'], isTrue);
      expect(WebRTCConfig.audioOnlyConstraints['video'], isFalse);
    });

    test('videoCallConstraints has video enabled', () {
      expect(WebRTCConfig.videoCallConstraints['audio'], isTrue);
      expect(WebRTCConfig.videoCallConstraints['video'], isNotNull);
    });
  });
}
