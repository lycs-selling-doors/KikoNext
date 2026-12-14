import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SecureStorageService {
  static const apiKey = 'llm_settings_api_key';
  static const keys = {apiKey, 'auth_token', 'server_cookie'};
  static const _channel = MethodChannel('com.kikonext.app/secure_storage');

  // The cache follows the preferences instance, including mock replacements.
  static final _instances = Expando<SecureStorageService>();
  factory SecureStorageService(SharedPreferences prefs) =>
      _instances[prefs] ??= SecureStorageService._(prefs);
  SecureStorageService._(this._prefs);

  final SharedPreferences _prefs;
  final _cache = <String, String?>{};
  Future<void> _pending = Future.value();

  String? cached(String key) => _cache[key];

  // A delayed migration must never overwrite a later edit or logout.
  Future<T> _enqueue<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static Future<T?> _invoke<T>(
    String method,
    String key, [
    String? value,
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, {
        'key': key,
        if (value != null) 'value': value,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> containsKey(String key) =>
      _enqueue(() async => await _invoke<bool>('containsKey', key) ?? false);

  static Future<String?> migrateFromPrefs(
    SharedPreferences prefs,
    String key,
  ) => SecureStorageService(prefs).read(key);

  Future<String?> read(String key) => _enqueue(() async {
    // A failed replacement/deletion must not restore a previous credential
    // against a different server on the next launch.
    if (_prefs.getBool('secure_invalid_$key') == true) return _cache[key];
    final legacy = _prefs.getString(key);
    if (legacy == null && _cache.containsKey(key)) return _cache[key];
    final stored = await _invoke<String>('read', key);
    if (legacy != null) {
      // Never overwrite a newer secure value after interrupted cleanup.
      final canMigrate =
          stored != null || await _invoke<bool>('containsKey', key) == false;
      if (canMigrate &&
          await _invoke<bool>('write', key, stored ?? legacy) == true) {
        await _prefs.remove(key);
      }
    }
    final value = stored ?? legacy;
    if (value != null) _cache[key] = value;
    return value;
  });

  Future<bool> write(String key, String value) => _replace(key, value);
  Future<bool> delete(String key) => _replace(key, null);

  Future<bool> _replace(String key, String? value) => _enqueue(() async {
    final success =
        await _invoke<bool>(value == null ? 'delete' : 'write', key, value) ==
        true;
    _cache[key] = value;
    final marker = 'secure_invalid_$key';
    if (!success) {
      await _prefs.setBool(marker, true);
    } else if (_prefs.containsKey(marker)) {
      await _prefs.remove(marker);
    }
    if ((success || value == null) && _prefs.containsKey(key)) {
      await _prefs.remove(key);
    }
    return success;
  });
}
