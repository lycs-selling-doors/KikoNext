import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:kikoeru_flutter/src/models/account.dart';
import 'package:kikoeru_flutter/src/services/cache_service.dart';
import 'package:kikoeru_flutter/src/services/kikoeru_api_service.dart';
import 'package:kikoeru_flutter/src/services/storage_service.dart';
import 'package:kikoeru_flutter/src/services/work_track_file_builder.dart';
import 'package:kikoeru_flutter/src/utils/server_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Server URL normalization', () {
    test('preserves explicit schemes, ports, and reverse proxy paths', () {
      expect(ServerUtils.normalizeServerBaseUrl('  /  '), '');
      expect(
        ServerUtils.normalizeServerBaseUrl(
            ' HTTP://Public.example:8080/kiko/// '),
        'http://Public.example:8080/kiko',
      );
      expect(
        ServerUtils.normalizeServerBaseUrl(
            'HTTPS://10.10.1.2:9443/audio/kiko/'),
        'https://10.10.1.2:9443/audio/kiko',
      );
      expect(
        ServerUtils.formatDisplayHost(
            'https://server.example:9443/audio/kiko/'),
        'server.example:9443/audio/kiko',
      );
    });

    test('defaults bare LAN and Tailscale addresses to HTTP', () {
      for (final host in [
        '10.5.1.3:8888/kiko',
        '127.12.1.1:8888',
        '172.16.0.1',
        '172.31.0.1',
        '192.168.99.1',
        '100.64.0.1:8888',
        '100.127.255.254',
        'localhost:8888',
        '[::1]:8888/kiko',
        'soundbox.local:8888/kiko',
      ]) {
        expect(ServerUtils.normalizeServerBaseUrl(host), 'http://$host');
      }
      for (final host in [
        '172.15.0.1',
        '172.32.0.1',
        '100.63.0.1',
        '100.128.0.1',
        'localhost.example/kiko',
        'audio.example:9443/kiko',
      ]) {
        expect(ServerUtils.normalizeServerBaseUrl(host), 'https://$host');
      }
    });
  });

  group('Server asset URLs', () {
    const host = '192.168.0.10:8888/kiko/';
    const asset = 'http://192.168.0.10:8888/kiko/api/media/clip';

    test('resolves bare and prefixed paths beneath the reverse proxy', () {
      expect(ServerUtils.resolveServerAssetUrl(host, 'api/media/clip'), asset);
      expect(ServerUtils.resolveServerAssetUrl(host, '/api/media/clip'), asset);
      expect(ServerUtils.resolveServerAssetUrl(host, '/kiko/api/media/clip'),
          asset);
      expect(
        ServerUtils.resolveServerAssetUrl(host, '/kiko?view=list'),
        'http://192.168.0.10:8888/kiko?view=list',
      );
      expect(
        ServerUtils.resolveServerAssetUrl(host, '/kiko2/cover'),
        'http://192.168.0.10:8888/kiko/kiko2/cover',
      );
    });

    test('preserves absolute URLs and safely appends a token once', () {
      const cdn = 'https://cdn.example/clip?part=1&part=2#chapter';
      expect(ServerUtils.resolveServerAssetUrl(host, cdn, token: ''), cdn);
      final resolved = Uri.parse(
        ServerUtils.resolveServerAssetUrl(host, cdn, token: 'a +/&=中'),
      );
      expect(resolved.host, 'cdn.example');
      expect(resolved.queryParametersAll['part'], ['1', '2']);
      expect(resolved.queryParameters['token'], 'a +/&=中');
      expect(resolved.fragment, 'chapter');

      const existing = 'https://cdn.example/clip?token=original&part=2';
      expect(
        ServerUtils.resolveServerAssetUrl(host, existing, token: 'new'),
        existing,
      );
      expect(
        ServerUtils.resolveServerAssetUrl(host, 'api/media/clip?token=',
            token: 'new'),
        '$asset?token=',
      );
      expect(
        ServerUtils.resolveServerAssetUrl(host, 'api/media/clip', token: 'new'),
        '$asset?token=new',
      );
    });
  });

  test('track builder prefers the supplied download URL', () {
    const builder = WorkTrackFileBuilder(
      host: 'localhost:8888/kiko',
      token: 'access',
    );
    final tracks = builder.toAudioFiles([
      {
        'title': 'download.flac',
        'hash': 'file-1',
        'mediaDownloadUrl': '/kiko/api/media/download/file-1?quality=source',
        'mediaStreamUrl': '/api/media/stream/file-1',
      },
      {
        'title': 'stream.flac',
        'hash': 'file-2',
        'mediaStreamUrl': 'api/media/stream/file-2',
      },
      {
        'title': 'fallback.flac',
        'hash': 'file-3',
      },
    ]);
    expect(
      tracks.map((track) => track.mediaDownloadUrl),
      [
        'http://localhost:8888/kiko/api/media/download/file-1?quality=source&token=access',
        'http://localhost:8888/kiko/api/media/stream/file-2?token=access',
        'http://localhost:8888/kiko/api/media/download/file-3?token=access',
      ],
    );
  });

  test('work details, tracks, and invalidation are isolated by site', () async {
    final directory = await Directory.systemTemp.createTemp('kiko_site_cache_');
    Hive.init(directory.path);
    final api = KikoeruApiService();
    addTearDown(() async {
      api.dispose();
      CacheService.setActiveServerHost(null);
      await Hive.close();
      await directory.delete(recursive: true);
    });
    SharedPreferences.setMockInitialValues({
      'work_detail_1': '{"title":"legacy"}',
      'work_detail_time_1': DateTime.now().millisecondsSinceEpoch,
      'work_tracks_1': '["legacy"]',
      'work_tracks_time_1': DateTime.now().millisecondsSinceEpoch,
    });
    await StorageService.init();

    const official = ServerUtils.defaultRemoteHost;
    const local = 'http://localhost:8888/kiko';
    api.init('official-token', official);
    expect(await CacheService.getCachedWorkDetail(1), isNull);
    expect(await CacheService.getCachedWorkTracks(1), isNull);
    await CacheService.cacheWorkDetail(1, {'title': 'official'});
    await CacheService.cacheWorkTracks(1, '["official"]');

    api.init('', local);
    expect(await CacheService.getCachedWorkDetail(1), isNull);
    expect(await CacheService.getCachedWorkTracks(1), isNull);
    await CacheService.cacheWorkDetail(1, {'title': 'local'});
    await CacheService.cacheWorkTracks(1, '["local"]');

    api.init('', 'http://localhost:8888/another-site');
    expect(await CacheService.getCachedWorkDetail(1), isNull);
    expect(await CacheService.getCachedWorkTracks(1), isNull);
    api.init('', ' localhost:8888/kiko/ ');
    expect(await CacheService.getCachedWorkDetail(1), {'title': 'local'});
    expect(await CacheService.getCachedWorkTracks(1), '["local"]');
    await CacheService.invalidateWorkDetailCache(1);
    expect(await CacheService.getCachedWorkDetail(1), isNull);
    await CacheService.cacheWorkDetail(1, {'title': 'local'});
    await CacheService.clearWorkDetailCache();
    expect(await CacheService.getCachedWorkDetail(1), isNull);

    api.init('official-token', official);
    expect(await CacheService.getCachedWorkDetail(1), {'title': 'official'});
    expect(await CacheService.getCachedWorkTracks(1), '["official"]');
  });

  test('account metadata round-trips and legacy maps use credentials', () {
    const account = Account(
      username: '',
      password: '',
      host: 'http://localhost:8888/kiko',
      authMode: AccountAuthMode.noAuth,
      siteLabel: '家庭音声库',
    );
    final map = account.toMap();
    expect(map['authMode'], 'no_auth');
    expect(map['siteLabel'], '家庭音声库');
    expect(Account.fromMap(map), account);
    expect(account.copyWith(siteLabel: null).siteLabel, isNull);

    final guest = account.copyWith(
      username: 'guest',
      password: 'guest',
      authMode: AccountAuthMode.guest,
    );
    expect(guest.toMap()['authMode'], 'guest');
    expect(Account.fromMap(guest.toMap()), guest);

    final legacy = Map<String, dynamic>.of(map)
      ..remove('authMode')
      ..remove('siteLabel');
    expect(Account.fromMap(legacy).authMode, AccountAuthMode.credentials);
    expect(Account.fromMap(legacy).siteLabel, isNull);
  });
}
