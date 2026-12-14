import 'dart:io';
import 'package:kikoeru_flutter/src/services/deepseek_live.dart';

Future<void> main(List<String> args) async {
  final key = Platform.environment['DEEPSEEK_API_KEY'];
  if (key == null || key.isEmpty) throw StateError('DEEPSEEK_API_KEY missing');
  final client = DeepSeekLive(key)
    ..effort = LiveEffort.values.byName(args.isEmpty ? "none" : args.first);
  try {
    final timer = Stopwatch()..start();
    final input = {
      101: '雨が降ってきた。',
      102: '傘を挿して歩こう。',
      103: '友達と公園で合う約束だ。',
      104: '佐藤さんは八時に来ないよ。',
      105: 'えっと、あの、ミナちゃん？',
      106: '電車は17時42分発です。',
    };
    final seen = <int>{};
    await for (final (id, text) in client.translate(input)) {
      if (!seen.add(id) || !input.containsKey(id)) {
        throw StateError('Invalid cue');
      }
      stdout.writeln('${timer.elapsedMilliseconds} ms  $id  ${text.toJson()}');
    }
    if (seen.length != input.length) throw StateError('Missing cues');
  } finally {
    client.close();
  }
}
