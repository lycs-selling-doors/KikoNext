import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/audio_track.dart';
import '../models/local_asr_models.dart';
import '../models/work.dart';
import '../services/cache_service.dart';
import '../services/storage_service.dart';
import '../services/local_asr_service.dart';
import '../services/subtitle_library_service.dart';
import '../utils/local_file_url.dart';
import 'audio_provider.dart';
import 'auth_provider.dart';
import 'lyric_provider.dart';

Map<String, String>? asrHeaders(Uri? uri, AuthState auth) {
  final host = Uri.tryParse(auth.host ?? '');
  if (uri == null ||
      host == null ||
      uri.host.isEmpty ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.scheme != host.scheme ||
      uri.host != host.host ||
      uri.port != host.port) {
    return null;
  }
  final headers = {
    ...StorageService.serverCookieHeaders,
    if (auth.token?.isNotEmpty == true) 'Authorization': 'Bearer ${auth.token}',
  };
  return headers.isEmpty ? null : headers;
}

// Use the same identity as WorkAudioCollector for hashless local files.
String _asrTrackId(AudioTrack track) {
  if (track.hash?.isNotEmpty == true || track.id != track.title) {
    return track.id;
  }
  final root = track.subtitleWorkDirPath;
  final file = track.sourcePath ?? LocalFileUrl.pathFromUrl(track.url);
  if (root == null || file == null || !p.isWithin(root, file)) {
    return track.id;
  }
  return 'local:${p.relative(file, from: root).replaceAll('\\', '/')}';
}

typedef _TrackKey = (String?, String);

_TrackKey _trackKey(AudioTrack track, {int? workId}) {
  final id = track.workId ?? workId;
  final label = id == null ? null : LocalAsrService.formatWorkFolderId(id);
  return (label, _asrTrackId(track));
}

extension _JobIdentity on LocalAsrJob {
  bool matches(_TrackKey key) => trackId.isNotEmpty && (workId, trackId) == key;
}

class LocalAsrState {
  const LocalAsrState({
    required this.runtimeInfo,
    required this.modelStatus,
    required this.settings,
    this.jobs = const [],
    this.logs = const [],
    this.liveSegmentsByJob = const {},
    this.isLoading = true,
    this.isRunningSelfTest = false,
    this.lastSelfTest,
    this.errorMessage,
  });

  final LocalAsrRuntimeInfo runtimeInfo;
  final LocalAsrModelStatus modelStatus;
  final LocalAsrSettings settings;
  final List<LocalAsrJob> jobs;
  final List<LocalAsrLogEntry> logs;
  final Map<String, List<LocalAsrSegmentEvent>> liveSegmentsByJob;
  final bool isLoading;
  final bool isRunningSelfTest;
  final LocalAsrSelfTestResult? lastSelfTest;
  final String? errorMessage;

  factory LocalAsrState.initial() => LocalAsrState(
        runtimeInfo: LocalAsrRuntimeInfo.unsupported(),
        modelStatus: LocalAsrModelStatus.empty(),
        settings: const LocalAsrSettings(),
      );

  LocalAsrJob? get activeJob {
    for (final job in jobs) {
      if (job.isActive) return job;
    }
    return null;
  }

  LocalAsrJob? jobForTrack(AudioTrack track) {
    final key = _trackKey(track);
    for (final job in jobs) {
      if (job.matches(key)) return job;
    }
    return null;
  }

  LocalAsrState withSegment(LocalAsrSegmentEvent segment) {
    final previous = liveSegmentsByJob[segment.jobId] ?? const [];
    return copyWith(liveSegmentsByJob: {
      ...liveSegmentsByJob,
      segment.jobId: [
        ...previous.skip(previous.length > 2 ? previous.length - 2 : 0),
        segment,
      ],
    });
  }

  LocalAsrState withJobs(List<LocalAsrJob> remaining) {
    final ids = remaining.map((job) => job.jobId).toSet();
    return copyWith(
      jobs: remaining,
      liveSegmentsByJob: Map.of(liveSegmentsByJob)
        ..removeWhere((id, _) => !ids.contains(id)),
      clearError: true,
    );
  }

  LocalAsrState copyWith({
    LocalAsrRuntimeInfo? runtimeInfo,
    LocalAsrModelStatus? modelStatus,
    LocalAsrSettings? settings,
    List<LocalAsrJob>? jobs,
    List<LocalAsrLogEntry>? logs,
    Map<String, List<LocalAsrSegmentEvent>>? liveSegmentsByJob,
    bool? isLoading,
    bool? isRunningSelfTest,
    LocalAsrSelfTestResult? lastSelfTest,
    String? errorMessage,
    bool clearError = false,
  }) {
    return LocalAsrState(
      runtimeInfo: runtimeInfo ?? this.runtimeInfo,
      modelStatus: modelStatus ?? this.modelStatus,
      settings: settings ?? this.settings,
      jobs: jobs ?? this.jobs,
      logs: logs ?? this.logs,
      liveSegmentsByJob: liveSegmentsByJob ?? this.liveSegmentsByJob,
      isLoading: isLoading ?? this.isLoading,
      isRunningSelfTest: isRunningSelfTest ?? this.isRunningSelfTest,
      lastSelfTest: lastSelfTest ?? this.lastSelfTest,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class LocalAsrNotifier extends StateNotifier<LocalAsrState> {
  LocalAsrNotifier(this.ref) : super(LocalAsrState.initial()) {
    _init();
  }

  final Ref ref;
  final LocalAsrService _service = LocalAsrService.instance;
  StreamSubscription<Map<Object?, Object?>>? _eventSub;
  final Set<String> _handledCompletions = <String>{};
  final Set<String> _syncedCompletedJobs = <String>{};

  Future<void> _init() async {
    if (!_service.isSupported) {
      state = state.copyWith(isLoading: false);
      return;
    }
    _eventSub = _service.events.listen(_onPlatformEvent);
    await refreshAll();
  }

  Future<void> refreshAll() async {
    if (!_service.isSupported) {
      state = state.copyWith(isLoading: false);
      return;
    }
    try {
      final results = await Future.wait([
        _service.getRuntimeInfo(),
        _service.getModelStatus(),
        _service.getSettings(),
        _service.getJobs(),
        _service.getLogs(limit: 200),
      ]);
      if (!mounted) return;
      final settings = results[2] as LocalAsrSettings;
      final jobs = results[3] as List<LocalAsrJob>;
      state = state.withJobs(jobs).copyWith(
        runtimeInfo: results[0] as LocalAsrRuntimeInfo,
        modelStatus: results[1] as LocalAsrModelStatus,
        settings: settings,
        logs: results[4] as List<LocalAsrLogEntry>,
        isLoading: false,
        clearError: true,
      );
      unawaited(
        _syncCompletedJobDirectories(
          jobs,
          autoSave: settings.autoSaveToSubtitleLibrary,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  void _onPlatformEvent(Map<Object?, Object?> event) {
    if (!mounted) return;
    final type = event['type']?.toString();
    switch (type) {
      case 'job_update':
        final rawJob = event['job'];
        if (rawJob is Map<Object?, Object?>) {
          final updated = LocalAsrJob.fromMap(rawJob);
          final nextJobs = List<LocalAsrJob>.from(state.jobs);
          final idx = nextJobs.indexWhere((j) => j.jobId == updated.jobId);
          if (idx >= 0) {
            nextJobs[idx] = updated;
          } else {
            nextJobs.insert(0, updated);
          }
          state = state.copyWith(jobs: nextJobs);
          if (updated.isCompleted) {
            unawaited(_handleJobCompleted(updated));
          }
        }
        break;
      case 'segment_emitted':
        state = state.withSegment(LocalAsrSegmentEvent.fromMap(event));
        break;
      case 'download_update':
        final rawStatus = event['status'];
        if (rawStatus is Map<Object?, Object?>) {
          state = state.copyWith(
            modelStatus: LocalAsrModelStatus.fromMap(rawStatus),
          );
        }
        break;
      case 'runtime_update':
        final rawRuntime = event['runtime'];
        if (rawRuntime is Map<Object?, Object?>) {
          state = state.copyWith(
            runtimeInfo: LocalAsrRuntimeInfo.fromMap(rawRuntime),
          );
        }
        break;
      case 'log_line':
        final rawEntry = event['entry'];
        if (rawEntry is Map<Object?, Object?>) {
          final entry = LocalAsrLogEntry.fromMap(rawEntry);
          final nextLogs = List<LocalAsrLogEntry>.from(state.logs)..add(entry);
          if (nextLogs.length > 300) {
            nextLogs.removeRange(0, nextLogs.length - 300);
          }
          state = state.copyWith(logs: nextLogs);
        }
        break;
    }
  }

  Future<void> _syncCompletedJobDirectories(
    List<LocalAsrJob> jobs, {
    required bool autoSave,
  }) async {
    if (!autoSave) return;
    final dirs = <String>{};
    for (final job in jobs) {
      if (!job.isCompleted) continue;
      if (!_syncedCompletedJobs.add(job.jobId)) continue;
      final subtitlePath = job.lrcPath ?? job.vttPath;
      if (subtitlePath == null || subtitlePath.isEmpty) continue;
      if (await File(subtitlePath).exists()) {
        dirs.add(p.dirname(subtitlePath));
      }
    }
    if (dirs.isEmpty) return;
    try {
      await SubtitleLibraryService.ensureInitialized();
      for (final dir in dirs) {
        await SubtitleLibraryService.refreshDirectoryCache(dir);
      }
    } catch (_) {}
  }

  Future<void> _handleJobCompleted(LocalAsrJob job) async {
    if (_handledCompletions.contains(job.jobId)) return;
    _handledCompletions.add(job.jobId);
    _syncedCompletedJobs.add(job.jobId);

    final subtitlePath = job.lrcPath ?? job.vttPath;
    if (subtitlePath == null || subtitlePath.isEmpty) return;

    if (state.settings.autoSaveToSubtitleLibrary) {
      try {
        await SubtitleLibraryService.ensureInitialized();
        await SubtitleLibraryService.refreshDirectoryCache(
          p.dirname(subtitlePath),
        );
      } catch (_) {}
    }

    if (!await File(subtitlePath).exists() || !mounted) return;
    final currentTrack = ref.read(currentTrackProvider).valueOrNull;
    if (currentTrack == null || !job.matches(_trackKey(currentTrack))) return;
    try {
      await ref
          .read(lyricControllerProvider.notifier)
          .loadLyricFromLocalFile(subtitlePath);
    } catch (error) {
      if (mounted) state = state.copyWith(errorMessage: error.toString());
    }
  }

  Future<void> startModelDownload({
    String? mirrorMode,
    String? customBaseUrl,
  }) async {
    try {
      final status = await _service.startModelDownload(
        mirrorMode: mirrorMode ?? state.settings.mirrorMode,
        customBaseUrl: customBaseUrl ?? state.settings.customBaseUrl,
      );
      if (mounted) {
        state = state.copyWith(modelStatus: status, clearError: true);
      }
    } catch (e) {
      if (mounted) state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<void> cancelModelDownload() async {
    await _service.cancelModelDownload();
    await refreshAll();
  }

  Future<void> importModelFile(String kind) async {
    try {
      final status = await _service.importModelFile(kind: kind);
      if (mounted) {
        state = state.copyWith(modelStatus: status, clearError: true);
      }
    } catch (e) {
      if (mounted) state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<void> deleteModel() async {
    try {
      final status = await _service.deleteModel();
      final runtime = await _service.getRuntimeInfo();
      if (mounted) {
        state = state.copyWith(
          modelStatus: status,
          runtimeInfo: runtime,
          clearError: true,
        );
      }
    } catch (e) {
      if (mounted) state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<void> _runCommand(Future<Object?> Function() command) async {
    try {
      await command();
      await refreshAll();
    } catch (e) {
      if (mounted) state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<void> selectModel(String id) =>
      _runCommand(() => _service.selectModel(id));

  Future<void> createCustomModel({
    required String displayName,
    required String format,
    String? customPrompt,
  }) => _runCommand(
    () => _service.createCustomModel(
      displayName: displayName,
      format: format,
      customPrompt: customPrompt,
    ),
  );

  Future<void> importCustomModelFile(String id, String kind) => _runCommand(
    () => _service.importCustomModelFile(modelId: id, kind: kind),
  );

  Future<void> deleteCustomModel(String id) =>
      _runCommand(() => _service.deleteCustomModel(id));

  Future<void> importCustomVadModel() =>
      _runCommand(_service.importCustomVadModel);
  Future<void> resetVadModel() => _runCommand(_service.resetVadModel);

  Future<void> pauseAllJobs() => _runCommand(_service.pauseAllJobs);
  Future<void> resumeAllJobs() => _runCommand(_service.resumeAllJobs);
  Future<void> cancelPendingJobs() => _runCommand(_service.cancelPendingJobs);

  Future<void> updateSettings(LocalAsrSettings next) {
    final current = state.settings.toMap();
    return patchSettings({
      for (final entry in next.toMap().entries)
        if (entry.value != current[entry.key]) entry.key: entry.value,
    });
  }

  Future<void> patchSettings(Map<String, Object?> changes) async {
    if (changes.isEmpty) return;
    try {
      final saved = await _service.updateSettings(
        state.settings,
        changes: changes,
      );
      if (mounted) state = state.copyWith(settings: saved, clearError: true);
    } catch (e) {
      if (mounted) state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<LocalAsrSelfTestResult> runHardwareSelfTest() async {
    state = state.copyWith(isRunningSelfTest: true, clearError: true);
    try {
      final res = await _service.runHardwareSelfTest();
      final runtime = await _service.getRuntimeInfo();
      if (mounted) {
        state = state.copyWith(
          isRunningSelfTest: false,
          lastSelfTest: res,
          runtimeInfo: runtime,
        );
      }
      return res;
    } catch (e) {
      if (mounted) {
        state = state.copyWith(
          isRunningSelfTest: false,
          errorMessage: e.toString(),
        );
      }
      return LocalAsrSelfTestResult(
        ok: false,
        backend: state.settings.backendMode,
        offloadedLayers: 0,
        totalLayers: 0,
        loadMs: 0,
        message: e.toString(),
      );
    }
  }

  Future<void> unloadRuntime() async {
    await _service.unloadRuntime();
    final runtime = await _service.getRuntimeInfo();
    if (mounted) {
      state = state.copyWith(runtimeInfo: runtime);
    }
  }

  Future<void> clearLogs() async {
    await _service.clearLogs();
    if (mounted) {
      state = state.copyWith(logs: const []);
    }
  }

  Future<void> refreshLogs() async {
    final logs = await _service.getLogs(limit: 200);
    if (mounted) {
      state = state.copyWith(logs: logs);
    }
  }

  Future<void> pauseJob(String jobId) => _service.pauseJob(jobId);
  Future<void> resumeJob(String jobId) => _service.resumeJob(jobId);
  Future<void> cancelJob(String jobId) => _service.cancelJob(jobId);

  Future<void> clearFinishedJobs() async {
    try {
      final remaining = await _service.clearFinishedJobs();
      if (mounted) {
        state = state.withJobs(remaining);
        final ids = remaining.map((job) => job.jobId).toSet();
        _handledCompletions.retainAll(ids);
        _syncedCompletedJobs.retainAll(ids);
      }
    } catch (e) {
      if (mounted) state = state.copyWith(errorMessage: e.toString());
    }
  }

  final _batchTracksInFlight = <_TrackKey>{};

  Future<int> enqueueTracksBatch(
    List<({AudioTrack track, Work? work, String? outputBaseName})> items,
  ) async {
    var count = 0;
    Object? failure;
    for (final item in items) {
      final key = _trackKey(item.track, workId: item.work?.id);
      if (state.jobs.any(
            (job) => job.matches(key) && (job.isActive || job.isPaused),
          ) ||
          !_batchTracksInFlight.add(key)) {
        continue;
      }
      try {
        final job = await enqueueTrack(
          track: item.track,
          work: item.work,
          outputBaseNameOverride: item.outputBaseName,
        );
        if (job.isFailed) throw StateError(job.error ?? '无法加入听写队列');
        count++;
      } catch (error) {
        failure ??= error;
      } finally {
        _batchTracksInFlight.remove(key);
      }
    }
    if (failure != null) {
      throw StateError('已加入 $count 条，部分任务提交失败：$failure');
    }
    return count;
  }

  Future<LocalAsrJob> enqueueTrack({
    required AudioTrack track,
    Work? work,
    String? outputBaseNameOverride,
  }) async {
    final workId = track.workId ?? work?.id;
    final (workIdLabel, trackId) = _trackKey(track, workId: workId);
    final target = await LocalAsrService.resolveSubtitleOutputTarget(
      workId: workId,
      trackTitle: track.title,
    );

    final uri = Uri.tryParse(track.url);
    var path = LocalFileUrl.pathFromUrl(track.url);
    if (path == null &&
        uri?.scheme != 'http' &&
        uri?.scheme != 'https' &&
        await File(track.url).exists()) {
      path = track.url;
    }
    if (path == null && track.hash?.isNotEmpty == true) {
      path = await CacheService.getCachedAudioFile(track.hash!);
    }
    if (path == null && uri?.path.toLowerCase().endsWith('.m3u8') == true) {
      throw UnsupportedError('暂不支持 HLS，请下载后使用');
    }

    final jobId =
        'asr_${workId ?? 0}_${track.id.hashCode}_${DateTime.now().millisecondsSinceEpoch}';
    final job = await _service.enqueueTranscription(
      jobId: jobId,
      workId: workIdLabel,
      trackId: trackId,
      trackTitle: track.title,
      sourceType: path == null ? 'url' : 'file',
      sourcePathOrUrl: path ?? track.url,
      headers: path == null ? asrHeaders(uri, ref.read(authProvider)) : null,
      outputDir: target.outputDir,
      outputBaseName: target.outputBaseName,
      outputBaseNameOverride: outputBaseNameOverride,
    );
    if (mounted && !state.jobs.any((existing) => existing.jobId == job.jobId)) {
      state = state.copyWith(jobs: [job, ...state.jobs], clearError: true);
    }
    return job;
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    super.dispose();
  }
}

final localAsrProvider =
    StateNotifierProvider<LocalAsrNotifier, LocalAsrState>((ref) {
  return LocalAsrNotifier(ref);
});
