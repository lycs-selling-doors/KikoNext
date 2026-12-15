import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/l10n/app_localizations.dart';
import 'package:kikoeru_flutter/src/models/audio_track.dart';
import 'package:kikoeru_flutter/src/models/local_asr_models.dart';
import 'package:kikoeru_flutter/src/providers/auth_provider.dart';
import 'package:kikoeru_flutter/src/providers/local_asr_provider.dart';
import 'package:kikoeru_flutter/src/providers/theme_provider.dart';
import 'package:kikoeru_flutter/src/screens/local_asr_screen.dart';
import 'package:kikoeru_flutter/src/screens/first_run_screen.dart';
import 'package:kikoeru_flutter/src/widgets/player/live_setup_sheet.dart';
import 'package:kikoeru_flutter/src/screens/works_screen.dart';
import 'package:kikoeru_flutter/src/services/kikoeru_api_service.dart'
    hide kikoeruApiServiceProvider;
import 'package:kikoeru_flutter/src/services/local_asr_service.dart';
import 'package:kikoeru_flutter/src/utils/theme.dart';
import 'package:kikoeru_flutter/src/widgets/kiko_next_brand.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeApiService extends KikoeruApiService {
  @override
  Future<Map<String, dynamic>> getWorks({
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
  }) async {
    return {
      'works': const <dynamic>[],
      'pagination': {'totalCount': 0, 'currentPage': 1, 'pageSize': pageSize},
    };
  }
}

String _nanoLabel(String id) => id == 'transcribe2-nano-galgame'
    ? 'Transcribe 2 Nano · 本地导入'
    : 'Transcribe 2 Nano · 日语 Galgame / ASMR 微调版 · ${id == LocalAsrModelStatus.nanoW8 ? "W8" : "W4"}';

class _NanoEngine extends LocalAsrNotifier {
  _NanoEngine(super.ref, String id) {
    state = state.copyWith(
      runtimeInfo: LocalAsrRuntimeInfo.fromMap({
        'flavor': 'snapdragon',
        'supportedBackends': ['CPU', 'HTP0'],
      }),
      modelStatus: LocalAsrModelStatus.fromMap({
        'modelId': id,
        'displayName': _nanoLabel(id),
        'format': 'onnx',
        'models': [
          for (final key in [
            LocalAsrModelStatus.nanoW8,
            LocalAsrModelStatus.nanoW4,
            'transcribe2-nano-galgame',
          ])
            {
              'id': key,
              'displayName': _nanoLabel(key),
              'format': 'onnx',
              'builtin': true,
            },
        ],
      }),
    );
  }
}

class _LoadedEngine extends LocalAsrNotifier {
  _LoadedEngine(super.ref) {
    state = state.copyWith(
      runtimeInfo: LocalAsrRuntimeInfo.fromMap({
        'flavor': 'snapdragon',
        'modelLoaded': true,
        'supported': true,
        'vadModelReady': true,
        'supportedBackends': ['auto', 'HTP0', 'CPU'],
        'htpProbeMessage': '长诊断信息' * 160,
      }),
      modelStatus: LocalAsrModelStatus.fromMap({
        'installed': true,
        'format': 'gguf',
        'models': [
          for (final i in [0, 1, 2, 3, 4])
            {
              'id': 'model$i',
              'displayName': 'Transcribe 2 Nano 测试模型 $i',
              'installed': i == 0,
              'builtin': true,
            },
        ],
      }),
    );
  }
}

Widget _wrapWithApp(
  Widget child, {
  ThemeData? theme,
  List<Override> overrides = const [],
}) {
  return ProviderScope(
    overrides: overrides,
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
      expect(dark.scaffoldBackgroundColor, const Color(0xFF111113));
      expect(light.scaffoldBackgroundColor, const Color(0xFFF7F6F2));
      expect(KikoNextPalette.dark.accent, const Color(0xFF7C6CF6));
      expect(KikoNextPalette.light.accent, const Color(0xFF5B4CE2));
      expect(dark.appBarTheme.elevation, 0);
      expect(dark.cardTheme.elevation, 0);
      expect(light.appBarTheme.elevation, 0);
      expect(light.cardTheme.elevation, 0);
      expect(dark.splashFactory, NoSplash.splashFactory);
    });
  });

  group('LocalAsrModels & helpers', () {
    test('parses runtimeInfo, modelStatus, settings, job, and logs cleanly', () {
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
      expect(
        LocalAsrService.sanitizeOutputBaseName('   '),
        'kikonext_subtitle',
      );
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
          mainFile: LocalAsrFileInfo(
            name: 'a',
            size: 1,
            sha256: 's',
            installed: false,
          ),
          mmprojFile: LocalAsrFileInfo(
            name: 'b',
            size: 1,
            sha256: 's',
            installed: false,
          ),
          mirrorMode: 'huggingface',
        ),
        settings: LocalAsrSettings(),
        jobs: [doneJob, active],
      );
      expect(state.activeJob?.jobId, 'j2');
      const track = AudioTrack(id: 't1', title: 'a.wav', url: 'file:///a.wav');
      expect(state.jobForTrack(track)?.stage, 'completed');
      expect(state.jobForTrack(track.copyWith(id: 'missing')), isNull);
      expect(state.jobForTrack(track.copyWith(workId: 1)), isNull);
    });
  });

  testWidgets('guide can proceed without a model or account', (tester) async {
    bool done = false;
    await tester.pumpWidget(
      _wrapWithApp(FirstRunScreen(onDone: () => done = true)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始连接'));
    expect(done, isTrue);
  });

  testWidgets('no credentials defaults to local only, reference is opt-in', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapWithApp(
        const Scaffold(body: LiveSetupSheet(savedKey: null, model: 'Nano')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('开始听写'), findsOneWidget);
    expect(find.text('参考台本'), findsNothing);
    await tester.tap(find.text('日中双语'));
    await tester.pumpAndSettle();
    expect(find.text('参考台本'), findsOneWidget);
    expect(find.text('每批最多句数'), findsNothing);
  });

  test('self-test follows model and settings and ignores late results', () {
    final model = LocalAsrModelStatus.fromMap({
      'modelId': 'nano',
      'installed': true,
      'format': 'onnx',
    });
    final result = LocalAsrSelfTestResult.fromMap({
      'modelId': 'nano',
      'ok': true,
      'backend': 'ONNX',
      'loadMs': 2400,
    });
    final state = LocalAsrState.initial().copyWith(
      modelStatus: model,
      lastSelfTest: result,
    );
    expect(state.lastSelfTest, same(result));
    expect(
      state
          .copyWith(
            settings: state.settings.copyWith(performancePreset: 'full_speed'),
          )
          .lastSelfTest,
      isNull,
    );
    final changed = state.copyWith(
      modelStatus: LocalAsrModelStatus.fromMap({
        'modelId': 'different',
        'installed': true,
      }),
    );
    expect(changed.lastSelfTest, isNull);
    expect(changed.copyWith(lastSelfTest: result).lastSelfTest, isNull);
    expect(state.copyWith(clearSelfTest: true).lastSelfTest, isNull);
    expect(LocalAsrJob.fromMap({'stage': 'completed'}).modelName, isNull);
    expect(
      LocalAsrJob.fromMap({
        'stage': 'transcribing',
        'modelId': 'nano',
        'modelName': 'Nano W8',
      }).modelName,
      'Nano W8',
    );
  });

  group('KikoNext screens smoke tests', () {
    for (final entry in {
      LocalAsrModelStatus.nanoW8: '下载并校验 · 623 MiB',
      LocalAsrModelStatus.nanoW4: '下载并校验 · 432 MiB',
      'transcribe2-nano-galgame': '导入 Nano 模型包',
    }.entries) {
      testWidgets('Nano model action for ${entry.key}', (tester) async {
        await tester.pumpWidget(
          _wrapWithApp(
            const LocalAsrScreen(initialTab: 1),
            overrides: [
              localAsrProvider.overrideWith(
                (ref) => _NanoEngine(ref, entry.key),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(entry.value), findsOneWidget);
        expect(find.text(_nanoLabel(entry.key)), findsWidgets);
        expect(find.textContaining('日语 Galgame / ASMR 微调版 · W8'), findsWidgets);
        expect(find.text('推荐 · 日语对白与耳语'), findsOneWidget);
        await tester.ensureVisible(find.text('高级设置'));
        await tester.tap(find.text('高级设置'));
        await tester.pumpAndSettle();
        expect(find.text('ONNX Runtime · CPU'), findsOneWidget);
        expect(find.text('推理引擎与自检'), findsOneWidget);
        expect(find.text('后台静默'), findsOneWidget);
        expect(find.text('双小核后台静默'), findsNothing);
        expect(find.text('Hexagon HTP0 NPU'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('engine settings expand and scroll on narrow screens', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _wrapWithApp(
          const LocalAsrScreen(
            key: PageStorageKey('local_asr_screen'),
            showBackButton: false,
            initialTab: 1,
          ),
          overrides: [localAsrProvider.overrideWith(_LoadedEngine.new)],
        ),
      );
      await tester.pumpAndSettle();
      final list = find.byKey(const PageStorageKey('engine-scroll'));
      for (final label in ['更多模型与自定义导入', '高级设置']) {
        await tester.scrollUntilVisible(
          find.text(label),
          200,
          scrollable: find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(find.text('查看详情'), findsWidgets);
      await tester.ensureVisible(find.text('查看详情').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看详情').first);
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      for (final dy in [-350.0, -350.0, -350.0, -350.0, -350.0, 350.0, 350.0]) {
        await tester.drag(list, Offset(0, dy));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(ErrorWidget), findsNothing);
      }
    });

    testWidgets(
      'open only advanced settings, scroll to bottom and back twice',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          _wrapWithApp(
            const LocalAsrScreen(
              key: PageStorageKey('local_asr_screen'),
              showBackButton: false,
            ),
            overrides: [localAsrProvider.overrideWith(_LoadedEngine.new)],
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('模型与引擎'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('高级设置'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('高级设置'));
        await tester.pumpAndSettle();
        final list = find.byKey(const PageStorageKey('engine-scroll'));
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(of: list, matching: find.byType(Scrollable))
                  .first,
            )
            .position;
        expect(position.maxScrollExtent, greaterThan(500));
        for (final direction in [-1, 1, -1, 1]) {
          for (var i = 0; i < 12; i++) {
            await tester.drag(list, Offset(0, direction * 430.0));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.byType(ErrorWidget), findsNothing);
            if (position.atEdge) break;
          }
          expect(
            position.pixels,
            closeTo(direction < 0 ? position.maxScrollExtent : 0, 1),
          );
          expect(find.text('推理性能预设'), findsOneWidget);
        }
      },
    );

    testWidgets('engine scroll offset must not be read as expansion state', (
      tester,
    ) async {
      final bucket = PageStorageBucket();
      const key = PageStorageKey('local_asr_screen');
      await tester.pumpWidget(
        PageStorage(
          bucket: bucket,
          child: const SizedBox(key: key),
        ),
      );
      bucket.writeState(tester.element(find.byKey(key)), 340.0);
      await tester.pumpWidget(
        _wrapWithApp(
          PageStorage(
            bucket: bucket,
            child: const LocalAsrScreen(
              key: key,
              showBackButton: false,
              initialTab: 1,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
    });

    testWidgets('LocalAsrScreen keeps logs under more options', (tester) async {
      await tester.pumpWidget(
        _wrapWithApp(const LocalAsrScreen(showBackButton: false)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(KikoNextLogoMark), findsOneWidget);
      expect(find.text('本地听写'), findsOneWidget);
      expect(find.text('转写队列'), findsOneWidget);
      expect(find.text('模型与引擎'), findsOneWidget);
      expect(find.text('运行日志'), findsNothing);
      await tester.tap(find.byTooltip('更多选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('运行日志'));
      await tester.pumpAndSettle();
      expect(find.text('运行日志'), findsOneWidget);
    });

    testWidgets(
      'WorksScreen renders original KikoNext header and underlined tabs',
      (tester) async {
        await tester.pumpWidget(
          _wrapWithApp(
            const WorksScreen(),
            overrides: [
              kikoeruApiServiceProvider.overrideWithValue(_FakeApiService()),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(KikoNextLogoMark), findsOneWidget);
        expect(find.text('KikoNext'), findsOneWidget);
        expect(find.byTooltip('随心听'), findsOneWidget);
        expect(find.text('全部'), findsOneWidget);
        expect(find.text('热门'), findsOneWidget);
        expect(find.text('推荐'), findsOneWidget);
      },
    );
  });
}
