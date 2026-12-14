import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/l10n/app_localizations.dart';
import 'package:kikoeru_flutter/src/models/audio_track.dart';
import 'package:kikoeru_flutter/src/models/local_asr_models.dart';
import 'package:kikoeru_flutter/src/models/lyric.dart';
import 'package:kikoeru_flutter/src/providers/audio_provider.dart';
import 'package:kikoeru_flutter/src/providers/live_subtitle_provider.dart';
import 'package:kikoeru_flutter/src/services/live_archive.dart';
import 'package:kikoeru_flutter/src/providers/local_asr_provider.dart';
import 'package:kikoeru_flutter/src/providers/lyric_provider.dart';
import 'package:kikoeru_flutter/src/services/translation_service.dart';
import 'package:kikoeru_flutter/src/widgets/mini_player.dart';
import 'package:kikoeru_flutter/src/widgets/player/lyric_display_widget.dart';
import 'package:kikoeru_flutter/src/widgets/player/lyric_search_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

LyricLine cue(int seconds, String text) => LyricLine(
  startTime: Duration(seconds: seconds),
  endTime: Duration(seconds: seconds + 1),
  text: text,
);

Widget app(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: S.localizationsDelegates,
  supportedLocales: S.supportedLocales,
  home: Scaffold(body: child),
);

void main() {
  test(
    'archive selection follows the track and restores ordinary lyrics',
    () async {
      SharedPreferences.setMockInitialValues({});
      const track = AudioTrack(id: 'a', title: 'a', url: '/a.wav');
      const other = AudioTrack(id: 'a', title: 'b', url: '/b.wav');
      final tracks = StreamController<AudioTrack?>();
      addTearDown(tracks.close);
      final container = ProviderContainer(
        overrides: [
          currentTrackProvider.overrideWith((_) => tracks.stream),
          positionProvider.overrideWith((_) => Stream.value(Duration.zero)),
          isPlayingProvider.overrideWithValue(false),
          savedLiveProvider.overrideWith(
            (_, track) async => [SavedCue(cue(0, 'saved ${track.title}'))],
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(currentLyricTextProvider, (_, next) {});
      container.read(lyricControllerProvider.notifier).applyPolishedLyrics([
        cue(0, 'original'),
      ]);
      tracks.add(track);
      await container.read(currentTrackProvider.future);
      await container.read(positionProvider.future);
      expect(container.read(currentLyricTextProvider), 'original');
      container.read(archiveChoiceProvider(track).notifier).state = true;
      await container.read(savedLiveProvider(track).future);
      expect(container.read(currentLyricTextProvider), 'saved a');
      container.read(archiveChoiceProvider(track).notifier).state = false;
      expect(container.read(currentLyricTextProvider), 'original');
      tracks.add(other);
      await Future<void>.delayed(Duration.zero);
      container.read(archiveChoiceProvider(other).notifier).state = true;
      await container.read(savedLiveProvider(other).future);
      expect(container.read(currentLyricTextProvider), 'saved b');
    },
  );

  testWidgets('MiniPlayer shows unified cues even without ordinary lyrics', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const track = AudioTrack(id: 'a', title: 'a', url: '/a.wav');
    final rows = StateProvider<List<SavedCue>?>(
      (_) => [SavedCue(cue(0, 'live'))],
    );
    final container = ProviderContainer(
      overrides: [
        displayedLiveRowsProvider.overrideWith((ref) => ref.watch(rows)),
        lyricAutoLoaderProvider.overrideWith((_) {}),
        currentTrackProvider.overrideWith((_) => Stream.value(track)),
        positionProvider.overrideWith((_) => Stream.value(Duration.zero)),
        durationProvider.overrideWith(
          (_) => Stream.value(const Duration(minutes: 1)),
        ),
        isPlayingProvider.overrideWithValue(true),
        isTrackLoadingProvider.overrideWith((_) => Stream.value(false)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: app(const MiniPlayer()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('live'), findsOneWidget);
    container.read(rows.notifier).state = [SavedCue(cue(0, 'archive\n译文'))];
    await tester.pump();
    expect(find.text('archive · 译文'), findsOneWidget);
    container.read(rows.notifier).state = null;
    await tester.pump();
    expect(find.text('archive · 译文'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('free translation retries never select the paid engine', () {
    for (final source in ['google', 'youdao', 'microsoft']) {
      expect(
        TranslationService.translationOrder(source),
        isNot(contains('llm')),
      );
    }
    expect(TranslationService.translationOrder('llm').first, 'llm');
  });

  test(
    'current text and search follow live insertions, translations and stop',
    () async {
      SharedPreferences.setMockInitialValues({});
      const track = AudioTrack(id: 'a', title: 'a', url: '/a');
      final rows = StateProvider<List<SavedCue>?>(
        (_) => [SavedCue(cue(2, 'live'))],
      );
      final container = ProviderContainer(
        overrides: [
          displayedLiveRowsProvider.overrideWith((ref) => ref.watch(rows)),
          currentTrackProvider.overrideWith((_) => Stream.value(track)),
          positionProvider.overrideWith(
            (_) => Stream.value(const Duration(seconds: 2)),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(lyricControllerProvider.notifier).applyPolishedLyrics([
        cue(2, 'original'),
      ]);
      await container.read(positionProvider.future);
      final snapshot = container.read(playerLyricsProvider);
      expect(container.read(currentLyricTextProvider), 'live');
      container.read(rows.notifier).state = [
        SavedCue(cue(0, 'early')),
        SavedCue(cue(2, 'translated')),
      ];
      final current = container.read(playerLyricsProvider);
      expect(
        current.resolveSearchHit(snapshot, 0, null),
        const Duration(seconds: 2),
      );
      expect(
        current.resolveSearchHit(snapshot, 0, const Duration(seconds: 1)),
        isNull,
      );
      expect(container.read(currentLyricTextProvider), 'translated');
      container.read(rows.notifier).state = [SavedCue(cue(1, 'archive'))];
      expect(
        container
            .read(playerLyricsProvider)
            .resolveSearchHit(snapshot, 0, null),
        isNull,
      );
      container.read(rows.notifier).state = null;
      expect(container.read(currentLyricTextProvider), 'original');
    },
  );

  test('translation cache ignores echoes, errors and collapsed lines', () {
    expect(TranslationService.isCacheable('a', 'a '), isFalse);
    expect(TranslationService.isCacheable('a', 'Error: 500'), isFalse);
    expect(TranslationService.isCacheable('a\nb', '一二'), isFalse);
    expect(TranslationService.isCacheable('a\nb', '一\n二'), isTrue);
  });

  test('rejects invalid subtitle output before saving a timed file', () {
    const rows = ['a', 'b'];
    expect(alignTranslatedCues(rows, '一\r\n二\r\n'), ['一', '二']);
    for (final invalid in ['a\nb', '一', '一\n二\n三', '一\n ']) {
      expect(() => alignTranslatedCues(rows, invalid), throwsFormatException);
    }
  });

  test('binary lookup handles duplicates, lead-in and last cue expiry', () {
    final lines = [cue(1, 'a'), cue(2, 'b'), cue(2, 'c')];
    expect(LyricParser.indexAt([], Duration.zero), -1);
    expect(LyricParser.indexAt(lines, Duration.zero), -1);
    expect(LyricParser.indexAt(lines, const Duration(seconds: 2)), 2);
    expect(
      LyricParser.getCurrentLyric(lines, const Duration(seconds: 3)),
      isNull,
    );
  });

  test('offset is cached per state and both seek bounds are respected', () {
    final lyrics = LyricState(
      lyrics: [cue(1, 'a'), cue(6, 'b')],
      timelineOffset: const Duration(seconds: -2),
    );
    expect(identical(lyrics.displayLyrics, lyrics.displayLyrics), isTrue);
    expect(lyrics.seekTime(0, null), Duration.zero);
    expect(lyrics.seekTime(1, Duration.zero), const Duration(seconds: 4));
    final updated = lyrics.copyWith(timelineOffset: const Duration(seconds: 2));
    expect(updated.displayLyrics.first.startTime, const Duration(seconds: 3));
    expect(
      updated.seekTime(1, const Duration(seconds: 7)),
      const Duration(seconds: 7),
    );
  });

  testWidgets(
    'search finds literal original and translated text, returns source index',
    (tester) async {
      final state = LyricState(
        lyrics: [cue(0, '♪ - ♪'), cue(2, 'First [a]'), cue(3600, '風の音')],
        translatedLyrics: [
          cue(0, '♪ - ♪'),
          cue(2, 'First [a]'),
          cue(3600, 'Wind (soft)'),
        ],
        timelineOffset: const Duration(seconds: 2),
      );
      int? selected;
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selected = await showModalBottomSheet<int>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => LyricSearchSheet(lyrics: state),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsNWidgets(2));
      expect(find.text('♪ - ♪'), findsNothing);
      final input = find.byType(TextField);
      await tester.enterText(input, ' [A] ');
      await tester.pumpAndSettle();
      expect(find.text('00:04'), findsOneWidget);
      expect(find.byType(ListTile), findsOneWidget);
      await tester.enterText(input, 'missing');
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsNothing);
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsNWidgets(2));
      await tester.enterText(input, 'WIND (');
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsOneWidget);
      expect(find.text('1:00:02'), findsOneWidget);
      await tester.tap(find.text('1:00:02'));
      await tester.pumpAndSettle();
      expect(selected, 2);
    },
  );

  testWidgets('long wrapped lyrics jump both ways and follow adjacent cues', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final position = StreamController<Duration>();
    addTearDown(position.close);
    final container = ProviderContainer(
      overrides: [positionProvider.overrideWith((ref) => position.stream)],
    );
    addTearDown(container.dispose);
    container
        .read(lyricControllerProvider.notifier)
        .applyPolishedLyrics(
          List.generate(
            10000,
            (i) => cue(i, i.isEven ? 'line $i' : 'long line $i ' * 8),
          ),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: app(
          const Center(
            child: SizedBox(
              width: 380,
              height: 440,
              child: FullLyricDisplay(isPortrait: true),
            ),
          ),
        ),
      ),
    );
    void expectCentered(Finder target) {
      final center = tester.getCenter(find.byType(FullLyricDisplay));
      expect(
        tester.getCenter(target).dy,
        closeTo(center.dy, 1),
        reason: target.toString(),
      );
    }

    for (final index in [0, 1, 9876, 9877, 9876, 9875, 10, 9999, 0]) {
      position.add(Duration(seconds: index));
      await tester.pump();
      await tester.pumpAndSettle();
      final target = find.text(
        index.isEven ? 'line $index' : 'long line $index ' * 8,
      );
      expect(target.hitTestable(), findsOneWidget, reason: 'index $index');
      expectCentered(target);
      expect(find.byType(Text).evaluate().length, lessThan(40));
    }
    container.read(lyricControllerProvider.notifier).applyPolishedLyrics([
      cue(0, 'new'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('new').hitTestable(), findsOneWidget);
    expectCentered(find.text('new'));
    await tester.binding.setSurfaceSize(const Size(320, 280));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expectCentered(find.text('new'));
  });

  test('ASR matches work and track, including hashless batch paths', () {
    const track = AudioTrack(
      id: 'hash',
      title: '01.wav',
      workId: 42,
      url: 'file:///audio/dir/01.wav',
      subtitleWorkDirPath: '/audio',
    );
    LocalAsrJob job(String id) => LocalAsrJob.fromMap({
      'workId': 'RJ000042',
      'trackId': id,
      'trackTitle': '01.wav',
    });
    final state = LocalAsrState.initial().withJobs([
      job('other'),
      job('local:other/01.wav'),
      job('hash'),
      job('local:dir/01.wav'),
    ]);
    expect(state.jobForTrack(track)?.trackId, 'hash');
    expect(state.jobForTrack(track.copyWith(workId: 43)), isNull);
    expect(state.jobForTrack(track.copyWith(id: 'different')), isNull);
    final local = track.copyWith(id: track.title);
    expect(state.jobForTrack(local)?.trackId, 'local:dir/01.wav');
    expect(
      state.jobForTrack(local.copyWith(url: 'file:///audio/missing/01.wav')),
      isNull,
    );
  });

  test('ASR retains only the last three previews and clears removed jobs', () {
    var state = LocalAsrState.initial();
    for (var i = 0; i < 1000; i++) {
      state = state.withSegment(
        LocalAsrSegmentEvent.fromMap({'jobId': 'one', 'text': '$i'}),
      );
    }
    expect(state.liveSegmentsByJob['one']!.map((s) => s.text), [
      '997',
      '998',
      '999',
    ]);
    final updated = state.withJobs([]);
    expect(updated.liveSegmentsByJob, isEmpty);
    expect(state.liveSegmentsByJob['one'], hasLength(3));
  });
}
