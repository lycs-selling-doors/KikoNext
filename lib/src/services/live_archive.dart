import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/audio_track.dart';
import '../models/lyric.dart';
import 'deepseek_live.dart';

typedef CueKey = (int, String);

int compareCueKeys(CueKey a, CueKey b) =>
    a.$1 == b.$1 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1);

class SavedCue {
  CueKey get key => (start, raw.text);
  const SavedCue(this.raw, [this.result]);
  final LyricLine raw;
  final VerifiedCue? result;
  int get start => raw.startTime.inMilliseconds;
  int get end => raw.endTime.inMilliseconds;
  LyricLine get line =>
      result == null ? raw : raw.copyWith(text: '${result!.ja}\n${result!.zh}');
  Map<String, Object> toJson() => {
    'startMs': start,
    'endMs': end,
    'asr': raw.text,
    ...?result?.toJson(),
  };

  factory SavedCue.fromJson(Map<String, dynamic> data) => SavedCue(
    LyricLine(
      startTime: Duration(milliseconds: data['startMs'] as int),
      endTime: Duration(milliseconds: data['endMs'] as int),
      text: data['asr'] as String,
    ),
    data['confidence'] == null
        ? null
        : VerifiedCue(
            data['ja'] as String,
            data['zh'] as String,
            (data['confidence'] as num).toDouble(),
          ),
  );
}

class LiveArchive {
  LiveArchive({this.directory});
  final Directory? directory;
  static final instance = LiveArchive();
  Future<void> _tail = Future.value();
  static String key(AudioTrack track) {
    final uri = Uri.tryParse(track.url);
    final identity = track.hash?.isNotEmpty == true
        ? track.hash
        : [track.workId, track.id, uri?.host, uri?.path];
    return sha256.convert(utf8.encode(jsonEncode(identity))).toString();
  }

  Future<File> _file(AudioTrack track) async {
    final root = directory ?? await getApplicationSupportDirectory();
    return File(p.join(root.path, 'live-subtitles', '${key(track)}.jsonl'));
  }

  // Serialize reads with writes, including a stop immediately followed by a seek.
  Future<T> _queue<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  // Keep only the most recently used track indexed, inside the serial queue.
  String? _indexedPath;
  Map<CueKey, SavedCue> _rows = {};

  Future<void> delete(AudioTrack track) => _queue(() async {
    final file = await _file(track);
    if (await file.exists()) await file.delete();
    if (_indexedPath == file.path) {
      _indexedPath = null;
      _rows.clear();
    }
  });

  Future<void> append(AudioTrack track, SavedCue cue) => _queue(() async {
    final file = await _file(track);
    if (_indexedPath != file.path) await _load(file);
    final existing = _rows[cue.key];
    if (existing != null &&
        cue.result == null &&
        (existing.result != null || existing.end == cue.end)) {
      return;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '\n${jsonEncode(cue.toJson())}',
      mode: FileMode.append,
      flush: true,
    );
    _rows[cue.key] = cue;
  });

  Future<List<SavedCue>> read(AudioTrack track) => _queue(() async {
    final file = await _file(track);
    await _load(file);
    return _rows.values.toList()..sort((a, b) => compareCueKeys(a.key, b.key));
  });

  Future<void> _load(File file) async {
    final rows = <CueKey, SavedCue>{};
    if (await file.exists()) {
      await for (final line
          in file
              .openRead()
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())) {
        if (line.isEmpty) continue;
        try {
          final cue = SavedCue.fromJson(jsonDecode(line));
          // A fresh partial recognition should not erase an earlier translation.
          if (cue.result != null || rows[cue.key]?.result == null) {
            rows[cue.key] = cue;
          }
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
    }
    _indexedPath = file.path;
    _rows = rows;
  }

  static String vtt(Iterable<SavedCue> rows) {
    String stamp(int ms) {
      final time = [
        ms ~/ 3600000,
        ms ~/ 60000 % 60,
        ms ~/ 1000 % 60,
      ].map((n) => n.toString().padLeft(2, '0')).join(':');
      return '$time.${(ms % 1000).toString().padLeft(3, '0')}';
    }

    final out = StringBuffer('WEBVTT\n\n');
    for (final cue in rows) {
      out.writeln('${stamp(cue.start)} --> ${stamp(cue.end)}');
      out.writeln(
        cue.line.text
            .replaceAll('&', '&amp;')
            .replaceAll('<', '&lt;')
            .replaceAll('>', '&gt;')
            .replaceAll(RegExp(r'[\r\n]+'), '\n'),
      );
      out.writeln();
    }
    return out.toString();
  }
}
