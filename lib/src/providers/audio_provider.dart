import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/audio_track.dart';
import '../models/audio_gain_settings.dart';
import '../models/audio_tap_playlist_mode.dart';
import '../models/smart_sleep_settings.dart';
import '../models/work.dart';
import '../services/audio_player_service.dart';
import '../services/log_service.dart';
import '../services/playback_history_service.dart';
import '../services/smart_sleep_service.dart';
import 'live_subtitle_provider.dart' show liveSubtitleProvider;
import 'settings_provider.dart';
import 'history_provider.dart';
import 'auth_provider.dart' show kikoeruApiServiceProvider;

final _log = LogService.instance;

// Audio Player Service Provider
final audioPlayerServiceProvider = Provider<AudioPlayerService>((ref) {
  final service = AudioPlayerService.instance;
  return service;
});

// Current Track Provider
final currentTrackProvider = StreamProvider<AudioTrack?>((ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return _withInitialValue(service.currentTrack, service.currentTrackStream);
});

// Player State Provider
final playerStateProvider = StreamProvider<PlayerState>((ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return _withInitialValue(service.playerState, service.playerStateStream);
});

// Position Provider
final positionProvider = StreamProvider<Duration>((ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return _withInitialValue(service.position, service.positionStream);
});

// Duration Provider
final durationProvider = StreamProvider<Duration?>((ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return _withInitialValue(service.duration, service.durationStream);
});

// Queue Provider
final queueProvider = StreamProvider<List<AudioTrack>>((ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return _withInitialValue(service.queue, service.queueStream);
});

Stream<T> _withInitialValue<T>(T initialValue, Stream<T> updates) async* {
  yield initialValue;
  yield* updates;
}

// Playing State Provider (convenience)
final isPlayingProvider = Provider<bool>((ref) {
  final playerState = ref.watch(playerStateProvider);
  return playerState.when(
    data: (state) => state.playing,
    loading: () => false,
    error: (_, __) => false,
  );
});

// Track Loading Provider (true while audio source is being loaded)
final isTrackLoadingProvider = StreamProvider<bool>((ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return service.trackLoadingStream;
});

// Progress Provider (convenience)
final progressProvider = Provider<double>((ref) {
  final position = ref.watch(positionProvider);
  final duration = ref.watch(durationProvider);

  return position.when(
    data: (pos) => duration.when(
      data: (dur) => dur != null && dur.inMilliseconds > 0
          ? pos.inMilliseconds / dur.inMilliseconds
          : 0.0,
      loading: () => 0.0,
      error: (_, __) => 0.0,
    ),
    loading: () => 0.0,
    error: (_, __) => 0.0,
  );
});

/// 是否可以播放下一首（列表未结束或开启了循环模式）
final canSkipNextProvider = Provider<bool>((ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  final audioState = ref.watch(audioPlayerControllerProvider);
  // 监听队列和当前曲目变化
  ref.watch(queueProvider);
  ref.watch(currentTrackProvider);

  // 如果开启了列表循环或单曲循环，始终可以跳转
  if (audioState.repeatMode == LoopMode.all ||
      audioState.repeatMode == LoopMode.one) {
    return true;
  }

  // 否则检查是否还有下一首
  return service.hasNext;
});

// Audio Player Controller
class AudioPlayerController extends StateNotifier<AudioPlayerState> {
  final AudioPlayerService _service;
  final Ref _ref;
  Future<void> _pendingDismissal = Future.value();

  AudioPlayerController(this._service, this._ref)
      : super(const AudioPlayerState()) {
    // 监听防社死设置变化
    _ref.listen<PrivacyModeSettings>(
      privacyModeSettingsProvider,
      (previous, next) {
        // 设置变化时更新音频服务
        _service.updatePrivacySettings(
          enabled: next.enabled,
          blurCover: next.blurCover,
          maskTitle: next.maskTitle,
          customTitle: next.customTitle,
        );
      },
    );

    // 监听音频直通设置变化
    _ref.listen<bool>(
      audioPassthroughProvider,
      (previous, next) {
        if (previous != next) {
          _service.updateAudioSessionConfig(next);
        }
      },
    );

    _ref.listen<AudioHapticsSettings>(
      audioHapticsSettingsProvider,
      (previous, next) {
        if (previous != next) {
          _service.updateHapticsSettings(
            enabled: next.enabled,
            intensity: next.intensity,
          );
        }
      },
    );

    _ref.listen<AudioGainSettings>(
      audioGainSettingsProvider,
      (previous, next) {
        if (previous?.decibels != next.decibels) {
          _service.updateAudioGain(next.decibels);
        }
      },
    );

    // 监听下一首预加载设置变化
    _ref.listen<PreloadNextSettings>(
      preloadNextSettingsProvider,
      (previous, next) {
        if (previous?.mode != next.mode ||
            previous?.customSeconds != next.customSeconds) {
          final seconds = next.effectiveSeconds;
          _service.updatePreloadThreshold(
            seconds == null ? null : Duration(seconds: seconds),
          );
        }
      },
    );
  }

  Future<void> initialize() async {
    // Notification permission is an Android-only requirement here. The
    // permission_handler Apple implementation is iOS-only, so requesting it
    // on macOS aborts audio initialization before session restoration.
    if (Platform.isAndroid) {
      await Permission.notification.request();
    }

    await _service.initialize();

    // 初始化时应用当前的防社死设置
    final privacySettings = _ref.read(privacyModeSettingsProvider);
    await _service.updatePrivacySettings(
      enabled: privacySettings.enabled,
      blurCover: privacySettings.blurCover,
      maskTitle: privacySettings.maskTitle,
      customTitle: privacySettings.customTitle,
    );

    final hapticsSettings = _ref.read(audioHapticsSettingsProvider);
    await _service.updateHapticsSettings(
      enabled: hapticsSettings.enabled,
      intensity: hapticsSettings.intensity,
    );

    await _service.updateAudioSessionConfig(
      _ref.read(audioPassthroughProvider),
    );
    await _service.updateAudioGain(
      _ref.read(audioGainSettingsProvider).decibels,
    );

    // 初始化时应用当前的下一首预加载阈值
    final preloadSettings = _ref.read(preloadNextSettingsProvider);
    final preloadSeconds = preloadSettings.effectiveSeconds;
    _service.updatePreloadThreshold(
      preloadSeconds == null ? null : Duration(seconds: preloadSeconds),
    );

    // Restore only after privacy and output settings are active. Restored
    // sessions stay paused until the user explicitly resumes playback.
    await _service.restorePlaybackSession();

    // Listen to player state changes
    _service.playerStateStream.listen((playerState) {
      // Force a state update to trigger UI rebuild
      state = state.copyWith();
    });
  }

  void _notifySmartSleepInteraction() {
    if (_ref.read(sleepTimerProvider).isSmartSleep) {
      unawaited(
        _ref.read(sleepTimerProvider.notifier).notifyUserInteraction(),
      );
    }
  }

  Future<void> playTrack(AudioTrack track) async {
    _notifySmartSleepInteraction();
    await _pendingDismissal;
    final playlistMode = await _ref
        .read(audioTapPlaylistModeProvider.notifier)
        .getMode();
    final shouldAppend =
        playlistMode != AudioTapPlaylistMode.replaceQueue && queue.isNotEmpty;

    if (shouldAppend) {
      final indexMap = await _service.appendTracks([track]);
      final targetIndex = indexMap[track.id];
      if (targetIndex != null) {
        await _service.skipToIndex(targetIndex);
      }
    } else {
      await _service.updateQueue([track]);
      await _service.play();
    }
    _ref.read(miniPlayerVisibilityProvider.notifier).show();

    // Ensure single-track plays are recorded to history.
    if (track.workId != null) {
      try {
        final api = _ref.read(kikoeruApiServiceProvider);
        final json = await api.getWork(track.workId!);
        final work = Work.fromJson(json);
        // Fire-and-forget: record history (don't block the UI)
        _ref.read(historyProvider.notifier).addOrUpdate(work,
            track: track, positionMs: _service.position.inMilliseconds);
      } catch (e) {
        _log.captureOutput(
            'Failed to record history for playTrack (id=${track.workId}): $e');
      }
    }
  }

  Future<void> playTracks(List<AudioTrack> tracks,
      {int startIndex = 0,
      Work? work,
      AudioTapPlaylistMode? playlistMode}) async {
    _notifySmartSleepInteraction();
    await _pendingDismissal;
    if (tracks.isEmpty) return;

    final AudioTapPlaylistMode effectiveMode = playlistMode ??
        await _ref.read(audioTapPlaylistModeProvider.notifier).getMode();
    final selectedIndex = startIndex.clamp(0, tracks.length - 1);
    final selectedTrack = tracks[selectedIndex];
    final queueTracks = effectiveMode == AudioTapPlaylistMode.appendSingle
        ? <AudioTrack>[selectedTrack]
        : tracks;
    final queueStartIndex =
        effectiveMode == AudioTapPlaylistMode.appendSingle ? 0 : selectedIndex;

    _log.captureOutput(
        '[AudioController] playTracks调用: ${queueTracks.length}个轨道, '
        'startIndex=$queueStartIndex, mode=${effectiveMode.name}');
    _log.captureOutput(
        '[AudioController] 第一个轨道: title="${queueTracks.first.title}", '
        'url="${queueTracks.first.url}"');

    final shouldAppend = effectiveMode != AudioTapPlaylistMode.replaceQueue &&
        queue.isNotEmpty;

    if (shouldAppend) {
      final indexMap = await _service.appendTracks(queueTracks);
      final targetTrack = queueTracks[queueStartIndex];
      final targetIndex = indexMap[targetTrack.id];
      if (targetIndex != null) {
        await _service.skipToIndex(targetIndex);
      }
    } else {
      await _service.updateQueue(queueTracks, startIndex: queueStartIndex);
      _log.captureOutput('[AudioController] updateQueue完成');
      await _service.play();
      _log.captureOutput('[AudioController] play完成');
    }
    _ref.read(miniPlayerVisibilityProvider.notifier).show();

    if (work != null) {
      _ref.read(historyProvider.notifier).addOrUpdate(work);
    }
  }

  Future<void> play() async {
    _notifySmartSleepInteraction();
    await _pendingDismissal;
    await _service.play();
    _ref.read(miniPlayerVisibilityProvider.notifier).show();
  }

  Future<void> pause() async {
    await _service.pause();
    // 暂停时立即落盘历史
    PlaybackHistoryService.instance.onPaused();
  }

  Future<void> stop() async {
    await _service.stop();
    // 停止时立即落盘历史
    PlaybackHistoryService.instance.onStopped();
  }

  Future<void> dismissMiniPlayer() {
    _ref.read(miniPlayerVisibilityProvider.notifier).hide();
    final historyFlush = PlaybackHistoryService.instance.onStopped();
    final clearing = _service.clearQueue();
    final dismissal = Future.wait([historyFlush, clearing]).then<void>((_) {});
    _pendingDismissal = dismissal.catchError((Object error) {
      _log.captureOutput('[AudioController] Mini Player dismissal failed: $error');
    });
    return dismissal;
  }

  Future<void> seek(Duration position) async {
    _notifySmartSleepInteraction();
    await _service.seek(position);
  }

  /// seek 并立即持久化历史（用于用户显式拖动进度条）
  Future<void> seekAndPersist(Duration position) async {
    _notifySmartSleepInteraction();
    await _service.seek(position);
    await PlaybackHistoryService.instance.onSeekCommitted(position);
  }

  Future<void> seekForward(Duration duration) async {
    _notifySmartSleepInteraction();
    await _service.seekForward(duration);
  }

  Future<void> seekBackward(Duration duration) async {
    _notifySmartSleepInteraction();
    await _service.seekBackward(duration);
  }

  Future<void> skipToNext() async {
    _notifySmartSleepInteraction();
    await _service.skipToNext();
  }

  Future<void> skipToPrevious() async {
    _notifySmartSleepInteraction();
    await _service.skipToPrevious();
  }

  Future<void> skipToIndex(int index) async {
    _notifySmartSleepInteraction();
    await _service.skipToIndex(index);
  }

  Future<void> removeTrackAt(int index) async {
    await _service.removeTrackAt(index);
  }

  Future<void> moveTrack(int oldIndex, int newIndex) async {
    await _service.moveTrack(oldIndex, newIndex);
  }

  Future<void> setRepeatMode(LoopMode mode) async {
    await _service.setRepeatMode(mode);
    state = state.copyWith(repeatMode: mode);
  }

  Future<void> setShuffleMode(bool enabled) async {
    await _service.setShuffleMode(enabled);
    state = state.copyWith(shuffleMode: enabled);
  }

  Future<void> setVolume(double volume) async {
    await _service.setVolume(volume);
    state = state.copyWith(volume: volume);
  }

  Future<void> setSpeed(double speed) async {
    await _service.setSpeed(speed);
    state = state.copyWith(speed: speed);
  }

  // Getters to expose service state
  bool get isPlaying => _service.playing;
  PlayerState get playerState => _service.playerState;
  AudioTrack? get currentTrack => _service.currentTrack;
  List<AudioTrack> get queue => _service.queue;
  Stream<PlayerState> get playerStateStream => _service.playerStateStream;
  Stream<AudioTrack?> get currentTrackStream => _service.currentTrackStream;
}

// Audio Player State
class AudioPlayerState {
  final LoopMode repeatMode;
  final bool shuffleMode;
  final double volume;
  final double speed;

  const AudioPlayerState({
    this.repeatMode = LoopMode.off,
    this.shuffleMode = false,
    this.volume = 1.0,
    this.speed = 1.0,
  });

  AudioPlayerState copyWith({
    LoopMode? repeatMode,
    bool? shuffleMode,
    double? volume,
    double? speed,
  }) {
    return AudioPlayerState(
      repeatMode: repeatMode ?? this.repeatMode,
      shuffleMode: shuffleMode ?? this.shuffleMode,
      volume: volume ?? this.volume,
      speed: speed ?? this.speed,
    );
  }
}

// Audio Player Controller Provider
final audioPlayerControllerProvider =
    StateNotifierProvider<AudioPlayerController, AudioPlayerState>((ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return AudioPlayerController(service, ref);
});

// MiniPlayer Visibility Controller
class MiniPlayerVisibilityController extends StateNotifier<bool> {
  MiniPlayerVisibilityController() : super(true);

  void show() => state = true;
  void hide() => state = false;
}

// MiniPlayer Visibility Provider
final miniPlayerVisibilityProvider =
    StateNotifierProvider<MiniPlayerVisibilityController, bool>((ref) {
  return MiniPlayerVisibilityController();
});

// Sleep Timer Controller
class SleepTimerController extends StateNotifier<SleepTimerState> {
  static const Duration _fadeTickInterval = Duration(milliseconds: 200);

  final AudioPlayerService _service;
  final Future<void> Function() pause;
  final DateTime Function() _now;
  final SmartSleepBridge _smartSleepBridge;
  final Future<void> Function(double multiplier) _setFadeMultiplier;
  final void Function()? onSleepStopSideEffects;

  Timer? _timer;
  Timer? _countdownTimer;
  StreamSubscription? _trackSubscription;
  StreamSubscription<void>? _trackEndSubscription;

  StreamSubscription<SmartSleepNativeEvent>? _smartEventSub;
  Timer? _smartUiTimer;
  Timer? _fadeTimer;
  DateTime? _lastStillSyncAt;
  Duration _lastStillSyncElapsed = Duration.zero;
  int _fadeGeneration = 0;

  SleepTimerController(
    this._service, {
    required this.pause,
    DateTime Function()? now,
    SmartSleepBridge? smartSleepBridge,
    Future<void> Function(double multiplier)? setFadeMultiplier,
    this.onSleepStopSideEffects,
  }) : _now = now ?? DateTime.now,
       _smartSleepBridge =
           smartSleepBridge ?? MethodChannelSmartSleepBridge.instance,
       _setFadeMultiplier =
           setFadeMultiplier ?? _service.setSleepFadeMultiplier,
       super(const SleepTimerState());

  /// 设置定时器（按时长）
  void setTimer(Duration duration, {bool finishCurrentTrack = false}) {
    final endTime = _now().add(duration);
    _setTimerInternal(
      endTime,
      mode: SleepTimerMode.duration,
      finishCurrentTrack: finishCurrentTrack,
    );
  }

  /// 设置定时器（按指定时间）
  void setTimerUntil(DateTime targetTime, {bool finishCurrentTrack = false}) {
    _setTimerInternal(
      targetTime,
      mode: SleepTimerMode.until,
      finishCurrentTrack: finishCurrentTrack,
    );
  }

  /// 开启智能入睡停播
  Future<bool> startSmartSleep(
    SmartSleepSettings settings, {
    Duration? stillDurationOverride,
  }) async {
    cancelTimer();

    _smartEventSub = _smartSleepBridge.events.listen(
      _handleSmartSleepEvent,
      onError: (Object error) {
        _log.captureOutput('[SmartSleep] Event stream error: $error');
      },
    );

    SmartSleepNativeEvent? initial;
    try {
      initial = await _smartSleepBridge.start(
        settings,
        stillDurationOverride: stillDurationOverride,
      );
    } catch (error) {
      _log.captureOutput('[SmartSleep] Failed to start: $error');
      cancelTimer();
      return false;
    }

    if (initial == null) {
      cancelTimer();
      return false;
    }

    final target = stillDurationOverride ?? settings.stillDuration;
    final initialPhase = _mapNativePhase(initial.phase);
    _lastStillSyncAt = _now();
    _lastStillSyncElapsed = initial.stillElapsed;

    state = SleepTimerState(
      isActive: true,
      mode: SleepTimerMode.smartSleep,
      smartSleepPhase: initialPhase,
      stillElapsed: initial.stillElapsed,
      stillTarget: initial.stillTarget > Duration.zero
          ? initial.stillTarget
          : target,
      totalElapsed: initial.totalElapsed,
      maxDuration: settings.maxDuration,
      remainingTime: _computeSmartRemaining(
        initialPhase,
        initial.stillElapsed,
        initial.stillTarget > Duration.zero ? initial.stillTarget : target,
        null,
      ),
      smartSleepSettings: settings,
    );

    _startSmartUiTicker();
    return true;
  }

  /// 在智能入睡运行中热更新设置（例如切换灵敏度、淡出时长等）
  Future<void> updateSmartSleepSettings(SmartSleepSettings settings) async {
    if (!state.isSmartSleep) return;
    state = state.copyWith(
      smartSleepSettings: settings,
      stillTarget: settings.stillDuration,
      maxDuration: settings.maxDuration,
    );
    try {
      final updated = await _smartSleepBridge.updateConfig(settings);
      if (updated != null && state.isSmartSleep) {
        _applySmartSnapshot(updated);
      }
    } catch (error) {
      _log.captureOutput('[SmartSleep] Failed to update config: $error');
    }
  }

  /// 通知原生检测器发生用户主动交互（重置静止计时；若在淡出期则立刻恢复音量）
  Future<void> notifyUserInteraction() async {
    if (!state.isSmartSleep) return;
    if (state.isFadingOut) {
      _cancelFadeAndRestore();
    }
    try {
      final updated = await _smartSleepBridge.notifyUserInteraction();
      if (updated != null && state.isSmartSleep) {
        _applySmartSnapshot(updated);
      }
    } catch (error) {
      _log.captureOutput(
        '[SmartSleep] Failed to notify user interaction: $error',
      );
    }
  }

  void _handleSmartSleepEvent(SmartSleepNativeEvent event) {
    if (!state.isSmartSleep) return;

    switch (event.event) {
      case SmartSleepNativeEventType.sleepTriggered:
      case SmartSleepNativeEventType.maxDurationTriggered:
        if (!state.isFadingOut) {
          _applySmartSnapshot(event, overridePhase: SmartSleepPhase.fadingOut);
          _beginFadeOut();
        }
        return;

      case SmartSleepNativeEventType.motionReset:
      case SmartSleepNativeEventType.screenOnReset:
      case SmartSleepNativeEventType.interactionReset:
        if (state.isFadingOut) {
          _cancelFadeAndRestore();
        }
        _applySmartSnapshot(event);
        return;

      case SmartSleepNativeEventType.snapshot:
      case SmartSleepNativeEventType.progress:
        if (!state.isFadingOut) {
          _applySmartSnapshot(event);
        }
        return;
    }
  }

  void _applySmartSnapshot(
    SmartSleepNativeEvent event, {
    SmartSleepPhase? overridePhase,
  }) {
    final phase = overridePhase ?? _mapNativePhase(event.phase);
    final target = event.stillTarget > Duration.zero
        ? event.stillTarget
        : (state.stillTarget ?? state.smartSleepSettings.stillDuration);
    final elapsed = event.stillElapsed > target ? target : event.stillElapsed;

    _lastStillSyncAt = _now();
    _lastStillSyncElapsed = elapsed;

    final nextFadeRemaining = phase == SmartSleepPhase.fadingOut
        ? (state.fadeRemaining ?? state.smartSleepSettings.fadeOutDuration)
        : null;
    final nextRemaining = _computeSmartRemaining(
      phase,
      elapsed,
      target,
      nextFadeRemaining,
    );

    state = state.copyWith(
      isActive: true,
      mode: SleepTimerMode.smartSleep,
      smartSleepPhase: phase,
      stillElapsed: elapsed,
      stillTarget: target,
      totalElapsed: event.totalElapsed,
      maxDuration: event.maxDuration,
      fadeRemaining: nextFadeRemaining,
      clearFadeRemaining: phase != SmartSleepPhase.fadingOut,
      remainingTime: nextRemaining,
      clearRemainingTime: nextRemaining == null,
    );
  }

  void _startSmartUiTicker() {
    _smartUiTimer?.cancel();
    _smartUiTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!state.isSmartSleep ||
          state.smartSleepPhase != SmartSleepPhase.detectingStillness) {
        return;
      }
      final syncAt = _lastStillSyncAt;
      final target = state.stillTarget;
      if (syncAt == null || target == null) return;

      final delta = _now().difference(syncAt);
      if (delta.isNegative) return;
      final interpolated = _lastStillSyncElapsed + delta;
      final clamped = interpolated > target ? target : interpolated;
      state = state.copyWith(
        stillElapsed: clamped,
        remainingTime: _computeSmartRemaining(
          SmartSleepPhase.detectingStillness,
          clamped,
          target,
          null,
        ),
      );
    });
  }

  void _beginFadeOut() {
    final fadeDuration = state.smartSleepSettings.fadeOutDuration;
    final generation = ++_fadeGeneration;
    _fadeTimer?.cancel();
    _fadeTimer = null;

    if (fadeDuration <= Duration.zero || !_service.playing) {
      unawaited(_executeSmartSleepPause(generation));
      return;
    }

    final fadeStart = _now();
    final totalMs = fadeDuration.inMilliseconds;
    state = state.copyWith(
      smartSleepPhase: SmartSleepPhase.fadingOut,
      fadeRemaining: fadeDuration,
      remainingTime: fadeDuration,
    );

    _fadeTimer = Timer.periodic(_fadeTickInterval, (timer) {
      if (generation != _fadeGeneration || !state.isFadingOut) {
        timer.cancel();
        return;
      }

      final elapsed = _now().difference(fadeStart);
      final progress = (elapsed.inMilliseconds / totalMs).clamp(0.0, 1.0);
      final remainingMs = math.max(0, totalMs - elapsed.inMilliseconds);
      final remaining = Duration(milliseconds: remainingMs);

      // Smooth cosine roll-off sounds gentler on ASMR listening than linear ramp.
      final multiplier = progress >= 1.0
          ? 0.0
          : math.cos(progress * (math.pi / 2.0)).clamp(0.0, 1.0);
      unawaited(_setFadeMultiplier(multiplier));

      state = state.copyWith(
        fadeRemaining: remaining,
        remainingTime: remaining,
      );

      if (progress >= 1.0) {
        timer.cancel();
        _fadeTimer = null;
        unawaited(_executeSmartSleepPause(generation));
      }
    });
  }

  void _cancelFadeAndRestore() {
    _fadeGeneration++;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    unawaited(_setFadeMultiplier(1.0));
  }

  Future<void> _executeSmartSleepPause(int generation) async {
    if (generation != _fadeGeneration || !state.isSmartSleep) return;
    final shouldStopLiveSubtitle =
        state.smartSleepSettings.stopLiveSubtitleOnSleep;

    // Start pausing while output multiplier is still at 0 so there is no pop.
    final pausing = Future<void>.sync(pause);
    _cancelTimerInternal(restoreFade: false);

    if (shouldStopLiveSubtitle) {
      try {
        onSleepStopSideEffects?.call();
      } catch (error) {
        _log.captureOutput('[SmartSleep] Stop side-effect failed: $error');
      }
    }

    try {
      await pausing;
    } catch (error) {
      _log.captureOutput('[SmartSleep] Failed to pause playback: $error');
    } finally {
      try {
        await _setFadeMultiplier(1.0);
      } catch (error) {
        _log.captureOutput('[SmartSleep] Failed to restore volume: $error');
      }
    }
  }

  static SmartSleepPhase _mapNativePhase(String raw) {
    switch (raw) {
      case 'detecting_stillness':
        return SmartSleepPhase.detectingStillness;
      case 'triggered':
        return SmartSleepPhase.fadingOut;
      case 'waiting_screen_off':
      default:
        return SmartSleepPhase.waitingScreenOff;
    }
  }

  static Duration? _computeSmartRemaining(
    SmartSleepPhase phase,
    Duration elapsed,
    Duration target,
    Duration? fadeRemaining,
  ) {
    switch (phase) {
      case SmartSleepPhase.fadingOut:
        return fadeRemaining ?? Duration.zero;
      case SmartSleepPhase.detectingStillness:
        final left = target - elapsed;
        return left.isNegative ? Duration.zero : left;
      case SmartSleepPhase.waitingScreenOff:
      case SmartSleepPhase.idle:
        return null;
    }
  }

  /// 内部方法：设置定时器到指定时间
  void _setTimerInternal(
    DateTime endTime, {
    required SleepTimerMode mode,
    bool finishCurrentTrack = false,
  }) {
    // 取消现有定时器（含智能入睡）
    cancelTimer();

    final duration = endTime.difference(_now());

    // 如果时间已经过了，则不设置
    if (duration.isNegative || duration.inSeconds < 1) {
      return;
    }

    // 设置主定时器 - 到时间后暂停播放
    _timer = Timer(duration, () {
      if (state.finishCurrentTrack) {
        _waitForTrackEndAndPause();
      } else {
        unawaited(_pauseAndCancel());
      }
    });

    // 设置倒计时更新定时器 - 每秒更新一次剩余时间
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final remaining = endTime.difference(_now());
      if (remaining.isNegative) {
        timer.cancel();
        return;
      }
      state = SleepTimerState(
        isActive: true,
        mode: mode,
        endTime: endTime,
        remainingTime: remaining,
        finishCurrentTrack: finishCurrentTrack,
      );
    });

    state = SleepTimerState(
      isActive: true,
      mode: mode,
      endTime: endTime,
      remainingTime: duration,
      finishCurrentTrack: finishCurrentTrack,
    );

    if (finishCurrentTrack) {
      // Check the wall-clock deadline even if a background Timer callback is late.
      _trackEndSubscription = _service.trackEndStream.listen((_) {
        if (!_now().isBefore(endTime)) {
          unawaited(_pauseAndCancel());
        }
      });
    }
  }

  /// 等待当前音轨播放结束并暂停
  void _waitForTrackEndAndPause() {
    _timer?.cancel();
    _timer = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;

    final initialTrack = _service.currentTrack;

    if (initialTrack == null ||
        !_service.playing ||
        _service.playerState.processingState == ProcessingState.completed) {
      unawaited(_pauseAndCancel());
      return;
    }

    state = state.copyWith(
      waitingForTrackEnd: true,
      remainingTime: Duration.zero,
    );

    _trackSubscription?.cancel();
    _trackSubscription = _service.currentTrackStream.listen((track) {
      // 当音轨发生变化（切换到下一首或停止）时暂停
      if (track?.id != initialTrack.id) {
        unawaited(_pauseAndCancel());
      }
    });
  }

  Future<void> _pauseAndCancel() async {
    // Start pausing synchronously so completion cannot advance the queue.
    final pausing = Future<void>.sync(pause);
    cancelTimer();
    try {
      await pausing;
    } catch (error) {
      _log.captureOutput('[SleepTimer] Failed to pause playback: $error');
    }
  }

  /// 取消定时器（兼容普通定时与智能入睡）
  void cancelTimer() {
    _cancelTimerInternal(restoreFade: true);
  }

  void _cancelTimerInternal({required bool restoreFade}) {
    final wasSmartSleep = state.isSmartSleep || _smartEventSub != null;
    final wasFading = _fadeTimer != null || state.isFadingOut;

    _timer?.cancel();
    _timer = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _trackSubscription?.cancel();
    _trackSubscription = null;
    _trackEndSubscription?.cancel();
    _trackEndSubscription = null;

    _fadeGeneration++;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _smartUiTimer?.cancel();
    _smartUiTimer = null;
    _smartEventSub?.cancel();
    _smartEventSub = null;
    _lastStillSyncAt = null;
    _lastStillSyncElapsed = Duration.zero;

    if (wasSmartSleep) {
      unawaited(_smartSleepBridge.stop());
    }
    if (restoreFade && wasFading) {
      unawaited(_setFadeMultiplier(1.0));
    }

    state = const SleepTimerState();
  }

  /// 添加时间（延长定时器）
  void addTime(Duration duration) {
    if (state.isActive && !state.isSmartSleep && state.endTime != null) {
      final now = _now();
      final baseTime = state.endTime!.isAfter(now) ? state.endTime! : now;
      final newEndTime = baseTime.add(duration);

      // 重新设置定时器，并保持当前的"播完暂停"状态
      setTimerUntil(newEndTime, finishCurrentTrack: state.finishCurrentTrack);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _countdownTimer?.cancel();
    _trackSubscription?.cancel();
    _trackEndSubscription?.cancel();
    _fadeGeneration++;
    _fadeTimer?.cancel();
    _smartUiTimer?.cancel();
    _smartEventSub?.cancel();
    if (state.isSmartSleep) {
      unawaited(_smartSleepBridge.stop());
    }
    super.dispose();
  }
}

// Sleep Timer State
class SleepTimerState {
  final bool isActive;
  final SleepTimerMode mode;
  final DateTime? endTime;
  final Duration? remainingTime;
  final bool finishCurrentTrack;
  final bool waitingForTrackEnd;
  final SmartSleepPhase smartSleepPhase;
  final Duration? stillElapsed;
  final Duration? stillTarget;
  final Duration? totalElapsed;
  final Duration? maxDuration;
  final Duration? fadeRemaining;
  final SmartSleepSettings smartSleepSettings;

  const SleepTimerState({
    this.isActive = false,
    this.mode = SleepTimerMode.duration,
    this.endTime,
    this.remainingTime,
    this.finishCurrentTrack = false,
    this.waitingForTrackEnd = false,
    this.smartSleepPhase = SmartSleepPhase.idle,
    this.stillElapsed,
    this.stillTarget,
    this.totalElapsed,
    this.maxDuration,
    this.fadeRemaining,
    this.smartSleepSettings = const SmartSleepSettings(),
  });

  bool get isSmartSleep => isActive && mode == SleepTimerMode.smartSleep;
  bool get isFadingOut =>
      isSmartSleep && smartSleepPhase == SmartSleepPhase.fadingOut;

  double get stillnessProgress {
    final elapsed = stillElapsed?.inMilliseconds ?? 0;
    final target = stillTarget?.inMilliseconds ?? 0;
    if (target <= 0) return 0.0;
    return (elapsed / target).clamp(0.0, 1.0);
  }

  SleepTimerState copyWith({
    bool? isActive,
    SleepTimerMode? mode,
    DateTime? endTime,
    Duration? remainingTime,
    bool clearRemainingTime = false,
    bool? finishCurrentTrack,
    bool? waitingForTrackEnd,
    SmartSleepPhase? smartSleepPhase,
    Duration? stillElapsed,
    Duration? stillTarget,
    Duration? totalElapsed,
    Duration? maxDuration,
    Duration? fadeRemaining,
    bool clearFadeRemaining = false,
    SmartSleepSettings? smartSleepSettings,
  }) {
    return SleepTimerState(
      isActive: isActive ?? this.isActive,
      mode: mode ?? this.mode,
      endTime: endTime ?? this.endTime,
      remainingTime: clearRemainingTime
          ? null
          : (remainingTime ?? this.remainingTime),
      finishCurrentTrack: finishCurrentTrack ?? this.finishCurrentTrack,
      waitingForTrackEnd: waitingForTrackEnd ?? this.waitingForTrackEnd,
      smartSleepPhase: smartSleepPhase ?? this.smartSleepPhase,
      stillElapsed: stillElapsed ?? this.stillElapsed,
      stillTarget: stillTarget ?? this.stillTarget,
      totalElapsed: totalElapsed ?? this.totalElapsed,
      maxDuration: maxDuration ?? this.maxDuration,
      fadeRemaining: clearFadeRemaining
          ? null
          : (fadeRemaining ?? this.fadeRemaining),
      smartSleepSettings: smartSleepSettings ?? this.smartSleepSettings,
    );
  }

  String get formattedTime {
    if (remainingTime == null) return '';

    final hours = remainingTime!.inHours;
    final minutes = remainingTime!.inMinutes.remainder(60);
    final seconds = remainingTime!.inSeconds.remainder(60);

    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    } else {
      return '$minutes:${seconds.toString().padLeft(2, '0')}';
    }
  }

  String get formattedStillElapsed {
    final d = stillElapsed ?? Duration.zero;
    final minutes = d.inMinutes;
    final seconds = d.inSeconds.remainder(60);
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  String get formattedStillTarget {
    final d = stillTarget ?? smartSleepSettings.stillDuration;
    final minutes = d.inMinutes;
    final seconds = d.inSeconds.remainder(60);
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

final smartSleepSupportedProvider = FutureProvider<bool>((ref) async {
  return MethodChannelSmartSleepBridge.instance.isSupported();
});

// Sleep Timer Provider
final sleepTimerProvider =
    StateNotifierProvider<SleepTimerController, SleepTimerState>((ref) {
      return SleepTimerController(
        ref.read(audioPlayerServiceProvider),
        pause: () => ref.read(audioPlayerControllerProvider.notifier).pause(),
        onSleepStopSideEffects: () {
          if (ref.read(liveSubtitleProvider) != null) {
            ref.read(liveSubtitleProvider.notifier).stop();
          }
        },
      );
    });
