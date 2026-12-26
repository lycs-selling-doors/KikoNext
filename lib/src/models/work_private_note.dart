class TimestampBookmark {
  const TimestampBookmark({
    required this.id,
    required this.trackId,
    required this.trackTitle,
    required this.positionMs,
    required this.note,
    required this.createdAtMs,
  });

  final String id;
  final String trackId;
  final String trackTitle;
  final int positionMs;
  final String note;
  final int createdAtMs;

  Duration get position => Duration(milliseconds: positionMs);

  Map<String, dynamic> toJson() => {
    'id': id,
    'trackId': trackId,
    'trackTitle': trackTitle,
    'positionMs': positionMs,
    'note': note,
    'createdAtMs': createdAtMs,
  };

  factory TimestampBookmark.fromJson(Map<String, dynamic> json) =>
      TimestampBookmark(
        id: json['id']?.toString() ?? '',
        trackId: json['trackId']?.toString() ?? '',
        trackTitle: json['trackTitle']?.toString() ?? '',
        positionMs: (json['positionMs'] as num?)?.round() ?? 0,
        note: json['note']?.toString() ?? '',
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      );
}

class WorkPrivateNote {
  const WorkPrivateNote({
    required this.workId,
    this.memo = '',
    this.tags = const [],
    this.bookmarks = const [],
    this.updatedAtMs = 0,
  });

  final int workId;
  final String memo;
  final List<String> tags;
  final List<TimestampBookmark> bookmarks;
  final int updatedAtMs;

  bool get isEmpty => memo.trim().isEmpty && tags.isEmpty && bookmarks.isEmpty;

  WorkPrivateNote copyWith({
    String? memo,
    List<String>? tags,
    List<TimestampBookmark>? bookmarks,
    int? updatedAtMs,
  }) => WorkPrivateNote(
    workId: workId,
    memo: memo ?? this.memo,
    tags: tags ?? this.tags,
    bookmarks: bookmarks ?? this.bookmarks,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, dynamic> toJson() => {
    'workId': workId,
    'memo': memo,
    'tags': tags,
    'bookmarks': [for (final b in bookmarks) b.toJson()],
    'updatedAtMs': updatedAtMs,
  };

  factory WorkPrivateNote.fromJson(Map<String, dynamic> json) =>
      WorkPrivateNote(
        workId: (json['workId'] as num?)?.toInt() ?? 0,
        memo: json['memo']?.toString() ?? '',
        tags:
            (json['tags'] as List?)
                ?.map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList(growable: false) ??
            const [],
        bookmarks:
            (json['bookmarks'] as List?)
                ?.whereType<Map>()
                .map(
                  (m) =>
                      TimestampBookmark.fromJson(Map<String, dynamic>.from(m)),
                )
                .toList(growable: false) ??
            const [],
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      );
}
