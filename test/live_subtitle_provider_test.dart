import 'dart:async';
import 'dart:io';
import 'package:kikoeru_flutter/src/services/live_archive.dart';
import 'package:kikoeru_flutter/src/models/lyric.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:kikoeru_flutter/src/providers/auth_provider.dart';
import 'package:kikoeru_flutter/src/providers/local_asr_provider.dart';
import 'package:kikoeru_flutter/src/services/storage_service.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:kikoeru_flutter/src/widgets/player/lyric_display_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/src/models/audio_track.dart';
import 'package:kikoeru_flutter/src/models/local_asr_models.dart';
import 'package:kikoeru_flutter/src/providers/audio_provider.dart';
import 'package:kikoeru_flutter/src/providers/live_subtitle_provider.dart';
import 'package:kikoeru_flutter/src/services/deepseek_live.dart';
import 'package:kikoeru_flutter/src/services/local_asr_service.dart';

class _Asr extends Fake implements LocalAsrService {
  final updates = StreamController<Map<Object?, Object?>>.broadcast(sync: true);
  final windows = <String, int>{};
  final cancelled = <String>[];
  final ended = <String>[];
  @override
  Future<void> endPreview(String jobId) async {
    ended.add(jobId);
  }

  @override
  Stream<Map<Object?, Object?>> get events => updates.stream;
  @override
  Future<bool> cancelJob(String jobId) async {
    cancelled.add(jobId);
    return true;
  }

  @override
  Future<LocalAsrJob> enqueueTranscription({
    required String jobId,
    String? workId,
    required String trackId,
    required String trackTitle,
    required String sourceType,
    required String sourcePathOrUrl,
    Map<String, String>? headers,
    required String outputDir,
    required String outputBaseName,
    String? outputBaseNameOverride,
    int? previewMs,
  }) async {
    windows[jobId] = previewMs!;
    return LocalAsrJob.fromMap({'jobId': jobId, 'stage': 'queued'});
  }

  void cue(String job, String text, int start) => updates.add({
    'type': 'live_cue',
    'jobId': job,
    'text': text,
    'startMs': start,
    'endMs': start + 500,
  });
}

class _Client extends DeepSeekLive {
  _Client(this.calls) : super('');
  final List<List<int>> calls;
  @override
  Stream<(int, VerifiedCue)> translate(
    Map<int, String> cues, {
    List<String> context = const [],
  }) async* {
    calls.add(cues.keys.toList());
    if (calls.length == 1) {
      yield (1, const VerifiedCue('傘を差して', '撑伞', 0.1));
    } else {
      yield (2, const VerifiedCue('来ない', '不来', 0.8));
    }
  }
}

class _MemoryArchive extends Fake implements LiveArchive {
  final saved = <SavedCue>[];
  @override
  Future<List<SavedCue>> read(AudioTrack track) async => saved;
  @override
  Future<void> append(AudioTrack track, SavedCue cue) async {}
}

class _Unavailable extends DeepSeekLive {
  _Unavailable() : super('');
  int calls = 0;
  @override
  Stream<(int, VerifiedCue)> translate(
    Map<int, String> cues, {
    List<String> context = const [],
  }) async* {
    calls++;
    if (calls == 1) throw const HttpException('HTTP 429');
    if (calls == 2) throw const HttpException('HTTP 503');
    throw const SocketException('offline');
  }
}

ProviderContainer _container(
  _Asr asr,
  LiveArchive archive,
  DeepSeekLive Function(String) client,
) {
  final container = ProviderContainer(
    overrides: [
      liveArchiveProvider.overrideWithValue(archive),
      liveSubtitleProvider.overrideWith(
        (ref) => LiveSubtitles(ref, asr: asr, createClient: client),
      ),
      positionProvider.overrideWith((_) => Stream.value(Duration.zero)),
      durationProvider.overrideWith(
        (_) => Stream.value(const Duration(minutes: 2)),
      ),
      isPlayingProvider.overrideWithValue(false),
    ],
  );
  addTearDown(asr.updates.close);
  addTearDown(container.dispose);
  return container;
}

void main() {
  const track = AudioTrack(id: 'test', title: 'a', url: '/test.wav');
  test('ASR sends proxy cookies and bearer only to exact origin', () async {
    final dir = await Directory.systemTemp.createTemp('cookie-test');
    addTearDown(() => dir.delete(recursive: true));
    Hive.init(dir.path);
    addTearDown(Hive.close);
    SharedPreferences.setMockInitialValues({'server_cookie': 'proxy=yes'});
    await StorageService.init();
    const auth = AuthState(host: 'https://audio.example/api', token: 'secret');
    expect(asrHeaders(Uri.parse('https://audio.example:443/a'), auth), {
      'Cookie': 'proxy=yes',
      'Authorization': 'Bearer secret',
    });
    expect(
      asrHeaders(
        Uri.parse('https://audio.example/a'),
        const AuthState(host: 'https://audio.example'),
      ),
      {'Cookie': 'proxy=yes'},
    );
    for (final url in [
      'https://cdn.example/a',
      'http://audio.example/a',
      'https://audio.example:8443/a',
      '/local',
    ]) {
      expect(asrHeaders(Uri.parse(url), auth), isNull);
    }
  });

  testWidgets(
    'transient retries back off for 1, 2, 4 seconds and cancel on seek and stop',
    (tester) async {
      final asr = _Asr();
      final client = _Unavailable();
      final container = _container(asr, _MemoryArchive(), (_) => client);
      final controller = container.read(liveSubtitleProvider.notifier);
      await controller.start(track, 'key', batchSize: 1);
      asr.cue(asr.windows.keys.last, 'cue', 0);
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.pump(Duration(milliseconds: (1000 << i) - 1));
        expect(client.calls, i + 1);
        await tester.pump(const Duration(milliseconds: 1));
        expect(client.calls, i + 2);
      }
      await tester.pump(const Duration(seconds: 10));
      expect(client.calls, 4);
      asr.cue(asr.windows.keys.last, 'next', 500);
      await tester.pump();
      controller.position(65000);
      await tester.pump(const Duration(seconds: 2));
      expect(client.calls, 5);
      asr.cue(asr.windows.keys.last, 'last', 500);
      await tester.pump();
      controller.stop();
      await tester.pump(const Duration(seconds: 2));
      expect(client.calls, 6);
    },
  );

  test('missing window advance fails locally and detaches listener', () async {
    final asr = _Asr();
    final container = _container(asr, _MemoryArchive(), (_) => _Client([]));
    final controller = container.read(liveSubtitleProvider.notifier);
    await controller.start(track, '');
    asr.updates.add({
      'type': 'live_window',
      'stage': 'completed',
      'jobId': asr.windows.keys.single,
      'advanceMs': null,
    });
    expect(asr.updates.hasListener, isFalse);
    expect(container.read(liveSubtitleProvider)!.status, '无法继续读取音频 · 0 句');
  });

  test(
    'archive and seek preserve both stereo cues without repeat billing',
    () async {
      final dir = await Directory.systemTemp.createTemp('live-seek');
      addTearDown(() => dir.delete(recursive: true));
      final archive = LiveArchive(directory: dir);
      final cue = SavedCue(
        LyricLine(
          startTime: Duration.zero,
          endTime: const Duration(milliseconds: 500),
          text: 'left',
        ),
        const VerifiedCue('左', '左', 1),
      );
      await archive.append(track, cue);
      final file = dir.listSync(recursive: true).whereType<File>().single;
      final size = await file.length();
      await archive.append(track, SavedCue(cue.raw));
      expect(await file.length(), size);
      final asr = _Asr();
      final calls = <List<int>>[];
      final container = _container(asr, archive, (_) => _Client(calls));
      final controller = container.read(liveSubtitleProvider.notifier);
      await controller.start(track, 'key', batchSize: 1);
      expect(container.read(liveSubtitleProvider)!.rows.single.result!.ja, '左');
      void stereo() {
        asr.cue(asr.windows.keys.last, 'left', 0);
        asr.cue(asr.windows.keys.last, 'right', 0);
      }

      stereo();
      await Future<void>.delayed(Duration.zero);
      controller.position(65000);
      controller.position(0);
      stereo();
      await Future<void>.delayed(Duration.zero);
      expect(calls, [
        [1],
      ]);
      expect(container.read(liveSubtitleProvider)!.rows, hasLength(2));
      expect((await archive.read(track)).map((r) => r.raw.text), [
        'left',
        'right',
      ]);
      await archive.delete(track);
      expect(await archive.read(track), isEmpty);
    },
  );

  test(
    'archive survives reopen, merges retries, isolates tracks and exports plain VTT',
    () async {
      final dir = await Directory.systemTemp.createTemp('live-archive');
      addTearDown(() => dir.delete(recursive: true));
      const a = AudioTrack(id: 'a', title: 'a', url: '/a.wav');
      const b = AudioTrack(id: 'b', title: 'b', url: '/b.wav');
      final raw = LyricLine(
        startTime: Duration.zero,
        endTime: const Duration(seconds: 2),
        text: '錯',
      );
      final archive = LiveArchive(directory: dir);
      final writes = [
        archive.append(a, SavedCue(raw)),
        archive.append(a, SavedCue(raw, const VerifiedCue('八時', '9点', 0.02))),
        archive.append(a, SavedCue(raw)),
        archive.append(
          a,
          SavedCue(raw.copyWith(startTime: const Duration(milliseconds: 1000))),
        ),
      ];
      await Future.wait(writes);
      final reopened = LiveArchive(directory: dir);
      expect(await reopened.read(b), isEmpty);
      final rows = await reopened.read(a);
      expect(rows.length, 2);
      expect(rows.first.result!.confidence, 0.02);
      expect(rows.first.raw.text, '錯');
      expect(
        LiveArchive.vtt(rows),
        contains('00:00:00.000 --> 00:00:02.000\n八時\n9点'),
      );
      expect(LiveArchive.vtt(rows), isNot(contains('0.02')));
    },
  );

  testWidgets('streamed updates preserve the viewport and active row', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const track = AudioTrack(id: 'a', title: 'a', url: '/local.wav');
    final asr = _Asr();
    final container = ProviderContainer(
      overrides: [
        liveArchiveProvider.overrideWithValue(_MemoryArchive()),
        liveSubtitleProvider.overrideWith(
          (ref) =>
              LiveSubtitles(ref, asr: asr, createClient: (_) => _Client([])),
        ),
        currentTrackProvider.overrideWith((ref) => Stream.value(track)),
        positionProvider.overrideWith((ref) => Stream.value(Duration.zero)),
        durationProvider.overrideWith(
          (ref) => Stream.value(const Duration(minutes: 2)),
        ),
        isPlayingProvider.overrideWithValue(false),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(liveSubtitleProvider.notifier);
    await controller.start(track, 'test', batchSize: 2);
    final job = asr.windows.keys.single;
    asr.cue(job, '傘を挿して', 0);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: FullLyricDisplay(isPortrait: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final viewport = tester.element(find.byType(CustomScrollView));
    final center = tester.getCenter(find.text('傘を挿して')).dy;
    asr.cue(job, '来ない', 1000);
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(CustomScrollView)), same(viewport));
    expect(tester.getCenter(find.text('傘を差して\n撑伞')).dy, closeTo(center, 1));
    controller.stop();
    await tester.pumpWidget(const SizedBox());
    await asr.updates.close();
  });

  test(
    'window boundary, selective retry, seek cancellation and stale events',
    () async {
      final asr = _Asr();
      final calls = <List<int>>[];
      final container = ProviderContainer(
        overrides: [
          liveArchiveProvider.overrideWithValue(_MemoryArchive()),
          liveSubtitleProvider.overrideWith(
            (ref) => LiveSubtitles(
              ref,
              asr: asr,
              createClient: (_) => _Client(calls),
            ),
          ),
          positionProvider.overrideWith((_) => Stream.value(Duration.zero)),
          durationProvider.overrideWith(
            (_) => Stream.value(const Duration(minutes: 2)),
          ),
          isPlayingProvider.overrideWithValue(false),
        ],
      );
      addTearDown(asr.updates.close);
      addTearDown(container.dispose);
      final controller = container.read(liveSubtitleProvider.notifier);
      const track = AudioTrack(id: 'a', title: 'a', url: '/local.wav');
      await controller.start(track, 'test');
      final first = asr.windows.keys.single;
      asr.cue(first, '傘を挿して', 0);
      asr.cue(first, '来ない', 1000);
      expect(container.read(liveSubtitleProvider)!.lyrics.last.text, '来ない');
      asr.updates.add({
        'type': 'live_window',
        'jobId': first,
        'stage': 'completed',
        'advanceMs': 30000,
      });
      await Future<void>.delayed(Duration.zero);
      expect(calls, [
        [1, 2],
        [2],
      ]);
      final lines = container.read(liveSubtitleProvider)!.lyrics;
      expect(lines.first.text, '傘を差して\n撑伞');
      expect(lines.last.text, '来ない\n不来');
      expect(asr.windows.values, [0]);
      controller.position(500);
      final second = asr.windows.keys.last;
      controller.position(65000);
      expect(asr.windows.values, [0, 30000, 65000]);
      expect(asr.cancelled, contains(second));
      asr.cue(second, '旧', 1000);
      asr.cue(asr.windows.keys.last, '新', 1000);
      expect(
        container.read(liveSubtitleProvider)!.lyrics.last.startTime,
        const Duration(seconds: 66),
      );
      controller.trackChanged(null);
      await controller.start(track, '');
      asr.cue(asr.windows.keys.last, 'ローカル', 0);
      expect(container.read(liveSubtitleProvider)!.lyrics.single.text, 'ローカル');
      expect(calls.length, 2);
      final last = asr.windows.keys.last;
      asr.updates.add({
        'type': 'live_window',
        'jobId': last,
        'stage': 'completed',
        'advanceMs': 30000,
      });
      expect(asr.ended, isNot(contains(last)));
      controller.trackChanged(null);
      expect(asr.ended.last, last);
      expect(container.read(liveSubtitleProvider), isNull);
    },
  );
}
