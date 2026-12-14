import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:kikoeru_flutter/src/services/cache_service.dart';
import 'package:kikoeru_flutter/src/services/storage_service.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.root);

  final Directory root;

  @override
  Future<String?> getApplicationCachePath() async =>
      p.join(root.path, 'cache');

  @override
  Future<String?> getApplicationSupportPath() async =>
      p.join(root.path, 'support');

  @override
  Future<String?> getApplicationDocumentsPath() async =>
      p.join(root.path, 'docs');

  @override
  Future<String?> getTemporaryPath() async => p.join(root.path, 'tmp');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late PathProviderPlatform previousPlatform;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('kikonext_sub_cache_');
    previousPlatform = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempRoot);
    Hive.init(p.join(tempRoot.path, 'hive'));
    SharedPreferences.setMockInitialValues({});
    await StorageService.init();
  });

  tearDown(() async {
    await Hive.close();
    PathProviderPlatform.instance = previousPlatform;
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('local subtitles are excluded from cache size and survive clearAllCache', () async {
    const subtitle = 'WEBVTT\n\n00:00:01.000 --> 00:00:03.000\nテスト字幕\n';
    await CacheService.saveLocalSubtitleContent(
      workId: 123456,
      hash: 'track/01',
      content: subtitle,
    );

    // Live subtitle archives also live under ApplicationSupport and must not be counted.
    final liveFile = File(p.join(tempRoot.path, 'support', 'live-subtitles', 'a.jsonl'));
    await liveFile.create(recursive: true);
    await liveFile.writeAsString('{"start":1000,"raw":"hello"}\n');

    expect(await CacheService.getCacheSize(), 0);

    // Clearing all caches must preserve both local subtitles and live archives.
    await CacheService.clearAllCache();
    expect(
      await CacheService.getLocalSubtitleContent(workId: 123456, hash: 'track/01'),
      subtitle,
    );
    expect(await liveFile.exists(), isTrue);
  });

  test('legacy cached subtitle migrates out of kikoeru_cache on read', () async {
    const legacySubtitle = '[00:01.00]旧缓存字幕\n';
    await CacheService.cacheTextContent(
      workId: 654321,
      hash: 'legacy/sub',
      content: legacySubtitle,
    );
    expect(await CacheService.getCacheSize(), greaterThan(0));

    final read = await CacheService.getLocalSubtitleContent(
      workId: 654321,
      hash: 'legacy/sub',
    );
    expect(read, legacySubtitle);
    expect(await CacheService.getCacheSize(), 0);
  });
}
