import 'dart:convert';

class StoryChapter {
  const StoryChapter({
    required this.startMs,
    required this.title,
    this.summary = '',
    this.mood = '',
  });

  final int startMs;
  final String title;
  final String summary;
  final String mood;

  Duration get position => Duration(milliseconds: startMs);

  StoryChapter copyWith({
    int? startMs,
    String? title,
    String? summary,
    String? mood,
  }) => StoryChapter(
    startMs: startMs ?? this.startMs,
    title: title ?? this.title,
    summary: summary ?? this.summary,
    mood: mood ?? this.mood,
  );

  Map<String, dynamic> toJson() => {
    'startMs': startMs,
    'title': title,
    if (summary.isNotEmpty) 'summary': summary,
    if (mood.isNotEmpty) 'mood': mood,
  };

  factory StoryChapter.fromJson(Map<String, dynamic> json) => StoryChapter(
    startMs: (json['startMs'] as num?)?.round() ?? 0,
    title: (json['title']?.toString() ?? '').trim(),
    summary: (json['summary']?.toString() ?? '').trim(),
    mood: (json['mood']?.toString() ?? '').trim(),
  );
}

class StoryChapterSet {
  const StoryChapterSet({
    required this.trackKey,
    required this.trackTitle,
    this.workId,
    required this.generatedAtMs,
    required this.chapters,
    this.source = 'ai',
  });

  final String trackKey;
  final String trackTitle;
  final int? workId;
  final int generatedAtMs;
  final List<StoryChapter> chapters;
  final String source; // 'ai' | 'manual'

  StoryChapter? chapterAt(Duration position) {
    if (chapters.isEmpty) return null;
    final ms = position.inMilliseconds;
    StoryChapter? active;
    for (final chapter in chapters) {
      if (chapter.startMs <= ms) {
        active = chapter;
      } else {
        break;
      }
    }
    return active ?? chapters.first;
  }

  StoryChapterSet copyWith({
    List<StoryChapter>? chapters,
    int? generatedAtMs,
    String? source,
  }) => StoryChapterSet(
    trackKey: trackKey,
    trackTitle: trackTitle,
    workId: workId,
    generatedAtMs: generatedAtMs ?? this.generatedAtMs,
    chapters: chapters ?? this.chapters,
    source: source ?? this.source,
  );

  Map<String, dynamic> toJson() => {
    'version': 1,
    'trackKey': trackKey,
    'trackTitle': trackTitle,
    if (workId != null) 'workId': workId,
    'generatedAtMs': generatedAtMs,
    'source': source,
    'chapters': [for (final c in chapters) c.toJson()],
  };

  factory StoryChapterSet.fromJson(Map<String, dynamic> json) {
    final raw = json['chapters'] as List<dynamic>? ?? const [];
    final chapters = raw
        .whereType<Map>()
        .map((m) => StoryChapter.fromJson(Map<String, dynamic>.from(m)))
        .where((c) => c.title.isNotEmpty)
        .toList()
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    return StoryChapterSet(
      trackKey: json['trackKey']?.toString() ?? '',
      trackTitle: json['trackTitle']?.toString() ?? '',
      workId: (json['workId'] as num?)?.toInt(),
      generatedAtMs: (json['generatedAtMs'] as num?)?.toInt() ?? 0,
      source: json['source']?.toString() ?? 'ai',
      chapters: chapters,
    );
  }

  /// Parses an LLM response (JSON array/object or timestamped lines) into
  /// sorted, deduplicated chapters clamped to [maxDurationMs] when known.
  static List<StoryChapter> parseLlmOutput(
    String rawText, {
    int? maxDurationMs,
  }) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return const [];

    final parsed = <StoryChapter>[];
    final jsonCandidate = _extractJsonBlock(trimmed);
    if (jsonCandidate != null) {
      try {
        final decoded = jsonDecode(jsonCandidate);
        final list = decoded is List
            ? decoded
            : (decoded is Map ? decoded['chapters'] as List? : null);
        if (list != null) {
          for (final item in list.whereType<Map>()) {
            final map = Map<String, dynamic>.from(item);
            final startMs = _parseStartMs(map);
            final title = (map['title']?.toString() ?? '').trim();
            if (startMs == null || title.isEmpty) continue;
            parsed.add(
              StoryChapter(
                startMs: _clampMs(startMs, maxDurationMs),
                title: title,
                summary: (map['summary']?.toString() ?? '').trim(),
                mood: (map['mood']?.toString() ?? '').trim(),
              ),
            );
          }
        }
      } catch (_) {}
    }

    if (parsed.isEmpty) {
      final lineRegex = RegExp(
        r'^\s*(?:[-*•\d.)]+\s*)?\[?(\d{1,2}:\d{2}(?::\d{2})?)\]?\s*(.+)$',
      );
      for (final line in trimmed.split('\n')) {
        final match = lineRegex.firstMatch(line);
        if (match == null) continue;
        final ms = parseTimestampToMs(match.group(1)!);
        if (ms == null) continue;
        final rest = match.group(2)!.trim();
        if (rest.isEmpty) continue;
        final parts = rest.split(RegExp(r'\s*[-—–:|｜]\s*'));
        final title = parts.first.trim();
        final summary = parts.length > 1 ? parts.sublist(1).join(' · ').trim() : '';
        if (title.isEmpty) continue;
        parsed.add(
          StoryChapter(
            startMs: _clampMs(ms, maxDurationMs),
            title: title,
            summary: summary,
          ),
        );
      }
    }

    parsed.sort((a, b) => a.startMs.compareTo(b.startMs));
    final deduped = <StoryChapter>[];
    for (final chapter in parsed) {
      if (deduped.isNotEmpty &&
          (chapter.startMs - deduped.last.startMs).abs() < 2000 &&
          deduped.last.title == chapter.title) {
        continue;
      }
      deduped.add(chapter);
    }
    return deduped;
  }

  static int _clampMs(int ms, int? maxDurationMs) {
    final nonNeg = ms < 0 ? 0 : ms;
    if (maxDurationMs != null && maxDurationMs > 0 && nonNeg > maxDurationMs) {
      return maxDurationMs;
    }
    return nonNeg;
  }

  static int? _parseStartMs(Map<String, dynamic> map) {
    final msVal = map['startMs'] ?? map['start_ms'];
    if (msVal is num) return msVal.round();
    final secVal = map['startSec'] ?? map['start_sec'] ?? map['seconds'];
    if (secVal is num) return (secVal * 1000).round();
    final timeStr =
        (map['time'] ?? map['timestamp'] ?? map['start'] ?? '').toString();
    if (timeStr.isNotEmpty) return parseTimestampToMs(timeStr);
    return null;
  }

  static int? parseTimestampToMs(String text) {
    final cleaned = text.trim().replaceAll(RegExp(r'[\[\]]'), '');
    final parts = cleaned.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]);
      final s = double.tryParse(parts[1]);
      if (m == null || s == null) return null;
      return ((m * 60 + s) * 1000).round();
    }
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final s = double.tryParse(parts[2]);
      if (h == null || m == null || s == null) return null;
      return ((h * 3600 + m * 60 + s) * 1000).round();
    }
    return null;
  }

  static String? _extractJsonBlock(String text) {
    final fenced = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
    if (fenced != null) return fenced.group(1)?.trim();
    final startArr = text.indexOf('[');
    final endArr = text.lastIndexOf(']');
    if (startArr >= 0 && endArr > startArr) {
      return text.substring(startArr, endArr + 1);
    }
    final startObj = text.indexOf('{');
    final endObj = text.lastIndexOf('}');
    if (startObj >= 0 && endObj > startObj) {
      return text.substring(startObj, endObj + 1);
    }
    return null;
  }
}
