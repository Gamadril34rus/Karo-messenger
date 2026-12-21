// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../utils/logger.dart';

/// Безопасное хранилище для токенов и ключей
class SecureStorageHelper {
  static const _accessTokenKey = 'access_token';
  static const _refreshTokenKey = 'refresh_token';
  static const _userIdKey = 'user_id';
  static const _proxyPasswordKey = 'proxy_password';

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  // ─── Access Token ───────────────────────────────────────────────
  Future<String?> getAccessToken() async {
    try {
      return await _storage.read(key: _accessTokenKey);
    } catch (e) {
      logger.e('SecureStorage: failed to read access token: $e');
      return null;
    }
  }

  Future<void> setAccessToken(String token) async {
    await _storage.write(key: _accessTokenKey, value: token);
  }

  // ─── Refresh Token ──────────────────────────────────────────────
  Future<String?> getRefreshToken() async {
    try {
      return await _storage.read(key: _refreshTokenKey);
    } catch (e) {
      logger.e('SecureStorage: failed to read refresh token: $e');
      return null;
    }
  }

  Future<void> setRefreshToken(String token) async {
    await _storage.write(key: _refreshTokenKey, value: token);
  }

  // ─── User ID ────────────────────────────────────────────────────
  Future<String?> getUserId() async {
    return await _storage.read(key: _userIdKey);
  }

  Future<void> setUserId(String id) async {
    await _storage.write(key: _userIdKey, value: id);
  }

  // ─── Nostr (интернет-связь без сервера) ─────────────────────────
  Future<String?> getNostrPrivKey() async {
    try {
      return await _storage.read(key: 'nostr_privkey');
    } catch (e) {
      logger.e('SecureStorage: failed to read nostr key: $e');
      return null;
    }
  }

  Future<void> setNostrPrivKey(String hex) async {
    await _storage.write(key: 'nostr_privkey', value: hex);
  }

  // ─── Proxy (anti-block) ─────────────────────────────────────────

  /// Пароль прокси-сервера (SOCKS5/HTTP auth). Хранится в keychain/
  /// keystore — не в SharedPreferences.
  Future<String?> getProxyPassword() async {
    try {
      return await _storage.read(key: _proxyPasswordKey);
    } catch (e) {
      logger.w('SecureStorage: failed to read proxy password: $e');
      return null;
    }
  }

  Future<void> setProxyPassword(String password) async {
    await _storage.write(key: _proxyPasswordKey, value: password);
  }

  Future<void> deleteProxyPassword() async {
    await _storage.delete(key: _proxyPasswordKey);
  }

  // ─── OAuth State ────────────────────────────────────────────────

  Future<void> setOAuthState({required String provider, required String state}) async {
    await _storage.write(key: 'oauth_state_$provider', value: state);
  }

  Future<String?> getOAuthState(String provider) async {
    return await _storage.read(key: 'oauth_state_$provider');
  }

  Future<void> clearOAuthState(String provider) async {
    await _storage.delete(key: 'oauth_state_$provider');
  }

  // ─── Clear All ──────────────────────────────────────────────────
  Future<void> clearAll() async {
    await _storage.deleteAll();
    logger.i('SecureStorage: all data cleared');
  }
}
