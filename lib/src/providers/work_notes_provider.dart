import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/work_private_note.dart';
import '../services/work_notes_service.dart';

class WorkNotesNotifier extends StateNotifier<Map<int, WorkPrivateNote>> {
  WorkNotesNotifier({WorkNotesService? service})
    : _service = service ?? WorkNotesService.instance,
      super(const {}) {
    _load();
  }

  final WorkNotesService _service;

  Future<void> _load() async {
    final loaded = await _service.loadAll();
    if (!mounted) return;
    state = loaded;
  }

  WorkPrivateNote noteFor(int workId) =>
      state[workId] ?? WorkPrivateNote(workId: workId);

  Future<void> updateMemoAndTags(
    int workId, {
    required String memo,
    required List<String> tags,
  }) async {
    final current = noteFor(workId);
    final updated = current.copyWith(
      memo: memo.trim(),
      tags: tags.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList(),
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _commit(workId, updated);
  }

  Future<void> addBookmark(
    int workId, {
    required String trackId,
    required String trackTitle,
    required int positionMs,
    required String note,
  }) async {
    final current = noteFor(workId);
    final now = DateTime.now().millisecondsSinceEpoch;
    final bookmark = TimestampBookmark(
      id: '${now}_${current.bookmarks.length}',
      trackId: trackId,
      trackTitle: trackTitle,
      positionMs: positionMs.clamp(0, 1 << 30),
      note: note.trim().isEmpty ? '收藏时刻' : note.trim(),
      createdAtMs: now,
    );
    final bookmarks = [...current.bookmarks, bookmark]
      ..sort((a, b) => a.positionMs.compareTo(b.positionMs));
    await _commit(
      workId,
      current.copyWith(bookmarks: bookmarks, updatedAtMs: now),
    );
  }

  Future<void> removeBookmark(int workId, String bookmarkId) async {
    final current = noteFor(workId);
    final bookmarks = current.bookmarks
        .where((b) => b.id != bookmarkId)
        .toList(growable: false);
    await _commit(
      workId,
      current.copyWith(
        bookmarks: bookmarks,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> _commit(int workId, WorkPrivateNote updated) async {
    final next = Map<int, WorkPrivateNote>.from(state);
    if (updated.isEmpty) {
      next.remove(workId);
    } else {
      next[workId] = updated;
    }
    state = next;
    await _service.saveAll(next);
  }
}

final workNotesProvider =
    StateNotifierProvider<WorkNotesNotifier, Map<int, WorkPrivateNote>>(
      (ref) => WorkNotesNotifier(),
    );
