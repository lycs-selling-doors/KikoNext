import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/l10n/app_localizations.dart';
import 'package:kikoeru_flutter/src/models/local_asr_models.dart';
import 'package:kikoeru_flutter/src/providers/local_asr_provider.dart';
import 'package:kikoeru_flutter/src/providers/theme_provider.dart';
import 'package:kikoeru_flutter/src/screens/local_asr_screen.dart';
import 'package:kikoeru_flutter/src/screens/more_screen.dart';
import 'package:kikoeru_flutter/src/services/local_asr_service.dart';
import 'package:kikoeru_flutter/src/utils/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapWithApp(Widget child, {ThemeData? theme}) {
  return ProviderScope(
    child: MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: S.localizationsDelegates,
      supportedLocales: S.supportedLocales,
      theme: theme ?? AppTheme.darkTheme(null, ColorSchemeType.oceanBlue),
      home: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('KikoNext flat theme & palette', () {
    test('dark and light themes attach KikoNextPalette and stay flat', () {
      final dark = AppTheme.darkTheme(null, ColorSchemeType.oceanBlue);
      final light = AppTheme.lightTheme(null, ColorSchemeType.oceanBlue);

      expect(dark.extension<KikoNextPalette>(), KikoNextPalette.dark);
      expect(light.extension<KikoNextPalette>(), KikoNextPalette.light);
      expect(dark.scaffoldBackgroundColor, KikoNextPalette.dark.bg);
      expect(light.scaffoldBackgroundColor, KikoNextPalette.light.bg);
      expect(dark.appBarTheme.elevation, 0);
      expect(dark.cardTheme.elevation, 0);
      expect(light.appBarTheme.elevation, 0);
      expect(light.cardTheme.elevation, 0);
      expect(dark.splashFactory, NoSplash.splashFactory);
    });
  });

  group('LocalAsrModels & helpers', () {
    test('parses runtimeInfo, modelStatus, settings, job, and logs cleanly',
        () {
      final runtime = LocalAsrRuntimeInfo.fromMap({
        'flavor': 'snapdragon',
        'cpuOnly': false,
        'runtimeLabel': 'b12470 Hexagon HTP + CPU',
        'vadModelReady': true,
        'vadModelSha256':
            '620a53d79391c410d896f3598423725d3a63adc280e0f7b68d42c1eb36e69246',
        'supportedBackends': ['HTP0', 'CPU'],
        'activeBackend': 'HTP0',
        'activeModelId': 'qwen3-asr-0.6b-ja-anime-galgame-q8_0',
        'modelLoaded': true,
        'htpVerified': true,
        'htpProbeMessage': 'HTP0 ready (29/29 layers)',
      });
      expect(runtime.flavor, 'snapdragon');
      expect(runtime.cpuOnly, isFalse);
      expect(runtime.vadModelReady, isTrue);
      expect(runtime.supportedBackends, ['HTP0', 'CPU']);
      expect(runtime.htpVerified, isTrue);

      final modelStatus = LocalAsrModelStatus.fromMap({
        'modelId': 'qwen3-asr-0.6b-ja-anime-galgame-q8_0',
        'displayName': 'Qwen3-ASR-0.6B-JA-Anime-Galgame (Q8_0)',
        'installed': true,
        'downloading': false,
        'downloadProgress': 1.0,
        'downloadedBytes': 853837568,
        'totalBytes': 853837568,
        'mainFile': {
          'name': 'Qwen3-ASR-0.6B-JA-Anime-Galgame.Q8_0.gguf',
          'size': 639444224,
          'sha256':
              'ee51bec821198866c6ccff88af6d949e2b15a97ede0690064aed41efe14bc1fd',
          'installed': true,
        },
        'mmprojFile': {
          'name': 'Qwen3-ASR-0.6B-JA-Anime-Galgame.mmproj-Q8_0.gguf',
          'size': 214393344,
          'sha256':
              '5bd069c09f60f089377dd7efcdf940ad50509ae4c527b062aac7ce83b4d19d74',
          'installed': true,
        },
        'mirrorMode': 'hf-mirror',
      });
      expect(modelStatus.installed, isTrue);
      expect(modelStatus.mainFile.size, 639444224);
      expect(modelStatus.mmprojFile.size, 214393344);
      expect(modelStatus.mirrorMode, 'hf-mirror');

      const settings = LocalAsrSettings();
      final updated = settings.copyWith(
        backendMode: 'cpu_only',
        performancePreset: 'full_speed',
        rtfWatchdogEnabled: false,
        rtfManualLimit: 1.5,
      );
      final roundTrip = LocalAsrSettings.fromMap(updated.toMap());
      expect(roundTrip.backendMode, 'cpu_only');
      expect(roundTrip.performancePreset, 'full_speed');
      expect(roundTrip.rtfWatchdogEnabled, isFalse);
      expect(roundTrip.rtfManualLimit, 1.5);

      final job = LocalAsrJob.fromMap({
        'jobId': 'job-1',
        'workId': '1672851',
        'trackId': 'track-1',
        'trackTitle': '01.弱点克服ゲーム.wav',
        'stage': 'transcribing',
        'progress': 0.5,
        'completedClips': 10,
        'totalClips': 20,
        'latestRtf': 0.27,
        'avgRtf': 0.29,
        'backend': 'HTP0',
        'createdAtMs': 1000,
        'updatedAtMs': 2000,
      });
      expect(job.isActive, isTrue);
      expect(job.isCompleted, isFalse);
      expect(job.backend, 'HTP0');

      final selfTest = LocalAsrSelfTestResult.fromMap({
        'ok': true,
        'backend': 'HTP0',
        'offloadedLayers': 29,
        'totalLayers': 29,
        'loadMs': 412,
        'message': 'OK',
      });
      expect(selfTest.ok, isTrue);
      expect(selfTest.offloadedLayers, 29);

      final log = LocalAsrLogEntry.fromMap({
        'timestampMs': 12345,
        'level': 'INFO',
        'component': 'V3CrnnVad',
        'message': '205 segments emitted',
      });
      expect(log.component, 'V3CrnnVad');
    });

    test('formatWorkFolderId and sanitizeOutputBaseName handle edge cases', () {
      expect(LocalAsrService.formatWorkFolderId(123), 'RJ000123');
      expect(LocalAsrService.formatWorkFolderId(1672851), 'RJ1672851');
      expect(
        LocalAsrService.sanitizeOutputBaseName('01.弱点克服:游戏?.wav'),
        '01.弱点克服_游戏_',
      );
      expect(LocalAsrService.sanitizeOutputBaseName('   '), 'kikonext_subtitle');
    });

    test('LocalAsrState activeJob and jobForTrack behave predictably', () {
      const doneJob = LocalAsrJob(
        jobId: 'j1',
        trackId: 't1',
        trackTitle: 'a.wav',
        stage: 'completed',
        progress: 1.0,
        completedClips: 4,
        totalClips: 4,
        createdAtMs: 1,
        updatedAtMs: 2,
      );
      const active = LocalAsrJob(
        jobId: 'j2',
        trackId: 't2',
        trackTitle: 'b.wav',
        stage: 'vad_segmenting',
        progress: 0.2,
        completedClips: 1,
        totalClips: 5,
        createdAtMs: 3,
        updatedAtMs: 4,
      );
      const state = LocalAsrState(
        runtimeInfo: LocalAsrRuntimeInfo(
          flavor: 'cpu',
          cpuOnly: true,
          runtimeLabel: 'CPU',
          vadModelReady: true,
          vadModelSha256: 'abc',
          supportedBackends: ['CPU'],
          modelLoaded: false,
          htpVerified: false,
        ),
        modelStatus: LocalAsrModelStatus(
          modelId: 'id',
          displayName: 'name',
          installed: false,
          downloading: false,
          downloadProgress: 0,
          downloadedBytes: 0,
          totalBytes: 0,
          mainFile:
              LocalAsrFileInfo(name: 'a', size: 1, sha256: 's', installed: false),
          mmprojFile:
              LocalAsrFileInfo(name: 'b', size: 1, sha256: 's', installed: false),
          mirrorMode: 'huggingface',
        ),
        settings: LocalAsrSettings(),
        jobs: [doneJob, active],
      );
      expect(state.activeJob?.jobId, 'j2');
      expect(state.jobForTrack('t1')?.stage, 'completed');
      expect(state.jobForTrack('missing'), isNull);
    });
  });

  group('KikoNext screens smoke tests', () {
    testWidgets('LocalAsrScreen renders three flat tabs cleanly',
        (tester) async {
      await tester.pumpWidget(_wrapWithApp(const LocalAsrScreen()));
      await tester.pumpAndSettle();

      expect(find.text('本地听写'), findsOneWidget);
      expect(find.text('转写队列'), findsOneWidget);
      expect(find.text('模型与引擎'), findsOneWidget);
      expect(find.text('运行日志'), findsOneWidget);
    });

    testWidgets('MoreScreen renders KikoNext identity card and core menu items',
        (tester) async {
      await tester.pumpWidget(_wrapWithApp(const MoreScreen()));
      await tester.pumpAndSettle();

      expect(find.text('更多'), findsOneWidget);
      expect(find.text('KikoNext'), findsOneWidget);
      expect(find.text('随心听'), findsOneWidget);
      expect(find.text('本地听写'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
    });
  });
}
