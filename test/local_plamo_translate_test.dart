import 'dart:async';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/src/models/audio_track.dart';
import 'package:kikoeru_flutter/src/models/local_asr_models.dart';
import 'package:kikoeru_flutter/src/models/local_translate_models.dart';
import 'package:kikoeru_flutter/src/models/lyric/lyric_line.dart';
import 'package:kikoeru_flutter/src/providers/audio_provider.dart';
import 'package:kikoeru_flutter/src/providers/live_subtitle_provider.dart';
import 'package:kikoeru_flutter/src/providers/settings_provider.dart';
import 'package:kikoeru_flutter/src/services/live_archive.dart';
import 'package:kikoeru_flutter/src/services/local_asr_service.dart';
import 'package:kikoeru_flutter/src/services/local_translate_service.dart';
import 'package:kikoeru_flutter/src/services/subtitle_polish_service.dart';
import 'package:kikoeru_flutter/src/services/translation_service.dart';
import 'package:kikoeru_flutter/src/widgets/player/live_setup_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocalTranslate extends Fake implements LocalTranslateService {
  final calls = <(String text, String? prev)>[];
  int cancelledCount = 0;

  @override
  bool get isSupported => true;

  @override
  Future<LocalTranslateResult> translate(
    String text, {
    String? prevContext,
    bool? useGlossary,
  }) async {
    calls.add((text, prevContext));
    return LocalTranslateResult(
      text: '译:$text',
      matchedTerms: const [],
      latencyMs: 120,
      modelId: LocalTranslateModelEntry.model08bId,
    );
  }

  @override
  Future<void> cancelActiveTranslation() async {
    cancelledCount++;
  }
}

class _FakeAsr extends Fake implements LocalAsrService {
  final updates = StreamController<Map<Object?, Object?>>.broadcast(sync: true);
  final windows = <String, int>{};

  @override
  Stream<Map<Object?, Object?>> get events => updates.stream;

  @override
  Future<bool> cancelJob(String jobId) async => true;

  @override
  Future<void> endPreview(String jobId) async {}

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
    windows[jobId] = previewMs ?? 0;
    return LocalAsrJob.fromMap({'jobId': jobId, 'stage': 'queued'});
  }
}

class _MemoryArchive extends Fake implements LiveArchive {
  final saved = <SavedCue>[];

  @override
  Future<List<SavedCue>> read(AudioTrack track) async => const [];

  @override
  Future<void> append(AudioTrack track, SavedCue cue) async {
    saved.add(cue);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('LocalTranslateStatus parses 0.8B, 2B, runtime and glossary maps', () {
    final status = LocalTranslateStatus.fromMap({
      'models': {
        'activeModelId': LocalTranslateModelEntry.model08bId,
        'activeDisplayName': 'PLaMo 3 0.8B · ASMR V2 (Full SFT)',
        'installed': true,
        'verified': true,
        'anyInstalled': true,
        'importing': false,
        'downloading': true,
        'downloadingModelId': LocalTranslateModelEntry.model2bId,
        'downloadProgress': 0.25,
        'downloadedBytes': 385202264,
        'totalBytes': 1540809056,
        'mirrorMode': 'hf_mirror',
        'models': [
          {
            'id': LocalTranslateModelEntry.model08bId,
            'displayName': 'PLaMo 3 0.8B · ASMR V2 (Full SFT)',
            'subtitle': '393 MiB',
            'fileName': 'PLaMo-08B-ASMR-V2-Pruned32768-Q4_K_M.gguf',
            'repoPath': '/lycs-selling-doors/PLaMo-3-Translate-0.8B-ASMR-ZH-GGUF/resolve/868cf9a21bf1f4770f871e5d05d39c73c67d005c/',
            'expectedSize': 412580000,
            'expectedSha256': 'c39b',
            'recommended': true,
            'installed': true,
            'verified': true,
            'actualSize': 412580000,
            'partialBytes': 0,
          },
          {
            'id': LocalTranslateModelEntry.model2bId,
            'displayName': 'PLaMo 3 2B · ASMR V2 (QLoRA)',
            'subtitle': '1.43 GiB',
            'fileName': 'PLaMo-2B-ASMR-V2-Pruned32768-Q4_K_M.gguf',
            'repoPath': '/lycs-selling-doors/PLaMo-3-Translate-2B-ASMR-ZH-GGUF/resolve/66a611e14b624081e42d80d8909aad912dfc9d69/',
            'expectedSize': 1540809056,
            'expectedSha256': '18fa',
            'recommended': false,
            'installed': false,
            'verified': false,
            'actualSize': 0,
            'partialBytes': 385202264,
          },
        ],
      },
      'runtime': {
        'flavor': 'snapdragon',
        'runtimeLabel': 'llama.cpp b12470 · Snapdragon arm64 · CPU',
        'modelLoaded': true,
        'loadedModelId': LocalTranslateModelEntry.model08bId,
        'loadMs': 412,
        'availableProcessors': 8,
      },
      'settings': {
        'activeModelId': LocalTranslateModelEntry.model08bId,
        'glossaryEnabled': true,
        'useContext': true,
        'threads': 4,
        'idleUnloadMinutes': 5,
      },
      'glossary': {
        'ready': true,
        'version': 'v2-08b-prod-1',
        'count': 557,
        'maxTermsPerSentence': 3,
        'sha256': '8eb4',
      },
    });

    expect(status.installed, isTrue);
    expect(status.verified, isTrue);
    expect(status.downloading, isTrue);
    expect(status.downloadingModelId, LocalTranslateModelEntry.model2bId);
    expect(status.downloadProgress, closeTo(0.25, 1e-6));
    expect(status.mirrorMode, 'hf_mirror');
    expect(status.models, hasLength(2));
    expect(status.models[1].partialBytes, 385202264);
    expect(status.glossary.count, 557);
    expect(status.runtime.loadMs, 412);
    expect(status.settings.threads, 4);
  });

  test('local_plamo translationOrder stays strictly offline', () {
    expect(
      TranslationService.translationOrder(TranslationSource.localPlamo.value),
      equals({'local_plamo'}),
    );
  });

  test('TranslationService translateLongText uses rolling prevContext with local_plamo', () async {
    SharedPreferences.setMockInitialValues({
      'translation_source': TranslationSource.localPlamo.value,
    });
    final fake = _FakeLocalTranslate();
    final service = TranslationService();
    service.setLocalTranslateServiceForTest(fake);
    addTearDown(() => service.setLocalTranslateServiceForTest(null));

    final progress = <(int, int)>[];
    final out = await service.translateLongText(
      'おはよう\n\nさきいか天ないの？',
      preserveCueRows: true,
      onProgress: (c, t) => progress.add((c, t)),
    );

    expect(out, '译:おはよう\n\n译:さきいか天ないの？');
    expect(fake.calls, [
      ('おはよう', null),
      ('さきいか天ないの？', 'おはよう'),
    ]);
    expect(progress.last, (3, 3));
  });

  test('SubtitlePolishService localPlamo supports bilingualZh and naturalZh with rolling context', () async {
    final fake = _FakeLocalTranslate();
    final service = SubtitlePolishService(localTranslate: fake);
    final lines = [
      LyricLine(
        startTime: const Duration(seconds: 1),
        endTime: const Duration(seconds: 3),
        text: 'おやすみ',
      ),
      LyricLine(
        startTime: const Duration(seconds: 4),
        endTime: const Duration(seconds: 6),
        text: 'また明日ね',
      ),
    ];

    final bilingual = await service.polishLines(
      lines: lines,
      mode: SubtitlePolishMode.bilingualZh,
      engine: SubtitlePolishEngine.localPlamo,
    );
    expect(bilingual.polishedLines[0].text, 'おやすみ\n译:おやすみ');
    expect(bilingual.polishedLines[1].text, 'また明日ね\n译:また明日ね');
    expect(fake.calls, [
      ('おやすみ', null),
      ('また明日ね', 'おやすみ'),
    ]);

    fake.calls.clear();
    final zhOnly = await service.polishLines(
      lines: lines,
      mode: SubtitlePolishMode.naturalZh,
      engine: SubtitlePolishEngine.localPlamo,
    );
    expect(zhOnly.polishedLines[0].text, '译:おやすみ');
    expect(zhOnly.polishedLines[1].text, '译:また明日ね');

    expect(
      () => service.polishLines(
        lines: lines,
        mode: SubtitlePolishMode.polishJa,
        engine: SubtitlePolishEngine.localPlamo,
      ),
      throwsUnsupportedError,
    );
  });

  test('LiveSubtitles runs offline bilingual translation via localPlamo without DeepSeek key', () async {
    SharedPreferences.setMockInitialValues({});
    final asr = _FakeAsr();
    final fakeLocal = _FakeLocalTranslate();
    final archive = _MemoryArchive();
    final tempDir = await Directory.systemTemp.createTemp('kikonext-live-plamo-');
    final audioFile = File('${tempDir.path}/sample.mp3')..writeAsBytesSync([0, 1]);
    addTearDown(() async {
      await asr.updates.close();
      await tempDir.delete(recursive: true);
    });

    final container = ProviderContainer(
      overrides: [
        liveArchiveProvider.overrideWithValue(archive),
        liveSubtitleProvider.overrideWith(
          (ref) => LiveSubtitles(
            ref,
            asr: asr,
            localTranslate: fakeLocal,
            createClient: (_) => throw StateError('Cloud DeepSeek must not be called'),
          ),
        ),
        positionProvider.overrideWith((_) => Stream.value(Duration.zero)),
        durationProvider.overrideWith((_) => Stream.value(const Duration(minutes: 2))),
        isPlayingProvider.overrideWithValue(false),
      ],
    );
    addTearDown(container.dispose);

    final track = AudioTrack(id: 't1', title: 'Track 1', url: audioFile.path);
    final notifier = container.read(liveSubtitleProvider.notifier);
    await notifier.start(track, '', useLocalPlamo: true);

    final jobId = asr.windows.keys.single;
    asr.updates.add({
      'type': 'live_cue',
      'jobId': jobId,
      'text': 'こんばんは',
      'startMs': 0,
      'endMs': 800,
    });
    asr.updates.add({
      'type': 'live_cue',
      'jobId': jobId,
      'text': '夕立だね',
      'startMs': 1000,
      'endMs': 2000,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final view = container.read(liveSubtitleProvider);
    expect(view, isNotNull);
    expect(view!.rows, hasLength(2));
    expect(view.rows[0].result?.zh, '译:こんばんは');
    expect(view.rows[1].result?.zh, '译:夕立だね');
    expect(fakeLocal.calls, [
      ('こんばんは', null),
      ('夕立だね', 'こんばんは'),
    ]);

    notifier.stop();
    expect(fakeLocal.cancelledCount, greaterThan(0));
  });

  testWidgets('LiveSetupSheet defaults to local PLaMo 3 when model is installed', (
    tester,
  ) async {
    LiveSetup? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showModalBottomSheet<LiveSetup>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => const LiveSetupSheet(
                    savedKey: null,
                    model: 'Nano W8',
                    localPlamoReady: true,
                    localPlamoModelName: 'PLaMo 3 0.8B · ASMR V2 (Full SFT)',
                    localPlamoGlossaryCount: 557,
                    localPlamoGlossaryEnabled: true,
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('本地 PLaMo 3（离线）'), findsOneWidget);
    expect(find.text('开始本地随译'), findsOneWidget);
    await tester.tap(find.text('开始本地随译'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.useLocalPlamo, isTrue);
    expect(result!.key, isEmpty);
  });
}
