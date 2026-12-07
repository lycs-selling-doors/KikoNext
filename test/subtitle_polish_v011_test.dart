import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/src/models/llm_api_protocol.dart';
import 'package:kikoeru_flutter/src/models/lyric/lyric_line.dart';
import 'package:kikoeru_flutter/src/providers/settings_provider.dart';
import 'package:kikoeru_flutter/src/services/llm_translator.dart';
import 'package:kikoeru_flutter/src/services/subtitle_polish_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _JsonAdapter implements HttpClientAdapter {
  _JsonAdapter(this.respond);

  final (int, Object) Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final (status, body) = respond(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

LyricLine _cue(String text, [int start = 1]) => LyricLine(
  startTime: Duration(seconds: start),
  endTime: Duration(seconds: start + 1),
  text: text,
);

Future<Directory> _tempDirectory() async {
  final dir = await Directory.systemTemp.createTemp('kikonext-polish-test-');
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

Future<SubtitlePolishTrackInput> _track(
  Directory dir,
  String id,
  String title,
  List<LyricLine> lines,
) async {
  final file = File(p.join(dir.path, '$id.lrc'));
  await file.writeAsString(SubtitlePolishService.formatAsLrc(lines));
  return SubtitlePolishTrackInput(
    trackId: id,
    trackTitle: title,
    filePath: file.path,
    lines: lines,
  );
}

Dio _mockDio(_JsonAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  return dio;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('models endpoint strips protocol suffixes and trailing slashes', () {
    const base = 'https://example.test/v1';
    for (final protocol in LLMApiProtocol.values) {
      expect(protocol.resolveModelsEndpoint(' $base/// '), '$base/models');
      for (final legacy in LLMApiProtocol.values) {
        expect(
          protocol.resolveModelsEndpoint('$base${legacy.endpointSuffix}/'),
          '$base/models',
        );
      }
    }
  });

  test('thinking effort preference defaults and round-trips', () {
    expect(LLMThinkingEffort.fromPreference(null), LLMThinkingEffort.auto);
    expect(LLMThinkingEffort.fromPreference('invalid'), LLMThinkingEffort.auto);
    for (final effort in LLMThinkingEffort.values) {
      expect(LLMThinkingEffort.fromPreference(effort.preferenceValue), effort);
    }
  });

  group('request data', () {
    const budgets = {
      LLMThinkingEffort.low: 1024,
      LLMThinkingEffort.medium: 4096,
      LLMThinkingEffort.high: 10000,
    };
    const system = {'role': 'system', 'content': 'prompt'};
    const user = {'role': 'user', 'content': 'text'};

    Map<String, dynamic> build(
      LLMApiProtocol protocol,
      LLMThinkingEffort effort, {
      int? maxTokens,
    }) => LLMTranslator.buildRequestData(
      protocol: protocol,
      model: 'test-model',
      prompt: 'prompt',
      text: 'text',
      thinkingEffort: effort,
      maxTokens: maxTokens,
    );

    for (final effort in LLMThinkingEffort.values) {
      final isAuto = effort == LLMThinkingEffort.auto;
      final budget = budgets[effort];
      test('Chat Completions with ${effort.name}', () {
        expect(build(LLMApiProtocol.chatCompletions, effort), {
          'model': 'test-model',
          'messages': [system, user],
          if (budget == null) 'temperature': 0.3,
          if (!isAuto) 'reasoning_effort': effort.preferenceValue,
        });
      });

      test('Responses with ${effort.name}', () {
        expect(build(LLMApiProtocol.responses, effort), {
          'model': 'test-model',
          'instructions': 'prompt',
          'input': 'text',
          if (!isAuto) 'reasoning': {'effort': effort.preferenceValue},
        });
      });

      test('Anthropic with ${effort.name}', () {
        expect(build(LLMApiProtocol.anthropic, effort), {
          'model': 'test-model',
          'system': 'prompt',
          'messages': [user],
          'max_tokens': budget == null
              ? 4096
              : (budget == 10000 ? 14096 : 8192),
          if (budget == null) 'temperature': 0.3,
          if (budget != null)
            'thinking': {'type': 'enabled', 'budget_tokens': budget}
          else if (!isAuto)
            'thinking': {'type': 'disabled'},
        });
        expect(
          build(
            LLMApiProtocol.anthropic,
            effort,
            maxTokens: 15000,
          )['max_tokens'],
          15000,
        );
        expect(
          build(
            LLMApiProtocol.anthropic,
            effort,
            maxTokens: 2000,
          )['max_tokens'],
          budget == null ? 2000 : budget + 4096,
        );
      });
    }
  });

  test(
    'fetches sorted unique model IDs from data using the models endpoint',
    () async {
      final adapter = _JsonAdapter(
        (_) => (
          200,
          {
            'data': [
              {'id': 'zeta'},
              {'id': 'alpha'},
              {'id': 'zeta'},
              {'id': 123},
              {'id': ' '},
            ],
            'models': [
              {'name': 'ignored'},
            ],
          },
        ),
      );
      final translator = LLMTranslator(dio: _mockDio(adapter));

      expect(
        await translator.fetchAvailableModels(
          protocol: LLMApiProtocol.responses,
          baseUrl: 'https://example.test/v1/responses/',
          apiKey: 'test-key',
        ),
        ['alpha', 'zeta'],
      );
      final request = adapter.requests.single;
      expect(request.method, 'GET');
      expect(request.uri.toString(), 'https://example.test/v1/models');
      expect(request.headers['authorization'], 'Bearer test-key');
      expect(request.receiveTimeout, const Duration(seconds: 20));
      expect(request.sendTimeout, const Duration(seconds: 15));
    },
  );

  test('parses fallback model names and omits auth for an empty key', () async {
    final adapter = _JsonAdapter(
      (_) => (
        200,
        {
          'data': [],
          'models': [
            {'name': 'models/zeta'},
            {'id': 'alpha', 'name': 'ignored'},
            {'name': 'models/alpha'},
            {'id': '', 'name': 'models/beta'},
            {'name': 'models/'},
            false,
          ],
        },
      ),
    );
    final translator = LLMTranslator(dio: _mockDio(adapter));

    for (final protocol in LLMApiProtocol.values) {
      expect(
        await translator.fetchAvailableModels(
          protocol: protocol,
          baseUrl: 'https://example.test/v1',
          apiKey: '',
        ),
        ['alpha', 'beta', 'zeta'],
      );
      expect(adapter.requests.last.headers, isNot(contains('authorization')));
      expect(adapter.requests.last.headers, isNot(contains('x-api-key')));
    }
  });

  group('thinking fallback', () {
    Future<Response<dynamic>> post(Dio dio, LLMThinkingEffort effort) =>
        LLMTranslator.postWithThinkingFallback(
          dio: dio,
          endpoint: 'https://example.test/v1/chat/completions',
          headers: {'Authorization': 'Bearer test-key'},
          protocol: LLMApiProtocol.chatCompletions,
          model: 'test-model',
          prompt: 'prompt',
          text: 'text',
          thinkingEffort: effort,
          options: Options(
            headers: {'x-extra': 'present'},
            receiveTimeout: const Duration(seconds: 42),
          ),
        );

    test('retries once without thinking fields on HTTP 400', () async {
      final adapter = _JsonAdapter((request) {
        final data = request.data as Map;
        return data.containsKey('reasoning_effort')
            ? (400, {'error': 'unsupported'})
            : (200, {'ok': true});
      });
      final response = await post(_mockDio(adapter), LLMThinkingEffort.high);

      expect(response.statusCode, 200);
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.first.data['reasoning_effort'], 'high');
      expect(adapter.requests.first.data, isNot(contains('temperature')));
      expect(adapter.requests.last.data, isNot(contains('reasoning_effort')));
      expect(adapter.requests.last.data['temperature'], 0.3);
      for (final request in adapter.requests) {
        expect(request.headers['authorization'], 'Bearer test-key');
        expect(request.headers['x-extra'], 'present');
        expect(request.receiveTimeout, const Duration(seconds: 42));
      }
    });

    for (final (status, effort, calls) in [
      (400, LLMThinkingEffort.auto, 1),
      (401, LLMThinkingEffort.low, 1),
      (400, LLMThinkingEffort.none, 2),
    ]) {
      test(
        'stops after $calls request(s) on $status with ${effort.name}',
        () async {
          final adapter = _JsonAdapter((_) => (status, {'error': 'rejected'}));
          await expectLater(
            post(_mockDio(adapter), effort),
            throwsA(isA<DioException>()),
          );
          expect(adapter.requests, hasLength(calls));
        },
      );
    }
  });

  group('whole-track polish', () {
    test('one request can contain more than 25 cues', () async {
      final lines = List.generate(30, (i) => _cue('source $i', i));
      final service = SubtitlePolishService(
        llmCaller: (prompt, payload) async {
          expect(payload.split('\n'), hasLength(30));
          expect(payload, startsWith('[0] source 0\n'));
          expect(payload, endsWith('[29] source 29'));
          return '[0] polished\n[29] last';
        },
      );

      final result = await service.polishLines(
        lines: lines,
        mode: SubtitlePolishMode.polishJa,
        scope: SubtitlePolishScope.wholeTrack,
      );

      expect(result.processedChunks, 1);
      expect(result.totalChunks, 1);
      expect(result.polishedLines[0].text, 'polished');
      expect(result.polishedLines[1].text, 'source 1');
      expect(result.polishedLines[29].text, 'last');
      expect(result.polishedLines[29].startTime, lines[29].startTime);
    });

    test(
      'splits formatted text over 12000 chars with two prior source cues',
      () async {
        final prompts = <String>[];
        final payloads = <String>[];
        final progress = <(int, int)>[];
        final long = List.filled(4000, 'a').join();
        final lines = List.generate(5, (i) => _cue('source-$i $long', i));
        final service = SubtitlePolishService(
          llmCaller: (prompt, payload) async {
            prompts.add(prompt);
            payloads.add(payload);
            return '[0] echo\n[2] middle\n[4] final';
          },
        );

        final result = await service.polishLines(
          lines: lines,
          mode: SubtitlePolishMode.polishJa,
          scope: SubtitlePolishScope.wholeTrack,
          onProgress: (done, total) => progress.add((done, total)),
        );

        expect(result.totalChunks, 3);
        expect(result.processedChunks, 3);
        expect(payloads, everyElement(hasLength(lessThanOrEqualTo(12000))));
        expect(payloads[1], startsWith('[2] source-2'));
        expect(payloads[2], startsWith('[4] source-4'));
        expect(prompts[1], contains('[0] source-0'));
        expect(prompts[1], contains('[1] source-1'));
        expect(prompts[2], contains('[2] source-2'));
        expect(prompts[2], contains('[3] source-3'));
        expect(progress, [(1, 3), (2, 3), (3, 3)]);
        expect(result.polishedLines[2].text, 'middle');
        expect(result.polishedLines[4].text, 'final');
      },
    );

    test('a single cue that exceeds the limit keeps its source text', () async {
      final oversized = List.filled(12000, 'x').join();
      final lines = [_cue('before'), _cue(oversized, 2), _cue('after', 3)];
      final payloads = <String>[];
      final service = SubtitlePolishService(
        llmCaller: (_, payload) async {
          payloads.add(payload);
          return '[0] edit before\n[2] edit after';
        },
      );

      final result = await service.polishLines(
        lines: lines,
        mode: SubtitlePolishMode.polishJa,
        scope: SubtitlePolishScope.wholeTrack,
      );

      expect(payloads, ['[0] before', '[2] after']);
      expect(result.polishedLines.map((cue) => cue.text), [
        'edit before',
        oversized,
        'edit after',
      ]);
    });

    test(
      'loads saved effort and applies override with a 240-second timeout',
      () async {
        SharedPreferences.setMockInitialValues({
          LLMSettingsNotifier.apiKeyPreferenceKey: 'test-key',
          LLMSettingsNotifier.thinkingEffortPreferenceKey: 'medium',
        });
        final adapter = _JsonAdapter(
          (_) => (
            200,
            {
              'choices': [
                {
                  'message': {'content': '[0] polished'},
                },
              ],
            },
          ),
        );
        final service = SubtitlePolishService(dio: _mockDio(adapter));
        expect(
          (await service.loadConfigStatus()).thinkingEffort,
          LLMThinkingEffort.medium,
        );
        for (final effort in [null, LLMThinkingEffort.none]) {
          await service.polishLines(
            lines: [_cue('source')],
            mode: SubtitlePolishMode.polishJa,
            scope: SubtitlePolishScope.wholeTrack,
            thinkingEffortOverride: effort,
          );
        }
        expect(adapter.requests.first.data['reasoning_effort'], 'medium');
        expect(adapter.requests.last.data['reasoning_effort'], 'none');
        expect(
          adapter.requests.last.receiveTimeout,
          const Duration(seconds: 240),
        );
      },
    );
  });

  group('whole-work polish', () {
    test(
      'groups tracks, parses both tag styles and preserves first backups',
      () async {
        final dir = await _tempDirectory();
        final first = await _track(dir, 'first', 'First', [_cue('source A')]);
        final second = await _track(dir, 'second', 'Second', [
          _cue('source B1'),
          _cue('source B2', 2),
        ]);
        final originals = [
          await File(first.filePath).readAsString(),
          await File(second.filePath).readAsString(),
        ];
        var calls = 0;
        final service = SubtitlePolishService(
          llmCaller: (prompt, payload) async {
            expect(
              payload,
              [
                '=== Track T1: First ===',
                '[T1:0] source A',
                '=== Track T2: Second ===',
                '[T2:0] source B1',
                '[T2:1] source B2',
              ].join('\n'),
            );
            calls++;
            return '[T1:0] edit A $calls\n中文\n'
                '=== Track T2: Second ===\n【T2:0】 edit B $calls\n[T3:0] ignored';
          },
        );

        for (var run = 1; run <= 2; run++) {
          final result = await service.polishWorkTracks(
            tracks: [first, second],
            mode: SubtitlePolishMode.bilingualZh,
            scope: SubtitlePolishScope.wholeWork,
          );

          expect(result.processedBatches, 1);
          expect(result.totalBatches, 1);
          final [a, b] = result.trackResults;
          expect(a.trackId, 'first');
          expect(b.trackTitle, 'Second');
          expect(a.polishedLines.single.text, 'edit A $run\n中文');
          expect(b.polishedLines.map((cue) => cue.text), [
            'edit B $run',
            'source B2',
          ]);
          expect(b.polishedLines.last.endTime, second.lines.last.endTime);
          for (final (i, track) in result.trackResults.indexed) {
            expect(
              track.backupPath,
              p.join(dir.path, '${track.trackId}.raw.lrc'),
            );
            expect(await File(track.backupPath!).readAsString(), originals[i]);
            expect(
              await File(track.savedPath!).readAsString(),
              SubtitlePolishService.formatAsLrc(track.polishedLines),
            );
          }
        }
        expect(calls, 2);
        expect(
          dir.listSync().map((file) => p.basename(file.path)),
          unorderedEquals([
            'first.lrc',
            'first.raw.lrc',
            'second.lrc',
            'second.raw.lrc',
          ]),
        );
      },
    );

    test(
      'splits an oversized track and treats prior batch cues as read-only',
      () async {
        final dir = await _tempDirectory();
        final long = List.filled(5000, 'x').join();
        final first = await _track(dir, 'one', 'First', [
          for (var i = 0; i < 4; i++) _cue('source-$i $long', i),
        ]);
        final second = await _track(dir, 'two', 'Second', [
          _cue('last source'),
        ]);
        final payloads = <String>[];
        final prompts = <String>[];
        final progress = <(int, int)>[];
        final service = SubtitlePolishService(
          llmCaller: (prompt, payload) async {
            prompts.add(prompt);
            payloads.add(payload);
            return payloads.length == 1
                ? '[T1:0] original edit'
                : '[T1:0] echoed context\n[T1:3] continued edit\n[T2:0] final edit';
          },
        );

        final result = await service.polishWorkTracks(
          tracks: [first, second],
          mode: SubtitlePolishMode.polishJa,
          scope: SubtitlePolishScope.wholeWork,
          onProgress: (done, total, _) => progress.add((done, total)),
        );
        expect(result.totalBatches, 2);
        expect(payloads, everyElement(hasLength(lessThanOrEqualTo(16000))));
        expect(payloads[0], contains('[T1:2] source-2'));
        expect(
          payloads[1],
          startsWith('=== Track T1: First ===\n[T1:3] source-3'),
        );
        expect(
          payloads[1],
          contains('=== Track T2: Second ===\n[T2:0] last source'),
        );
        for (var i = 0; i < 3; i++) {
          expect(prompts[1], contains('[T1:$i] source-$i'));
        }
        expect(
          result.trackResults.first.polishedLines.first.text,
          'original edit',
        );
        expect(
          result.trackResults.first.polishedLines.last.text,
          'continued edit',
        );
        expect(
          result.trackResults.last.polishedLines.single.text,
          'final edit',
        );
        expect(progress, [(1, 2), (2, 2)]);
      },
    );

    for (final scope in [
      SubtitlePolishScope.chunked,
      SubtitlePolishScope.wholeTrack,
    ]) {
      test('${scope.name} carries two source cues across tracks', () async {
        final dir = await _tempDirectory();
        final first = await _track(dir, 'one', 'First', [
          _cue('early'),
          _cue('preceding', 2),
          _cue('trailing', 3),
        ]);
        final second = await _track(dir, 'two', 'Second', [_cue('next')]);
        final service = SubtitlePolishService(
          llmCaller: (prompt, payload) async {
            expect(prompt, contains('user hint'));
            if (payload == '[0] next') {
              expect(prompt, contains('preceding\ntrailing'));
              expect(prompt, isNot(contains('early')));
            }
            return '[0] polished';
          },
        );
        final result = await service.polishWorkTracks(
          tracks: [first, second],
          mode: SubtitlePolishMode.polishJa,
          scope: scope,
          contextHint: 'user hint',
        );
        expect(result.processedBatches, 2);
        expect(result.totalBatches, 2);
        expect(result.trackResults.map((track) => track.savedPath), [
          first.filePath,
          second.filePath,
        ]);
      });
    }
  });
}
