import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/audio_track.dart';
import '../models/llm_api_protocol.dart';
import '../models/lyric.dart';
import '../models/local_asr_models.dart';
import '../services/cache_service.dart';
import '../services/deepseek_live.dart';
import '../services/live_archive.dart';
import '../services/local_translate_service.dart';
import '../services/script_attachment.dart';
import '../services/script_reference.dart';
import '../services/local_asr_service.dart';
import '../utils/local_file_url.dart';
import 'audio_provider.dart';
import 'auth_provider.dart';
import 'lyric_provider.dart';
import 'local_asr_provider.dart' show asrHeaders;
import 'settings_provider.dart';

class LiveView {
  LiveView(
    this.track,
    this.rows,
    this.status,
    this.generation, {
    this.saving = false,
    this.saveError = false,
    this.effort = LiveEffort.none,
  });
  final List<SavedCue> rows;
  final LiveEffort effort;
  final bool saving, saveError;
  final int generation;
  final AudioTrack track;
  late final List<LyricLine> lyrics = rows
      .map((r) => r.line)
      .toList(growable: false);
  final String status;
}

typedef LiveTranslationConfig = ({String key, Uri? endpoint, String model});

LiveTranslationConfig? liveTranslationConfig(LLMSettings settings) {
  final env = Platform.environment['DEEPSEEK_API_KEY']?.trim();
  if (env != null && env.isNotEmpty) {
    return (key: env, endpoint: null, model: 'deepseek-flash');
  }
  final uri = Uri.tryParse(settings.apiUrl.trim());
  final model = settings.model.trim();
  if (!isAllowedLlmEndpoint(uri) ||
      settings.apiProtocol != LLMApiProtocol.chatCompletions ||
      settings.apiKey.trim().isEmpty ||
      (uri!.host != 'api.deepseek.com' &&
          !model.toLowerCase().contains('deepseek'))) {
    return null;
  }
  return (
    key: settings.apiKey.trim(),
    endpoint: Uri.parse(settings.apiProtocol.resolveEndpoint(settings.apiUrl)),
    model: model.isEmpty ? 'deepseek-flash' : model,
  );
}

String? deepSeekKey(LLMSettings settings) =>
    liveTranslationConfig(settings)?.key;

final liveSubtitleProvider = StateNotifierProvider<LiveSubtitles, LiveView?>((
  ref,
) {
  final controller = LiveSubtitles(ref);
  ref.listen(
    currentTrackProvider,
    (_, next) => controller.trackChanged(next.valueOrNull),
  );
  ref.listen(positionProvider, (_, next) {
    if (next.hasValue) controller.position(next.requireValue.inMilliseconds);
  });
  ref.listen(isPlayingProvider, (_, playing) {
    if (playing && controller._started) controller._resume = false;
  });
  return controller;
});

final liveArchiveProvider = Provider<LiveArchive>((_) => LiveArchive.instance);
final savedLiveProvider = FutureProvider.autoDispose
    .family<List<SavedCue>, AudioTrack>((ref, track) async {
      final active = ref.watch(liveSubtitleProvider.select((v) => v?.track));
      if (active == track) return const [];
      return ref.watch(liveArchiveProvider).read(track);
    });

// null follows automatic selection. A user's manual choice lasts for this track.
final archiveChoiceProvider = StateProvider.autoDispose
    .family<bool?, AudioTrack>((_, track) => null);
final displayedLiveRowsProvider = Provider<List<SavedCue>?>((ref) {
  final track = ref.watch(currentTrackProvider).valueOrNull;
  if (track == null) return null;
  final choice = ref.watch(archiveChoiceProvider(track));
  final live = ref.watch(liveSubtitleProvider);
  if (live?.track == track) return live!.rows;
  final original = ref.watch(lyricControllerProvider);
  final useSaved = choice ?? (!original.isLoading && original.lyrics.isEmpty);
  if (!useSaved) return null;
  final saved = ref.watch(savedLiveProvider(track)).valueOrNull;
  return saved == null || saved.isEmpty ? null : saved;
});

final playerLyricsProvider = Provider<LyricState>((ref) {
  final rows = ref.watch(displayedLiveRowsProvider);
  final original = ref.watch(lyricControllerProvider);
  if (rows == null) return original;
  return LyricState(
    lyrics: rows.map((r) => r.line).toList(growable: false),
    timelineOffset: original.timelineOffset,
  );
});

class LiveSubtitles extends StateNotifier<LiveView?> {
  LiveSubtitles(
    this.ref, {
    LocalAsrService? asr,
    LocalTranslateService? localTranslate,
    this.createClient = DeepSeekLive.new,
    this.retryDelay = _backoff,
  }) : service = asr ?? LocalAsrService.instance,
       localTranslateService = localTranslate ?? LocalTranslateService.instance,
       super(null);
  static Duration _backoff(int attempt) => Duration(seconds: 1 << attempt);
  final Duration Function(int) retryDelay;
  Timer? _retry;
  LiveTranslationConfig? _config;
  final Ref ref;
  final LocalAsrService service;
  final LocalTranslateService localTranslateService;
  final DeepSeekLive Function(String) createClient;
  bool _useLocalPlamo = false;
  StreamSubscription<Map<Object?, Object?>>? _events;
  DeepSeekLive? _client;
  Timer? _batch, _deadline, _windowTimeout;
  final _display = SplayTreeMap<CueKey, SavedCue>(compareCueKeys);
  LiveEffort _effort = LiveEffort.none;
  int _writing = 0;
  bool _saveError = false;
  int _session = 0;

  void _save(SavedCue cue) {
    final session = _session;
    final track = state!.track;
    _writing++;
    unawaited(
      ref
          .read(liveArchiveProvider)
          .append(track, cue)
          .catchError((Object _) {
            if (session == _session) _saveError = true;
          })
          .whenComplete(() {
            if (!mounted || session != _session || state == null) return;
            _writing--;
            if (_writing == 0) _render();
          }),
    );
  }

  final _lines = <int, LyricLine>{};
  final _results = <int, VerifiedCue>{};
  final _queued = <CueKey>{};
  final _pending = <int>[];
  int _epoch = 0, _cursor = 0, _from = 0, _pos = 0, _seq = 0, _missing = 0;
  bool _busy = false, _end = false, _resume = false;
  String? _job, _lastWindow;
  String? _key;
  String? _failure;
  ScriptReference? _script;
  ScriptAttachment? _scriptAttachment;
  int _batchSize = 6, _preloadSeconds = 30;
  bool _started = false;

  void trackChanged(AudioTrack? track) {
    if (state != null && track != state!.track) stop();
  }

  Future<void> start(
    AudioTrack track,
    String key, {
    bool useLocalPlamo = false,
    ScriptReference? script,
    ScriptAttachment? scriptAttachment,
    LiveTranslationConfig? config,
    LiveEffort effort = LiveEffort.none,
    int batchSize = 6,
    int preloadSeconds = 30,
  }) async {
    stop();
    _useLocalPlamo = useLocalPlamo;
    _key = useLocalPlamo ? '' : key;
    _config = !useLocalPlamo && config?.key == key ? config : null;
    _effort = effort;
    _script = useLocalPlamo ? null : script;
    _scriptAttachment = useLocalPlamo ? null : scriptAttachment;
    _batchSize = batchSize.clamp(1, 8);
    _preloadSeconds = preloadSeconds.clamp(10, 30);
    _pos = ref.read(positionProvider).valueOrNull?.inMilliseconds ?? 0;
    state = LiveView(track, const [], '预载中', _epoch);
    _events = service.events.listen(_event, onError: (_) => _fail('听写事件中断'));
    _resume = ref.read(isPlayingProvider);
    final epoch = _epoch;
    if (_resume) {
      try {
        await ref.read(audioPlayerControllerProvider.notifier).pause();
      } catch (_) {
        if (epoch == _epoch) _resume = false;
      }
    }
    if (!mounted || epoch != _epoch) return;
    _deadline = Timer(Duration(seconds: _preloadSeconds), _release);
    try {
      final saved = await ref.read(liveArchiveProvider).read(track);
      if (!mounted || epoch != _epoch) return;
      for (final cue in saved) {
        _display[cue.key] = cue;
      }
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      _saveError = true;
    }
    _begin(_pos);
  }

  void _release() {
    _deadline?.cancel();
    if (!_resume || !mounted) return;
    _resume = false;
    if (state?.track == ref.read(currentTrackProvider).valueOrNull &&
        !ref.read(isPlayingProvider)) {
      unawaited(
        ref
            .read(audioPlayerControllerProvider.notifier)
            .play()
            .catchError((_) {}),
      );
    }
  }

  void position(int ms) {
    if (state == null || _failure != null) return;
    final jump = (ms - _pos).abs() > 4000;
    _pos = ms;
    if (!_started) return;
    if (jump && (ms < _from || ms > _cursor + 3000)) {
      _begin(ms);
    } else {
      _pump();
    }
  }

  void _begin(int ms) {
    _clearWork();
    if (!_useLocalPlamo && _key!.isNotEmpty) {
      final config = _config;
      _client = config == null
          ? createClient(_key!)
          : DeepSeekLive(_key!, endpoint: config.endpoint, model: config.model);
      _client!.effort = _effort;
      _client!.script = _scriptAttachment;
    }
    _started = true;
    _from = _cursor = ms < 0 ? 0 : ms;
    _render();
    _pump();
  }

  void _pump() {
    if (state == null ||
        _failure != null ||
        _end ||
        _job != null ||
        _cursor - _pos >= 30000 ||
        _pending.length > 12) {
      return;
    }
    final duration =
        ref.read(durationProvider).valueOrNull?.inMilliseconds ?? 0;
    if (duration > 0 && _cursor >= duration) {
      _end = true;
      _endPreview();
      _render();
      return;
    }
    final id = 'live_${DateTime.now().microsecondsSinceEpoch}_$_epoch';
    _job = id;
    _windowTimeout = Timer(const Duration(seconds: 120), () => _fail('音频窗口超时'));
    unawaited(_enqueue(state!.track, id));
  }

  Future<void> _enqueue(AudioTrack track, String id) async {
    try {
      String? path = LocalFileUrl.pathFromUrl(track.url);
      if (path == null && track.url.startsWith('/')) path = track.url;
      if (path == null && track.hash?.isNotEmpty == true) {
        path = await CacheService.getCachedAudioFile(track.hash!);
      }
      if (_job != id) return;
      final uri = Uri.tryParse(track.url);
      if (path == null && uri?.path.toLowerCase().endsWith('.m3u8') == true) {
        _fail('暂不支持 HLS，请下载后使用');
        return;
      }
      final result = await service.enqueueTranscription(
        jobId: id,
        trackId: track.id,
        trackTitle: track.title,
        sourceType: path == null ? 'url' : 'file',
        sourcePathOrUrl: path ?? track.url,
        headers: path == null ? asrHeaders(uri, ref.read(authProvider)) : null,
        outputDir: '.',
        outputBaseName: 'live',
        previewMs: _cursor,
      );
      if (_job != id) {
        _cancel(id);
        return;
      }
      if (result.isFailed) _fail('听写启动失败');
    } catch (_) {
      if (_job == id) _fail('无法读取音频或启动听写');
    }
  }

  void _event(Map<Object?, Object?> event) {
    if (_job == null || event['jobId'] != _job) return;
    if (event['type'] == 'live_cue') {
      final cue = LocalAsrSegmentEvent.fromMap(event);
      if (cue.text.trim().isEmpty || cue.endMs <= cue.startMs) return;
      final line = LyricLine(
        startTime: Duration(milliseconds: _cursor + cue.startMs.round()),
        endTime: Duration(milliseconds: _cursor + cue.endMs.round()),
        text: cue.text,
      );
      final raw = SavedCue(line);
      final existing = _display[raw.key];
      if (existing?.result != null) return;
      if (existing == null || existing.end != raw.end) {
        _display[raw.key] = raw;
        _save(raw);
        _render();
      }
      if ((!_useLocalPlamo && _client == null) || !_queued.add(raw.key)) return;
      final id = ++_seq;
      _lines[id] = line;
      _pending.add(id);
      if (_useLocalPlamo) {
        _flush();
      } else {
        _batch ??= Timer(const Duration(milliseconds: 1500), _flush);
        if (_pending.length >= _batchSize) _flush();
      }
    } else if (event['type'] == 'live_window') {
      if (event['stage'] != 'completed') {
        _fail('听写中断，请检查模型或下载后重试');
        return;
      }
      _windowTimeout?.cancel();
      _lastWindow = _job;
      _job = null;
      final value = event['advanceMs'];
      final advance = value is num && value.isFinite ? value.round() : 0;
      if (advance <= 0) {
        _fail('无法继续读取音频');
        return;
      }
      _cursor += advance;
      _end = event['eof'] == true;
      if (_end) _lastWindow = null;
      _flush();
      _render();
      _pump();
    }
  }

  void _flush() {
    _batch?.cancel();
    _batch = null;
    if (_busy || _pending.isEmpty) return;
    if (_useLocalPlamo) {
      final id = _pending.removeAt(0);
      _busy = true;
      unawaited(_translateLocalPlamo(id, _epoch));
      return;
    }
    if (_client == null) return;
    final ids = _pending.take(_batchSize).toList();
    _pending.removeRange(0, ids.length);
    _busy = true;
    unawaited(_translate(ids, _epoch, _client!));
  }

  Future<void> _translateLocalPlamo(int id, int epoch) async {
    final line = _lines[id];
    if (line == null) {
      _busy = false;
      _flush();
      return;
    }
    final prevLine = id > 1 ? _lines[id - 1] : null;
    final prevContext = prevLine?.text.trim();
    try {
      final res = await localTranslateService.translate(
        line.text,
        prevContext: prevContext,
      );
      if (epoch != _epoch) return;
      final zh = res.text.trim();
      if (zh.isNotEmpty) {
        final cue = VerifiedCue(line.text, zh, 1.0);
        _results[id] = cue;
        final saved = SavedCue(line, cue);
        _display[saved.key] = saved;
        _save(saved);
      } else {
        _missing++;
      }
    } catch (_) {
      if (epoch != _epoch) return;
      _missing++;
    }
    if (epoch != _epoch) return;
    _busy = false;
    _render();
    _flush();
    _pump();
  }

  Future<void> _translate(
    List<int> ids,
    int epoch,
    DeepSeekLive client, [
    int attempt = 0,
  ]) async {
    final remaining = {for (final i in ids) i: _lines[i]!.text};
    final context = [
      for (final line in _script?.matches(remaining.values) ?? const <String>[])
        '参考台本｜$line',
      for (int i = ids.first - 4; i < ids.first; i++)
        if (_lines.containsKey(i)) '上文｜${_results[i]?.ja ?? _lines[i]!.text}',
    ];
    var transient = false;
    try {
      await for (final (id, value) in client.translate(
        Map.of(remaining),
        context: context,
      )) {
        if (epoch != _epoch) return;
        if (remaining.remove(id) == null) continue;
        _results[id] = value;
        final saved = SavedCue(_lines[id]!, value);
        _display[saved.key] = saved;
        _save(saved);
        _render();
      }
    } on HttpException catch (e) {
      if (epoch != _epoch) return;
      if (e.message.contains('401') ||
          e.message.contains('402') ||
          e.message.contains('403')) {
        _fail('DeepSeek 不可用，请检查密钥或余额');
        return;
      }
      transient = RegExp(r'\b(429|5\d\d)\b').hasMatch(e.message);
    } on IOException {
      transient = true;
    } on TimeoutException {
      transient = true;
    } catch (_) {
      // A partial or malformed batch gets one selective retry.
    }
    if (epoch != _epoch) return;
    if (remaining.isNotEmpty && attempt < (transient ? 3 : 1)) {
      void retry() {
        if (epoch != _epoch) return;
        unawaited(
          _translate(remaining.keys.toList(), epoch, client, attempt + 1),
        );
      }

      if (transient) {
        _retry = Timer(retryDelay(attempt), retry);
      } else {
        retry();
      }
      return;
    }
    _missing += remaining.length;
    _busy = false;
    _render();
    _flush();
    _pump();
  }

  void _render() {
    if (state == null) return;
    final ready = (_cursor > _from || _end) && !_busy && _pending.isEmpty;
    final rows = _display.values.toList(growable: false);
    final label =
        _failure ??
        (_end && ready
            ? '已完成'
            : _cursor == _from
            ? '预载中'
            : _useLocalPlamo
            ? '本地随译'
            : _key == ''
            ? '本地听写'
            : '随听随译');
    state = LiveView(
      state!.track,
      rows,
      (!_useLocalPlamo && _key == '')
          ? '$label · ${rows.length} 句'
          : '$label · 已译 ${rows.where((r) => r.result != null).length}/${rows.length}${_missing > 0 ? " · $_missing 句保留原文" : ""}',
      _epoch,
      saving: _writing > 0,
      saveError: _saveError,
      effort: _effort,
    );
    if (ready) _release();
  }

  void _fail(String error) {
    if (state == null) return;
    _endPreview();
    _failure = error;
    unawaited(_events?.cancel());
    _events = null;
    _config = null;
    if (_key != '') _key = null;
    _script = null;
    _scriptAttachment = null;
    _release();
    _render();
    _clearWork();
  }

  void _cancel(String id) {
    unawaited(service.cancelJob(id).catchError((_) => false));
  }

  void _endPreview() {
    final id = _lastWindow;
    _lastWindow = null;
    if (id != null) unawaited(service.endPreview(id).catchError((_) {}));
  }

  void _clearWork() {
    _epoch++;
    _retry?.cancel();
    _queued.clear();
    _batch?.cancel();
    _batch = null;
    _windowTimeout?.cancel();
    _client?.close();
    _client = null;
    if (_useLocalPlamo) {
      unawaited(
        localTranslateService.cancelActiveTranslation().catchError((_) {}),
      );
    }
    if (_job != null) _cancel(_job!);
    _job = null;
    _started = _busy = _end = false;
    _lines.clear();
    _results.clear();

    _pending.clear();
    _missing = 0;
  }

  void stop({bool resume = false}) {
    _endPreview();
    _session++;
    _writing = 0;
    _saveError = false;
    _display.clear();
    _seq = 0;
    if (resume) _release();
    _deadline?.cancel();
    _resume = false;
    _clearWork();
    _useLocalPlamo = false;
    _key = null;
    _config = null;
    _script = null;
    _scriptAttachment = null;
    _failure = null;
    _events?.cancel();
    _events = null;
    state = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
