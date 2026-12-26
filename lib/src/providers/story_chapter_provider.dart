import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/audio_track.dart';
import '../models/lyric/lyric_line.dart';
import '../models/story_chapter.dart';
import '../services/story_chapter_service.dart';

class StoryChapterState {
  const StoryChapterState({
    this.trackKey,
    this.chapterSet,
    this.isLoading = false,
    this.isGenerating = false,
    this.error,
  });

  final String? trackKey;
  final StoryChapterSet? chapterSet;
  final bool isLoading;
  final bool isGenerating;
  final String? error;

  List<StoryChapter> get chapters => chapterSet?.chapters ?? const [];

  StoryChapterState copyWith({
    String? trackKey,
    StoryChapterSet? chapterSet,
    bool clearSet = false,
    bool? isLoading,
    bool? isGenerating,
    String? error,
    bool clearError = false,
  }) => StoryChapterState(
    trackKey: trackKey ?? this.trackKey,
    chapterSet: clearSet ? null : (chapterSet ?? this.chapterSet),
    isLoading: isLoading ?? this.isLoading,
    isGenerating: isGenerating ?? this.isGenerating,
    error: clearError ? null : (error ?? this.error),
  );
}

class StoryChapterNotifier extends StateNotifier<StoryChapterState> {
  StoryChapterNotifier({StoryChapterService? service})
    : _service = service ?? StoryChapterService.instance,
      super(const StoryChapterState());

  final StoryChapterService _service;

  Future<void> loadForTrack(AudioTrack? track) async {
    if (track == null) {
      state = const StoryChapterState();
      return;
    }
    final key = StoryChapterService.trackKey(track);
    if (state.trackKey == key && (state.chapterSet != null || state.isGenerating)) {
      return;
    }
    state = StoryChapterState(trackKey: key, isLoading: true);
    final cached = await _service.load(track);
    if (!mounted || state.trackKey != key) return;
    state = state.copyWith(
      chapterSet: cached,
      isLoading: false,
      clearError: true,
    );
  }

  Future<StoryChapterSet?> generate({
    required AudioTrack track,
    required List<LyricLine> lyrics,
    Duration? trackDuration,
  }) async {
    final key = StoryChapterService.trackKey(track);
    state = state.copyWith(
      trackKey: key,
      isGenerating: true,
      clearError: true,
    );
    try {
      final result = await _service.generateFromLyrics(
        track: track,
        lyrics: lyrics,
        trackDuration: trackDuration,
      );
      if (!mounted || state.trackKey != key) return result;
      state = state.copyWith(
        chapterSet: result,
        isGenerating: false,
        clearError: true,
      );
      return result;
    } catch (error) {
      if (!mounted || state.trackKey != key) return null;
      state = state.copyWith(
        isGenerating: false,
        error: error.toString().replaceFirst('Bad state: ', ''),
      );
      return null;
    }
  }

  Future<void> addManualChapter(AudioTrack track, StoryChapter chapter) async {
    final key = StoryChapterService.trackKey(track);
    final existing = state.trackKey == key ? state.chapters : const <StoryChapter>[];
    final updated = [...existing, chapter]
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    final set = StoryChapterSet(
      trackKey: key,
      trackTitle: track.title,
      workId: track.workId,
      generatedAtMs: DateTime.now().millisecondsSinceEpoch,
      chapters: updated,
      source: state.chapterSet?.source ?? 'manual',
    );
    await _service.save(set);
    if (!mounted || state.trackKey != key) return;
    state = state.copyWith(chapterSet: set, clearError: true);
  }

  Future<void> removeChapter(AudioTrack track, int index) async {
    final key = StoryChapterService.trackKey(track);
    if (state.trackKey != key || state.chapterSet == null) return;
    final list = [...state.chapters];
    if (index < 0 || index >= list.length) return;
    list.removeAt(index);
    if (list.isEmpty) {
      await _service.delete(track);
      if (!mounted) return;
      state = state.copyWith(clearSet: true, clearError: true);
      return;
    }
    final set = state.chapterSet!.copyWith(
      chapters: list,
      generatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _service.save(set);
    if (!mounted) return;
    state = state.copyWith(chapterSet: set, clearError: true);
  }
}

final storyChapterProvider =
    StateNotifierProvider<StoryChapterNotifier, StoryChapterState>(
      (ref) => StoryChapterNotifier(),
    );
