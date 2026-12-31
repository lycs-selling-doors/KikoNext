import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:charset/charset.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:kikoeru_flutter/l10n/app_localizations.dart';
import 'package:kikoeru_flutter/src/models/audio_track.dart';
import 'package:kikoeru_flutter/src/models/llm_api_protocol.dart';
import 'package:kikoeru_flutter/src/models/local_asr_models.dart';
import 'package:kikoeru_flutter/src/models/lyric/lyric_line.dart';
import 'package:kikoeru_flutter/src/models/work.dart';
import 'package:kikoeru_flutter/src/providers/auth_provider.dart';
import 'package:kikoeru_flutter/src/providers/local_asr_provider.dart';
import 'package:kikoeru_flutter/src/providers/theme_provider.dart';
import 'package:kikoeru_flutter/src/screens/local_asr_screen.dart';
import 'package:kikoeru_flutter/src/services/deepseek_live.dart';
import 'package:kikoeru_flutter/src/services/llm_translator.dart';
import 'package:kikoeru_flutter/src/services/local_asr_service.dart';
import 'package:kikoeru_flutter/src/services/script_attachment.dart';
import 'package:kikoeru_flutter/src/services/storage_service.dart';
import 'package:kikoeru_flutter/src/services/subtitle_polish_service.dart';
import 'package:kikoeru_flutter/src/services/work_audio_collector.dart';
import 'package:kikoeru_flutter/src/services/work_script_collector.dart';
import 'package:kikoeru_flutter/src/utils/big5_codec.dart';
import 'package:kikoeru_flutter/src/utils/encoding_utils.dart';
import 'package:kikoeru_flutter/src/utils/local_file_url.dart';
import 'package:kikoeru_flutter/src/utils/theme.dart';
import 'package:kikoeru_flutter/src/widgets/subtitle_polish_dialog.dart';
import 'package:kikoeru_flutter/src/widgets/text_preview_screen.dart';
import 'package:kikoeru_flutter/src/widgets/whole_work_asr_sheet.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocalAsrService extends Fake implements LocalAsrService {
  final _events = StreamController<Map<Object?, Object?>>.broadcast(sync: true);
  final enqueued = <Map<String, Object?>>[];

  @override
  bool get isSupported => true;

  @override
  Stream<Map<Object?, Object?>> get events => _events.stream;

  @override
  Future<LocalAsrRuntimeInfo> getRuntimeInfo() async =>
      LocalAsrRuntimeInfo.fromMap({
        'flavor': 'snapdragon',
        'supportedBackends': ['CPU'],
        'vadModelReady': true,
      });

  @override
  Future<LocalAsrModelStatus> getModelStatus() async =>
      LocalAsrModelStatus.fromMap({'installed': true, 'modelId': 'nano'});

  @override
  Future<LocalAsrSettings> getSettings() async =>
      const LocalAsrSettings(autoSaveToSubtitleLibrary: false);

  @override
  Future<List<LocalAsrJob>> getJobs() async => const [];

  @override
  Future<List<LocalAsrLogEntry>> getLogs({int limit = 200}) async => const [];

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
    enqueued.add({'jobId': jobId, 'trackTitle': trackTitle});
    return LocalAsrJob.fromMap({
      'jobId': jobId,
      'workId': workId,
      'trackId': trackId,
      'trackTitle': trackTitle,
      'stage': 'queued',
      'progress': 0.0,
      'completedClips': 0,
      'totalClips': 1,
      'createdAtMs': 1,
      'updatedAtMs': 1,
    });
  }

  void emitJob(LocalAsrJob job) {
    _events.add({
      'type': 'job_update',
      'job': {
        'jobId': job.jobId,
        'workId': job.workId,
        'trackId': job.trackId,
        'trackTitle': job.trackTitle,
        'stage': job.stage,
        'progress': job.progress,
        'completedClips': job.completedClips,
        'totalClips': job.totalClips,
        'lrcPath': job.lrcPath,
        'vttPath': job.vttPath,
        'createdAtMs': job.createdAtMs,
        'updatedAtMs': job.updatedAtMs,
      },
    });
  }

  Future<void> dispose() => _events.close();
}

Widget _app(Widget child, {List<Override> overrides = const []}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: S.localizationsDelegates,
      supportedLocales: S.supportedLocales,
      theme: AppTheme.darkTheme(null, ColorSchemeType.oceanBlue),
      home: Scaffold(body: child),
    ),
  );
}

Work _work() => const Work(id: 123456, title: 'Test Work');

WorkAudioItem _audioItem(String title, {String folder = 'wav'}) => WorkAudioItem(
  track: AudioTrack(
    id: title,
    title: title,
    url: 'file:///tmp/$title',
    workId: 123456,
  ),
  folderPath: folder,
  outputBaseName: p.basenameWithoutExtension(title),
  hasSubtitle: false,
  isLocal: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory testRootDir;

  setUp(() async {
    testRootDir = Directory.systemTemp.createTempSync('kiko-v2-test-');
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.kikonext.app/secure_storage'),
          (call) async => throw MissingPluginException(),
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => testRootDir.path,
        );
    Hive.init(testRootDir.path);
    await StorageService.init();
  });

  tearDown(() async {
    await Hive.close();
    if (await testRootDir.exists()) {
      try {
        await testRootDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('EncodingUtils & TextPreviewScreen encoding selector', () {
    test('Big5 codec and decodeWithEncoding round-trip Traditional Chinese', () {
      const text = '這是一段繁體中文測試台詞';
      final bytes = EncodingUtils.encodeString(text, 'Big5');
      expect(bytes, big5.encode(text));
      final (decoded, used) = EncodingUtils.decodeWithEncoding(bytes, 'Big5');
      expect(used, 'Big5');
      expect(decoded, text);
    });

    testWidgets(
      'TextPreviewScreen allows switching encoding to re-decode raw bytes',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('preview-enc-');
        addTearDown(() => dir.deleteSync(recursive: true));
        const japaneseLrc = '[00:01.00]雨が降ってきたね';
        final sjisBytes = shiftJis.encode(japaneseLrc);
        final file = File(p.join(dir.path, 'track.lrc'))
          ..writeAsBytesSync(sjisBytes);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            home: TextPreviewScreen(
              textUrl: LocalFileUrl.fromPath(file.path),
              title: 'track.lrc',
            ),
          ),
        );

        final encBtn = find.byKey(
          const ValueKey('text-preview-encoding-action'),
        );
        for (var i = 0; i < 40 && encBtn.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        expect(encBtn, findsOneWidget);

        await tester.tap(encBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Shift-JIS'));
        await tester.pumpAndSettle();

        expect(find.textContaining('雨が降ってきたね'), findsOneWidget);
        expect(find.text('Shift-JIS'), findsOneWidget);
      },
    );
  });

  group('WholeWorkAsrSheet format filter & auto-polish UI', () {
    testWidgets('filters tracks by audio format and updates selection count', (
      tester,
    ) async {
      final fakeAsr = _FakeLocalAsrService();
      addTearDown(fakeAsr.dispose);
      final items = [
        _audioItem('01.wav', folder: 'WAV'),
        _audioItem('02.wav', folder: 'WAV'),
        _audioItem('03.mp3', folder: 'MP3'),
      ];

      await tester.pumpWidget(
        _app(
          WholeWorkAsrSheet(work: _work(), items: items),
          overrides: [
            localAsrProvider.overrideWith(
              (ref) => LocalAsrNotifier(ref, service: fakeAsr),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('全部 (3)'), findsOneWidget);
      expect(find.text('WAV (2)'), findsOneWidget);
      expect(find.text('MP3 (1)'), findsOneWidget);
      expect(find.text('开始批量听写 (3 条)'), findsOneWidget);

      await tester.tap(find.text('WAV (2)'));
      await tester.pumpAndSettle();
      expect(find.text('03.mp3'), findsNothing);
      expect(find.text('开始批量听写 (2 条)'), findsOneWidget);

      await tester.tap(find.text('MP3 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('01.wav'), findsNothing);
      expect(find.text('03.mp3'), findsOneWidget);
      expect(find.text('开始批量听写 (1 条)'), findsOneWidget);
    });

    testWidgets(
      'auto-polish switch reveals options and checks LLM key availability',
      (tester) async {
        final fakeAsr = _FakeLocalAsrService();
        addTearDown(fakeAsr.dispose);
        await tester.pumpWidget(
          _app(
            WholeWorkAsrSheet(
              work: _work(),
              items: [_audioItem('01.wav')],
            ),
            overrides: [
              localAsrProvider.overrideWith(
                (ref) => LocalAsrNotifier(ref, service: fakeAsr),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('听写后自动 AI 汉化'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();

        expect(find.text('输出语言'), findsOneWidget);
        expect(find.text('中文'), findsOneWidget);
        expect(find.text('思考强度'), findsOneWidget);
        expect(find.byType(Slider), findsOneWidget);
        expect(find.textContaining('chatCompletions'), findsNothing);
        expect(find.text('参考台本'), findsOneWidget);
        expect(find.text('尚未配置 LLM API Key，请先配置'), findsOneWidget);
        final btn = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, '开始批量听写并自动汉化 (1 条)'),
        );
        expect(btn.onPressed, isNull);
      },
    );
  });

  group('LocalAsrNotifier auto-polish batch lifecycle', () {
    test(
      'waits for batch jobs then polishes whole work and updates lrc & vtt',
      () async {
        final dir = Directory.systemTemp.createTempSync('asr-autopolish-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final lrc = File(p.join(dir.path, '01.lrc'))
          ..writeAsStringSync('[00:01.00]傘を挿して');
        final vtt = File(p.join(dir.path, '01.vtt'))
          ..writeAsStringSync('WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n傘を挿して\n');

        final fakeAsr = _FakeLocalAsrService();
        addTearDown(fakeAsr.dispose);
        String? capturedPrompt;
        final polishService = SubtitlePolishService(
          llmCaller: (prompt, payload) async {
            capturedPrompt = prompt;
            expect(payload, contains('[T1:0] 傘を挿して'));
            return '[T1:0] 撑伞吧';
          },
        );
        final container = ProviderContainer(
          overrides: [
            localAsrProvider.overrideWith(
              (ref) => LocalAsrNotifier(
                ref,
                service: fakeAsr,
                polishService: polishService,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(localAsrProvider.notifier);
        await notifier.refreshAll();
        final script = ScriptAttachment.fromPastedText('特典台本：傘を差して歩こう。');
        final count = await notifier.enqueueTracksBatch(
          [
            (
              track: const AudioTrack(
                id: 't1',
                title: '01.wav',
                url: 'file:///01.wav',
                workId: 123456,
              ),
              work: _work(),
              outputBaseName: '01',
            ),
          ],
          autoPolish: LocalAsrAutoPolishConfig(
            mode: SubtitlePolishMode.naturalZh,
            contextHint: '雨天散步',
            script: script,
          ),
        );
        expect(count, 1);
        final jobId = fakeAsr.enqueued.single['jobId']! as String;
        expect(
          container.read(localAsrProvider).autoPolishBatches.single.phase,
          AutoPolishPhase.waitingForAsr,
        );

        fakeAsr.emitJob(
          LocalAsrJob.fromMap({
            'jobId': jobId,
            'workId': 'RJ123456',
            'trackId': 't1',
            'trackTitle': '01.wav',
            'stage': 'completed',
            'progress': 1.0,
            'completedClips': 1,
            'totalClips': 1,
            'lrcPath': lrc.path,
            'vttPath': vtt.path,
            'createdAtMs': 1,
            'updatedAtMs': 2,
          }),
        );

        for (var i = 0; i < 40; i++) {
          if (container
                  .read(localAsrProvider)
                  .autoPolishBatches
                  .single
                  .phase ==
              AutoPolishPhase.completed) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }

        expect(
          container.read(localAsrProvider).autoPolishBatches.single.phase,
          AutoPolishPhase.completed,
        );
        expect(capturedPrompt, contains('特典台本：傘を差して歩こう。'));
        expect(lrc.readAsStringSync(), contains('撑伞吧'));
        expect(vtt.readAsStringSync(), contains('撑伞吧'));
        expect(File(p.join(dir.path, '01.raw.lrc')).existsSync(), isTrue);
        expect(File(p.join(dir.path, '01.raw.vtt')).existsSync(), isTrue);
      },
    );

    testWidgets('LocalAsrScreen shows auto-polish batch card', (tester) async {
      final fakeAsr = _FakeLocalAsrService();
      addTearDown(fakeAsr.dispose);
      final container = ProviderContainer(
        overrides: [
          localAsrProvider.overrideWith(
            (ref) => LocalAsrNotifier(ref, service: fakeAsr),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            theme: AppTheme.darkTheme(null, ColorSchemeType.oceanBlue),
            home: const LocalAsrScreen(showBackButton: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(
        () => container.read(localAsrProvider.notifier).enqueueTracksBatch(
          [
            (
              track: const AudioTrack(
                id: 't1',
                title: '01.wav',
                url: 'file:///01.wav',
                workId: 123456,
              ),
              work: _work(),
              outputBaseName: '01',
            ),
          ],
          autoPolish: const LocalAsrAutoPolishConfig(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('自动汉化 · Test Work'), findsOneWidget);
      expect(find.textContaining('等待听写完成'), findsOneWidget);
    });
  });

  group('ScriptAttachment, WorkScriptCollector & direct file upload', () {
    test(
      'ScriptAttachment handles text, PDF binary, and DOCX fallback XML',
      () {
        final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4\n%binary'));
        final pdf = ScriptAttachment.fromBytes(
          fileName: 'script.pdf',
          bytes: pdfBytes,
        );
        expect(pdf.isBinaryFile, isTrue);
        expect(pdf.hasBinaryBytes, isTrue);
        expect(pdf.mimeType, 'application/pdf');
        expect(pdf.dataUri, startsWith('data:application/pdf;base64,'));

        final archive = Archive()
          ..addFile(
            ArchiveFile(
              'word/document.xml',
              0,
              utf8.encode(
                '<w:document><w:body><w:p><w:r><w:t>台本第一句</w:t></w:r></w:p></w:body></w:document>',
              ),
            ),
          );
        final docxBytes = Uint8List.fromList(ZipEncoder().encode(archive)!);
        final docx = ScriptAttachment.fromBytes(
          fileName: 'notes.docx',
          bytes: docxBytes,
        );
        expect(docx.isBinaryFile, isTrue);
        expect(docx.textContent, '台本第一句');

        final sjis = ScriptAttachment.fromBytes(
          fileName: 'lines.txt',
          bytes: Uint8List.fromList(shiftJis.encode('台詞その一\n台詞その二')),
        );
        expect(sjis.isBinaryFile, isFalse);
        expect(sjis.textContent, '台詞その一\n台詞その二');
      },
    );

    test(
      'DeepSeekLive and LLMTranslator attach original binary files across protocols',
      () {
        final pdf = ScriptAttachment.fromBytes(
          fileName: 'booklet.pdf',
          bytes: Uint8List.fromList(utf8.encode('%PDF-1.4\ntest')),
        );

        final live = DeepSeekLive('k')..script = pdf;
        addTearDown(live.close);
        final liveReq = live.request({1: 'あ'}, []);
        final liveMessages = liveReq['messages']! as List;
        final liveContent = (liveMessages[1] as Map)['content'] as List;
        expect((liveContent.first as Map)['type'], 'file');

        final chatReq = LLMTranslator.buildRequestData(
          protocol: LLMApiProtocol.chatCompletions,
          model: 'gpt-4o',
          prompt: 'sys',
          text: '[0] hi',
          attachments: [pdf],
        );
        final chatContent =
            ((chatReq['messages'] as List)[1] as Map)['content'] as List;
        expect((chatContent.first as Map)['type'], 'file');

        final respReq = LLMTranslator.buildRequestData(
          protocol: LLMApiProtocol.responses,
          model: 'gpt-4.1',
          prompt: 'sys',
          text: '[0] hi',
          attachments: [pdf],
        );
        final respInput = respReq['input'] as List;
        expect(
          (((respInput.first as Map)['content'] as List).first as Map)['type'],
          'input_file',
        );

        final claudeReq = LLMTranslator.buildRequestData(
          protocol: LLMApiProtocol.anthropic,
          model: 'claude-3-7',
          prompt: 'sys',
          text: '[0] hi',
          attachments: [pdf],
        );
        final claudeContent =
            ((claudeReq['messages'] as List).first as Map)['content'] as List;
        expect((claudeContent.first as Map)['type'], 'document');
      },
    );

    test('WorkScriptCollector discovers work documents and ignores media/backups', () async {
      final dir = Directory.systemTemp.createTempSync('work-scripts-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File(p.join(dir.path, 'track01.wav')).writeAsStringSync('audio');
      File(p.join(dir.path, 'cover.png')).writeAsStringSync('img');
      File(p.join(dir.path, '01.raw.lrc')).writeAsStringSync('backup');
      File(p.join(dir.path, 'script.pdf')).writeAsStringSync('%PDF-1.4');
      File(p.join(dir.path, 'notes.txt')).writeAsStringSync('hello');

      final found = await WorkScriptCollector.collect(
        workId: 123456,
        localDirectory: dir.path,
        fileTree: [
          {'type': 'audio', 'title': 'track01.wav', 'hash': 'h1'},
          {'type': 'text', 'title': 'online_script.txt', 'hash': 'h2', 'size': 42},
        ],
        auth: const AuthState(host: 'https://example.test', token: 'tok'),
      );
      final titles = found.map((e) => e.title).toList();
      expect(titles, containsAll(['script.pdf', 'notes.txt', 'online_script.txt']));
      expect(titles, isNot(contains('track01.wav')));
      expect(titles, isNot(contains('cover.png')));
      expect(titles, isNot(contains('01.raw.lrc')));
    });

    testWidgets('SubtitlePolishDialog includes optional script picker', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          SubtitlePolishDialog(
            initialLines: [
              LyricLine(
                startTime: Duration.zero,
                endTime: const Duration(seconds: 1),
                text: '原文',
              ),
            ],
            workId: 123456,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final list = find.descendant(
        of: find.byType(SubtitlePolishDialog),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('参考台本'),
        200,
        scrollable: list.first,
      );
      await tester.pumpAndSettle();
      expect(find.text('参考台本'), findsOneWidget);
      await tester.tap(find.text('参考台本'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('选择原文件'),
        200,
        scrollable: list.first,
      );
      await tester.pumpAndSettle();
      expect(find.text('选择原文件'), findsOneWidget);
      expect(find.text('作品内文件'), findsOneWidget);
    });
  });
}
