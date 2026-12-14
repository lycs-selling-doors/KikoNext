import 'package:kikoeru_flutter/src/services/script_reference.dart';
import 'dart:convert';
import 'package:kikoeru_flutter/src/utils/encoding_utils.dart';
import 'package:kikoeru_flutter/src/models/llm_api_protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/src/services/deepseek_live.dart';

String event(String content, [String? finish]) {
  final data = jsonEncode({
    'choices': [
      {
        'delta': {'content': content, 'reasoning_content': '3|ignore\n'},
        'finish_reason': finish,
      },
    ],
  });
  return 'data: $data\r\n\r\n';
}

void main() {
  test('script imports normalize kana, ASCII, timestamps and markup', () {
    final script = ScriptReference(r"""WEBVTT

NOTE not a cue
skip this comment

1234
00:00:00,000 --> 00:00:01,000
[ti:album][ar:artist]
[00:01.12][00:03.00]<i>{\an8}とても長い台本にあるカタカナの言葉を探してみよう</i>
ＡＢＣ！""");
    expect(script.length, 2);
    expect(script.matches(['かた かな']), ['とても長い台本にあるカタカナの言葉を探してみよう']);
    expect(script.matches(['abc']), ['ＡＢＣ']);
    expect(
      EncodingUtils.decodeBytes([
        0x82,
        0xa9,
        0x82,
        0xbd,
        0x82,
        0xa9,
        0x82,
        0xc8,
      ], preferJapanese: true).$1,
      'かたかな',
    );
  });

  test('local HTTP only, including private IPv4 and IPv6', () {
    for (final host in [
      'localhost',
      '127.0.0.1',
      '192.168.0.1',
      '172.31.0.1',
      '10.0.1.1',
      '[::1]',
    ]) {
      expect(isAllowedLlmEndpoint(Uri.parse('http://$host:8080/v1')), isTrue);
    }
    for (final host in [
      'example.org',
      'localhost.example.org',
      '172.32.0.1',
      '10.1.1.1.example.org',
    ]) {
      expect(isAllowedLlmEndpoint(Uri.parse('http://$host')), isFalse);
      expect(isAllowedLlmEndpoint(Uri.parse('https://$host')), isTrue);
    }
  });

  test('default and custom chat completion settings', () {
    final client = DeepSeekLive('');
    final uri = Uri.parse('https://relay.example/v1/chat/completions');
    final relay = DeepSeekLive('', endpoint: uri, model: 'custom');
    addTearDown(client.close);
    addTearDown(relay.close);
    expect(
      client.endpoint.toString(),
      'https://api.deepseek.com/chat/completions',
    );
    expect(client.request({}, [])['model'], 'deepseek-flash');
    expect(relay.endpoint, uri);
    expect(relay.request({}, [])['model'], 'custom');
  });

  test(
    'bad SSE, unexpected shapes and broken cue JSON leave later cues readable',
    () async {
      final chunk = event(
        r'{"cues":[{bad},{"id":1,"ja":"猫","zh":"猫","confidence":1}]}',
      );
      final data =
          'data: bad\ndata: []\ndata: {"choices":[{"delta":1}]}\n$chunk';
      final rows = await DeepSeekLive.parse(Stream.value(utf8.encode(data)), {
        1,
      }).toList();
      expect(rows.single.$1, 1);
    },
  );

  test('reference only returns locally matched lines', () {
    final script = ScriptReference('雨だから傘を差して歩こう。\n海辺で待っています。');
    expect(script.matches(['傘を挿して歩こう']), ['雨だから傘を差して歩こう']);
    expect(script.matches(['わかった']), isEmpty);
  });
  test(
    'structured stream handles split utf8, escapes, mixed ids and low confidence',
    () async {
      final raw = [
        ': keep alive\n',
        event(r'{"cues":[{"id":1,"ja":"佐藤さんは18時に来る","zh":"他会'),
        event(
          r'来 \"{好}\"","confidence":0.01},{"id":1,"ja":"重复","zh":"","confidence":1},',
        ),
        event(
          r'{"id":8,"ja":"未知","zh":"未知","confidence":1},{"id":2,"ja":"猫","zh":"猫","confidence":1}]}',
          'stop',
        ),
        'data: [DONE]\n',
      ].join();
      final rows = await DeepSeekLive.parse(
        Stream.fromIterable(utf8.encode(raw).map((v) => [v])),
        {1, 2},
      ).toList();
      expect(rows.map((e) => e.$1), [1, 2]);
      expect(rows.first.$2.confidence, 0.01);
      expect(rows.first.$2.zh, '他会来 "{好}"');
    },
  );
  test('only incomplete objects are retried', () async {
    final bytes = Stream.value(
      utf8.encode(
        event(
          r'{"cues":[{"id":1,"ja":"猫","zh":"猫","confidence":0},{"id":2',
          'length',
        ),
      ),
    );
    await expectLater(
      DeepSeekLive.parse(bytes, {1, 2}).map((e) => e.$1),
      emitsInOrder([1, emitsError(isFormatException), emitsDone]),
    );
  });
  test('all effort levels use JSON and preserve the selected level', () {
    final client = DeepSeekLive('');
    addTearDown(client.close);
    for (final level in LiveEffort.values) {
      client.effort = level;
      final body = client.request({1: '雨'}, []);
      expect(body['response_format'], {'type': 'json_object'});
      expect(body['reasoning_effort'], level.name);
      expect(body['thinking'], {
        'type': level == LiveEffort.none ? 'disabled' : 'enabled',
      });
    }
  });
}
