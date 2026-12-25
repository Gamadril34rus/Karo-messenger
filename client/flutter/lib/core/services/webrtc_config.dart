// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
/// ─── WebRTC Configuration ────────────────────────────────────────
/// STUN/TURN серверы для обхода NAT.
/// Необходимы для работы звонков за NAT/firewall.

class WebRTCConfig {
  /// STUN серверы: Google + Cloudflare (базовое определение адреса)
  static const List<Map<String, dynamic>> defaultIceServers = [
    {'urls': 'stun:stun.cloudflare.com:3478'},
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun2.l.google.com:19302'},
    {'urls': 'stun:stun3.l.google.com:19302'},
    {'urls': 'stun:stun4.l.google.com:19302'},
  ];

  /// TURN серверы — без них звонки НЕ работают за симметричным NAT
  /// (почти все мобильные сети). Используем публичный Open Relay
  /// Project (Metered): открытые креды, TCP/TLS-транспорт на 443
  /// порту проходит даже через строгие файрволы. Своей инсталляции
  /// coturn у проекта нет — turn.charo.chat из старых версий не
  /// существовал (NXDOMAIN).
  static const List<Map<String, dynamic>> _turnServers = [
    {
      'urls': [
        'turn:openrelay.metered.ca:80',
        'turn:openrelay.metered.ca:443',
        'turn:openrelay.metered.ca:443?transport=tcp',
      ],
      'username': 'openrelayproject',
      'credential': 'openrelayproject',
    },
    {
      'urls': [
        'turn:openrelay.metered.ca:443?transport=tcp',
        'turns:openrelay.metered.ca:443?transport=tcp',
      ],
      'username': 'openrelayproject',
      'credential': 'openrelayproject',
    },
  ];

  /// Полный набор ICE-серверов: STUN + TURN.
  /// Свои серверы задаются через --dart-define (TURN_URL и т.д.)
  /// и добавляются поверх.
  static List<Map<String, dynamic>> get productionIceServers {
    final servers = <Map<String, dynamic>>[
      ...defaultIceServers,
      ..._turnServers,
    ];

    const turnUrl = String.fromEnvironment('TURN_URL');
    const turnUsername = String.fromEnvironment('TURN_USERNAME');
    const turnCredential = String.fromEnvironment('TURN_CREDENTIAL');

    if (turnUrl.isNotEmpty) {
      servers.add({
        'urls': turnUrl,
        'username': turnUsername,
        'credential': turnCredential,
      });
    }

    return servers;
  }

  /// Полная конфигурация RTCPeerConnection
  static Map<String, dynamic> get peerConnectionConfiguration => {
    'iceServers': productionIceServers,
    'sdpSemantics': 'unified-plan',
    'iceCandidatePoolSize': 10,
  };

  /// Медиа-ограничения для звонков
  static const Map<String, dynamic> audioOnlyConstraints = {
    'audio': true,
    'video': false,
  };

  static const Map<String, dynamic> videoCallConstraints = {
    'audio': true,
    'video': {
      'mandatory': {
        'minWidth': 640,
        'minHeight': 480,
        'minFrameRate': 15,
      },
      'optional': [
        {'minWidth': 1280},
        {'minHeight': 720},
        {'minFrameRate': 30},
      ],
    },
  };
}
