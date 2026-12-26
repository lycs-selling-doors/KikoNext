import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/src/models/audio_track.dart';
import 'package:kikoeru_flutter/src/models/local_asr_models.dart';
import 'package:kikoeru_flutter/src/models/story_chapter.dart';
import 'package:kikoeru_flutter/src/models/work.dart';
import 'package:kikoeru_flutter/src/models/work_private_note.dart';
import 'package:kikoeru_flutter/src/services/update_service.dart';
import 'package:kikoeru_flutter/src/services/work_audio_collector.dart';
import 'package:kikoeru_flutter/src/services/work_notes_service.dart';
import 'package:kikoeru_flutter/src/utils/kiko_next_palette.dart';
import 'package:kikoeru_flutter/src/widgets/player/story_timeline_seekbar.dart';
import 'package:kikoeru_flutter/src/widgets/whole_work_asr_sheet.dart';

void main() {
  group('UpdateService flavor-aware version comparison', () {
    test('treats -cpu and -nano suffixes as equal to base release version', () {
      expect(UpdateService.compareVersions('0.2.1-cpu', '0.2.1'), 0);
      expect(UpdateService.compareVersions('0.2.1-snapdragon', '0.2.1'), 0);
      expect(UpdateService.compareVersions('0.2.1-nano', '0.2.1'), 0);
      expect(UpdateService.compareVersions('0.2.1-cpu', '0.2.2'), -1);
      expect(UpdateService.compareVersions('0.2.2-cpu', '0.2.1'), 1);
      expect(UpdateService.compareVersions('0.2.1-rc.1', '0.2.1'), -1);
    });
  });

  group('LocalAsrJob display sorting', () {
    LocalAsrJob job(
      String id,
      String stage, {
      required int created,
      required int updated,
    }) => LocalAsrJob(
      jobId: id,
      trackId: id,
      trackTitle: id,
      stage: stage,
      progress: 0,
      completedClips: 0,
      totalClips: 0,
      createdAtMs: created,
      updatedAtMs: updated,
    );

    test('pins running jobs to top, queued FIFO next, finished newest-first', () {
      final jobs = [
        job('done-old', 'completed', created: 100, updated: 150),
        job('queued-2', 'queued', created: 300, updated: 300),
        job('done-new', 'completed', created: 200, updated: 450),
        job('running', 'transcribing', created: 250, updated: 500),
        job('queued-1', 'queued', created: 260, updated: 260),
        job('paused', 'paused', created: 220, updated: 400),
      ];

      final sorted = LocalAsrJob.sortForDisplay(jobs);
      expect(sorted.map((j) => j.jobId).toList(), [
        'running',
        'queued-1',
        'queued-2',
        'paused',
        'done-new',
        'done-old',
      ]);
    });
  });

  group('StoryChapterSet parsing and lookup', () {
    test('parses fenced JSON and resolves active chapter by playback time', () {
      const raw = '''
```json
[
  {"time": "00:00", "title": "序幕寒暄", "summary": "轻声问候", "mood": "序幕"},
  {"time": "06:15", "title": "左耳掏耳", "summary": "温柔掏耳互动", "mood": "耳边"},
  {"time": "18:40", "title": "轻声哄睡", "summary": "放缓语速助眠", "mood": "助眠"}
]
```
''';
      final chapters = StoryChapterSet.parseLlmOutput(
        raw,
        maxDurationMs: 25 * 60 * 1000,
      );
      expect(chapters.length, 3);
      expect(chapters[1].startMs, 375000);
      expect(chapters[1].title, '左耳掏耳');

      final set = StoryChapterSet(
        trackKey: 'k',
        trackTitle: 't',
        generatedAtMs: 0,
        chapters: chapters,
      );
      expect(set.chapterAt(const Duration(minutes: 2))?.title, '序幕寒暄');
      expect(set.chapterAt(const Duration(minutes: 10))?.title, '左耳掏耳');
      expect(set.chapterAt(const Duration(minutes: 20))?.title, '轻声哄睡');
    });

    test('falls back to timestamped lines when LLM skips JSON', () {
      const raw = '00:00 开场 - 轻轻打招呼\n05:30 耳边低语 - 贴近耳边说话';
      final chapters = StoryChapterSet.parseLlmOutput(raw);
      expect(chapters.length, 2);
      expect(chapters[1].startMs, 330000);
      expect(chapters[1].summary, '贴近耳边说话');
    });
  });

  group('StoryTimelineSeekbar chapter dots and floating knowledge card', () {
    const sampleChapters = [
      StoryChapter(
        startMs: 0,
        title: '序幕问候',
        summary: '温柔开场，确认耳机左右声道',
        mood: '序幕',
      ),
      StoryChapter(
        startMs: 300000,
        title: '左耳轻声掏耳',
        summary: '贴近左耳轻柔掏耳与吹气',
        mood: '耳边',
      ),
      StoryChapter(
        startMs: 600000,
        title: '晚安哄睡',
        summary: '语速渐缓进入安眠节奏',
        mood: '助眠',
      ),
    ];

    test('snaps taps near chapter dots and resolves active chapter index', () {
      const duration = Duration(minutes: 15);
      final nearest = StoryTimelineSeekbar.findNearestChapter(
        sampleChapters,
        duration,
        0.34, // ~05:06, near 05:00 (0.333)
      );
      expect(nearest?.title, '左耳轻声掏耳');
      expect(
        StoryTimelineSeekbar.chapterIndexAt(sampleChapters, 320000),
        1,
      );
      expect(
        StoryTimelineSeekbar.findNearestChapter(
          sampleChapters,
          duration,
          0.52, // far from any chapter dot
        ),
        isNull,
      );
    });

    testWidgets(
      'keeps normal UI clean (dots-only), snaps tap near dot, and shows floating knowledge card only while dragging',
      (tester) async {
        var value = 0.05;
        var dragging = false;
        double? committedValue;
        const duration = Duration(minutes: 15);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark().copyWith(
              extensions: const [KikoNextPalette.dark],
            ),
            home: Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      final displayPos = Duration(
                        milliseconds: (value * duration.inMilliseconds).round(),
                      );
                      return StoryTimelineSeekbar(
                        chapters: sampleChapters,
                        value: value,
                        duration: duration,
                        displayPosition: displayPos,
                        isDragging: dragging,
                        onChangeStart: (v) => setState(() {
                          dragging = true;
                          value = v;
                        }),
                        onChanged: (v) => setState(() => value = v),
                        onChangeEnd: (v) => setState(() {
                          dragging = false;
                          value = v;
                          committedValue = v;
                        }),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        // No permanent chapter pill / prev-next jump buttons shown during normal playback.
        expect(find.textContaining('剧情'), findsNothing);
        expect(find.byTooltip('下一章'), findsNothing);
        expect(
          find.byKey(const ValueKey('story_scrub_knowledge_card')),
          findsNothing,
        );

        // Tapping near chapter 2 dot (1/3 of track) magnetically snaps to exact chapter start.
        final sliderFinder = find.byType(Slider);
        final rect = tester.getRect(sliderFinder);
        final trackLeft = rect.left + 14;
        final trackWidth = rect.width - 28;
        await tester.tapAt(Offset(trackLeft + trackWidth * 0.34, rect.center.dy));
        await tester.pumpAndSettle();
        expect(committedValue, closeTo(300000 / duration.inMilliseconds, 0.002));

        // Start dragging the seekbar -> floating knowledge card appears.
        final gesture = await tester.startGesture(
          Offset(trackLeft + trackWidth * 0.40, rect.center.dy),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('story_scrub_knowledge_card')),
          findsOneWidget,
        );
        expect(find.text('贴近左耳轻柔掏耳与吹气'), findsOneWidget);
        expect(find.text('第 2/3 章'), findsOneWidget);

        // Drag into chapter 3 -> floating card updates live.
        await gesture.moveTo(
          Offset(trackLeft + trackWidth * 0.80, rect.center.dy),
        );
        await tester.pump();
        expect(find.text('晚安哄睡'), findsOneWidget);
        expect(find.text('第 3/3 章'), findsOneWidget);

        // Release finger -> floating card dismisses cleanly.
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('story_scrub_knowledge_card')),
          findsNothing,
        );
      },
    );

    testWidgets('does not show floating card while dragging without chapters', (
      tester,
    ) async {
      var value = 0.2;
      var dragging = false;
      const duration = Duration(minutes: 10);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            extensions: const [KikoNextPalette.dark],
          ),
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) => StoryTimelineSeekbar(
                  chapters: const [],
                  value: value,
                  duration: duration,
                  displayPosition: Duration(
                    milliseconds: (value * duration.inMilliseconds).round(),
                  ),
                  isDragging: dragging,
                  onChangeStart: (v) => setState(() {
                    dragging = true;
                    value = v;
                  }),
                  onChanged: (v) => setState(() => value = v),
                  onChangeEnd: (v) => setState(() {
                    dragging = false;
                    value = v;
                  }),
                ),
              ),
            ),
          ),
        ),
      );

      final rect = tester.getRect(find.byType(Slider));
      final gesture = await tester.startGesture(rect.center);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('story_scrub_knowledge_card')),
        findsNothing,
      );
      await gesture.up();
      await tester.pumpAndSettle();
    });
  });

  group('WorkNotesService persistence', () {
    test('round-trips private memos, tags, and timestamp bookmarks', () async {
      final dir = Directory.systemTemp.createTempSync('work-notes-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final service = WorkNotesService(directoryProvider: () async => dir);
      await service.saveAll({
        123456: const WorkPrivateNote(
          workId: 123456,
          memo: '适合睡前听',
          tags: ['助眠神作', '掏耳必听'],
          bookmarks: [
            TimestampBookmark(
              id: 'b1',
              trackId: 't1',
              trackTitle: 'Track01.wav',
              positionMs: 185000,
              note: '左耳开始',
              createdAtMs: 1000,
            ),
          ],
          updatedAtMs: 2000,
        ),
      });

      final loaded = await service.loadAll();
      expect(loaded[123456]?.memo, '适合睡前听');
      expect(loaded[123456]?.tags, ['助眠神作', '掏耳必听']);
      expect(loaded[123456]?.bookmarks.single.positionMs, 185000);
    });
  });

  group('WholeWorkAsrSheet pagination', () {
    testWidgets('paginates long track lists and switches pages cleanly', (
      tester,
    ) async {
      final items = List.generate(
        18,
        (i) => WorkAudioItem(
          track: AudioTrack(
            id: 't$i',
            url: 'https://example.com/$i.wav',
            title: 'Track_${(i + 1).toString().padLeft(2, '0')}.wav',
            workId: 99,
          ),
          folderPath: 'WAV',
          outputBaseName: 'Track_${i + 1}',
          isLocal: false,
          hasSubtitle: false,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData.dark().copyWith(
              extensions: const [KikoNextPalette.dark],
            ),
            home: Scaffold(
              body: WholeWorkAsrSheet(
                work: const Work(id: 99, title: 'Long Work'),
                items: items,
                pageSize: 8,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 / 3'), findsOneWidget);
      expect(find.text('Track_01.wav'), findsOneWidget);
      expect(find.text('Track_09.wav'), findsNothing);

      await tester.tap(find.text('下一页'));
      await tester.pumpAndSettle();

      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.text('Track_09.wav'), findsOneWidget);
      expect(find.text('Track_01.wav'), findsNothing);
    });
  });
}
