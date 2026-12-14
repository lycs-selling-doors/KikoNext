/// Offline retrieval. Only the best matching lines can enter a translation request.
class ScriptReference {
  ScriptReference(String source) {
    final tags = RegExp(
      r'\[(?:\d+:\d+(?:[.:]\d+)?|[a-z]+:[^\]]*)\]|<[^>]*>|\{\\[^}]*\}',
      caseSensitive: false,
    );
    final header = RegExp(r'^(?:\d+$|WEBVTT\b|NOTE\b)', caseSensitive: false);
    final cleaned = source
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(RegExp(r'^NOTE\b[^\n]*(?:\n[^\n]+)*', multiLine: true), '');
    for (final raw in cleaned.split(RegExp(r'[\n。！？]+'))) {
      final line = raw.replaceAll(tags, '').trim();
      if (header.hasMatch(line)) continue;
      if (line.length < 3 || line.length > 240 || line.contains('-->')) {
        continue;
      }
      final grams = _grams(line);
      if (grams.length < 2) continue;
      final id = _lines.length;
      _lines.add(line);
      _sizes.add(grams.length);
      for (final gram in grams) {
        (_index[gram] ??= []).add(id);
      }
    }
  }
  final _lines = <String>[];
  final _sizes = <int>[];
  final _index = <String, List<int>>{};
  int get length => _lines.length;

  static Set<String> _grams(String line) {
    final folded = String.fromCharCodes(
      line.runes.map((c) {
        if (c >= 0xff01 && c <= 0xff5e) return c - 0xfee0;
        if (c >= 0x30a1 && c <= 0x30f6) return c - 0x60;
        return c;
      }),
    );
    final text = folded.toLowerCase().replaceAll(
      RegExp(r'[^\p{L}\p{N}]', unicode: true),
      '',
    );
    return {for (var i = 1; i < text.length; i++) text.substring(i - 1, i + 1)};
  }

  List<String> matches(Iterable<String> cues) {
    final found = <String>{};
    for (final cue in cues) {
      final query = _grams(cue);
      if (query.length < 2) continue;
      final counts = <int, int>{};
      for (final gram in query) {
        for (final i in _index[gram] ?? const <int>[]) {
          counts[i] = (counts[i] ?? 0) + 1;
        }
      }
      double best = 0.42;
      int? selected;
      for (final e in counts.entries) {
        final size = _sizes[e.key];
        final dice = 2 * e.value / (query.length + size);
        final overlap = e.value / (query.length < size ? query.length : size);
        final score = (dice + overlap) / 2;
        if (e.value >= 2 && score > best) {
          best = score;
          selected = e.key;
        }
      }
      if (selected != null) found.add(_lines[selected]);
    }
    return found.toList();
  }
}
