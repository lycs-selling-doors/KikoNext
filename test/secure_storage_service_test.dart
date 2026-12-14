import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:kikoeru_flutter/src/models/user.dart';
import 'package:kikoeru_flutter/src/providers/settings_provider.dart';
import 'package:kikoeru_flutter/src/services/secure_storage_service.dart';
import 'package:kikoeru_flutter/src/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.kikonext.app/secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final vault = <String, String>{};
  const key = SecureStorageService.apiKey;

  Future<SharedPreferences> preferences([
    Map<String, Object> values = const {},
  ]) {
    SharedPreferences.setMockInitialValues(values);
    return SharedPreferences.getInstance();
  }

  setUp(() {
    vault.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final name = args['key'] as String;
      switch (call.method) {
        case 'write':
          vault[name] = args['value'] as String;
          return true;
        case 'read':
          return vault[name];
        case 'containsKey':
          return vault.containsKey(name);
        case 'delete':
          vault.remove(name);
          return true;
        default:
          throw MissingPluginException();
      }
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('round trip through the channel across fresh caches', () async {
    final prefs = await preferences();
    final store = SecureStorageService(prefs);
    expect(await store.write(key, '密钥🔐'), isTrue);
    expect(prefs.containsKey(key), isFalse);
    expect(await store.containsKey(key), isTrue);
    final reopened = SecureStorageService(await preferences());
    expect(await reopened.read(key), '密钥🔐');
    expect(await reopened.delete(key), isTrue);
    expect(reopened.cached(key), isNull);
    expect(await reopened.containsKey(key), isFalse);
    expect(vault, isEmpty);
  });

  test('settings migrate once and prefer a newer secure key', () async {
    final prefs = await preferences({key: 'legacy'});
    expect(await LLMSettingsNotifier.loadApiKey(prefs), 'legacy');
    expect(vault[key], 'legacy');
    expect(prefs.containsKey(key), isFalse);
    vault[key] = 'newer';
    final restored = await preferences({key: 'legacy'});
    expect(await SecureStorageService.migrateFromPrefs(restored, key), 'newer');
    expect(vault[key], 'newer');
    expect(restored.containsKey(key), isFalse);
  });

  for (final failure in ['missing', 'error', 'false']) {
    test(
      'preserves plaintext on $failure and keeps new edits in memory',
      () async {
        messenger.setMockMethodCallHandler(
          channel,
          failure == 'missing'
              ? null
              : (call) async {
                  if (call.method == 'read') return null;
                  if (call.method == 'containsKey') return false;
                  if (failure == 'error') {
                    throw PlatformException(code: 'STORAGE_ERROR');
                  }
                  return false;
                },
        );
        final prefs = await preferences({key: 'legacy'});
        expect(
          await SecureStorageService.migrateFromPrefs(prefs, key),
          'legacy',
        );
        expect(prefs.getString(key), 'legacy');
        final store = SecureStorageService(prefs);
        expect(await store.write(key, 'replacement'), isFalse);
        expect(await store.read(key), 'replacement');
        expect(prefs.getString(key), 'legacy');
      },
    );
  }

  test(
    'startup caches auth, cleans old user JSON and protects later saves',
    () async {
      final directory = await Directory.systemTemp.createTemp('secure_test');
      Hive.init(directory.path);
      addTearDown(() async {
        await Hive.close();
        await directory.delete(recursive: true);
      });
      final user = const User(
        name: 'test',
        password: 'pw',
        token: 't',
        serverCookie: 'c',
      ).toJson();
      final prefs = await preferences({
        'current_user': jsonEncode(user),
        'auth_token': 't',
        'server_cookie': 'c',
      });
      await StorageService.init();
      expect(StorageService.getString('auth_token'), 't');
      expect(StorageService.serverCookieHeaders, {'Cookie': 'c'});
      expect(vault, {'auth_token': 't', 'server_cookie': 'c'});
      expect(prefs.getKeys(), {'current_user'});
      final cleaned = StorageService.getMap('current_user')!;
      expect(cleaned['name'], 'test');
      for (final field in ['password', 'token', 'serverCookie']) {
        expect(cleaned.containsKey(field), isFalse);
      }
      await StorageService.setMap('current_user', user);
      expect(StorageService.getMap('current_user'), cleaned);
      expect(user['password'], 'pw');
      await StorageService.setString('auth_token', 'new');
      expect(vault['auth_token'], 'new');
      await StorageService.remove('server_cookie');
      expect(StorageService.serverCookieHeaders, isEmpty);
      await StorageService.clear();
      expect(vault, isEmpty);
      expect(StorageService.getString('auth_token'), isNull);
    },
  );

  test(
    'LLMSettingsNotifier.ensureLoaded resolves secure API key on cold start',
    () async {
      vault[key] = 'sk-cold-start-key';
      await preferences({
        LLMSettingsNotifier.apiUrlPreferenceKey: 'https://api.deepseek.com',
        LLMSettingsNotifier.modelPreferenceKey: 'deepseek-flash',
      });
      final notifier = LLMSettingsNotifier();
      await notifier.ensureLoaded();
      expect(notifier.isLoaded, isTrue);
      expect(notifier.state.apiKey, 'sk-cold-start-key');
      expect(notifier.state.apiUrl, 'https://api.deepseek.com');
      expect(notifier.state.model, 'deepseek-flash');
      notifier.dispose();
    },
  );
}
