import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../models/audio_gain_settings.dart';
import '../models/audio_track.dart';
import '../models/local_asr_models.dart';
import '../models/work.dart';
import '../providers/audio_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/floating_lyric_provider.dart';
import '../providers/local_asr_provider.dart';
import '../providers/lyric_provider.dart';
import '../providers/settings_provider.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';
import '../utils/string_utils.dart';
import '../utils/system_ui_style.dart';
import '../utils/local_file_url.dart';
import '../widgets/confirmation_dialog.dart';
import '../widgets/player/lyric_display_widget.dart';
import '../widgets/player/player_cover_widget.dart';
import '../widgets/player/playlist_dialog.dart';
import '../widgets/player/sleep_timer_dialog.dart';
import '../widgets/subtitle_adjustment_dialog.dart';
import 'local_asr_screen.dart';
import 'work_detail_screen.dart';

/// KikoNext Flat Audio Player Screen (Screenshot 2)
class AudioPlayerScreen extends ConsumerStatefulWidget {
  const AudioPlayerScreen({super.key});

  @override
  ConsumerState<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends ConsumerState<AudioPlayerScreen> {
  static const _lyricTranslationConfirmKey = 'lyric_translation_confirmed_once';

  bool _isSeekingManually = false;
  double _seekValue = 0.0;
  int? _currentWorkId;
  Duration? _seekingPosition;
  bool _showLyricView = false;

  bool _isLyricLocked = false;
  bool _showUnlockButton = false;

  void _enterLyricFullscreen() {
    setState(() {
      _isLyricLocked = true;
      _showUnlockButton = false;
    });
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  void _exitLyricFullscreen() {
    setState(() {
      _isLyricLocked = false;
      _showUnlockButton = false;
    });
    unawaited(
      restoreSystemUiAfterImmersiveMode(useEdgeToEdge: Platform.isAndroid),
    );
  }

  @override
  void dispose() {
    if (_isLyricLocked) {
      unawaited(
        restoreSystemUiAfterImmersiveMode(useEdgeToEdge: Platform.isAndroid),
      );
    }
    super.dispose();
  }

  void _handleLockedTap() {
    setState(() {
      _showUnlockButton = !_showUnlockButton;
    });
    if (_showUnlockButton) {
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted && _showUnlockButton) {
          setState(() {
            _showUnlockButton = false;
          });
        }
      });
    }
  }

  String? _buildWorkCoverUrl(int? workId, String? artworkUrl) {
    if (LocalFileUrl.isLocalFileUrl(artworkUrl)) {
      return artworkUrl;
    }
    if (workId == null) return null;

    final authState = ref.read(authProvider);
    final host = authState.host ?? '';
    final token = authState.token ?? '';
    if (host.isEmpty) return null;

    var normalizedHost = host;
    if (!normalizedHost.startsWith('http://') &&
        !normalizedHost.startsWith('https://')) {
      normalizedHost = 'https://$normalizedHost';
    }
    return token.isNotEmpty
        ? '$normalizedHost/api/cover/$workId?token=$token'
        : '$normalizedHost/api/cover/$workId';
  }

  void _handleSeekChanged(double value) {
    final dur = ref.read(durationProvider).value ?? Duration.zero;
    setState(() {
      _isSeekingManually = true;
      _seekValue = value;
      _seekingPosition = Duration(
        milliseconds: (value * dur.inMilliseconds).round(),
      );
    });
  }

  void _handleSeekEnd(double value) {
    final dur = ref.read(durationProvider).value ?? Duration.zero;
    final newPosition = Duration(
      milliseconds: (value * dur.inMilliseconds).round(),
    );
    setState(() {
      _seekingPosition = newPosition;
    });
    ref.read(audioPlayerControllerProvider.notifier).seekAndPersist(newPosition);
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted) {
        setState(() {
          _isSeekingManually = false;
          _seekingPosition = null;
        });
      }
    });
  }

  Future<bool> _confirmLyricTranslationIfNeeded(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_lyricTranslationConfirmKey) ?? false) {
      return true;
    }
    if (!context.mounted) return false;

    final confirmed = await showCommonConfirmationDialog(
      context: context,
      title: S.of(context).translateLyrics,
      content: Text(S.of(context).lyricTranslationConfirmMessage),
      confirmLabel: S.of(context).confirm,
      variant: ConfirmationDialogVariant.warning,
    );

    if (confirmed) {
      await prefs.setBool(_lyricTranslationConfirmKey, true);
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final currentTrack = ref.watch(currentTrackProvider);
    final isPlaying = ref.watch(isPlayingProvider);
    final position = ref.watch(positionProvider);
    final duration = ref.watch(durationProvider);
    final audioState = ref.watch(audioPlayerControllerProvider);
    final isTrackLoading =
        ref.watch(isTrackLoadingProvider).valueOrNull ?? false;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    ref.watch(lyricAutoLoaderProvider);

    final brightness = Theme.of(context).brightness;
    final systemOverlayStyle = transparentSystemBarsForBrightness(brightness);

    if (_isLyricLocked) {
      return Scaffold(
        backgroundColor: p.bg,
        body: _buildPortraitLyricView(p),
      );
    }

    return Scaffold(
      backgroundColor: p.bg,
      appBar: _buildAppBar(context, p, systemOverlayStyle),
      body: SafeArea(
        top: false,
        child: isLandscape
            ? _buildLandscapeLayout(
                context,
                p,
                currentTrack,
                isPlaying,
                position,
                duration,
                audioState,
                isTrackLoading,
              )
            : _buildPortraitLayout(
                context,
                p,
                currentTrack,
                isPlaying,
                position,
                duration,
                audioState,
                isTrackLoading,
              ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    KikoNextPalette p,
    SystemUiOverlayStyle systemOverlayStyle,
  ) {
    return AppBar(
      backgroundColor: p.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: systemOverlayStyle,
      centerTitle: true,
      leading: IconButton(
        icon: Icon(Icons.keyboard_arrow_down, color: p.text, size: 28),
        onPressed: () => Navigator.of(context).pop(),
      ),
      title: Text(
        '正在播放',
        style: TextStyle(
          color: p.text,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
      actions: [
        Consumer(
          builder: (context, ref, _) {
            final lyricState = ref.watch(lyricControllerProvider);
            final hasLyrics =
                lyricState.lyrics.isNotEmpty && !lyricState.isLoading;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasLyrics) ...[
                  IconButton(
                    icon: Icon(
                      _showLyricView ? Icons.album_outlined : Icons.lyrics_outlined,
                      color: _showLyricView ? p.accent : p.muted,
                      size: 20,
                    ),
                    onPressed: () =>
                        setState(() => _showLyricView = !_showLyricView),
                    tooltip: _showLyricView ? '返回封面' : '查看字幕',
                  ),
                  if (_showLyricView)
                    IconButton(
                      icon: Icon(Icons.fullscreen, color: p.muted, size: 20),
                      onPressed: _enterLyricFullscreen,
                      tooltip: S.of(context).fullscreenLyrics,
                    ),
                  _buildLyricTranslateAppBarButton(context, p),
                ],
              ],
            );
          },
        ),
        IconButton(
          icon: Icon(Icons.queue_music, color: p.muted, size: 21),
          onPressed: () => PlaylistDialog.show(context),
          tooltip: S.of(context).playlistTitle,
        ),
      ],
      automaticallyImplyLeading: false,
    );
  }

  Widget _buildPortraitLayout(
    BuildContext context,
    KikoNextPalette p,
    AsyncValue<AudioTrack?> currentTrack,
    bool isPlaying,
    AsyncValue<Duration> position,
    AsyncValue<Duration?> duration,
    AudioPlayerState audioState,
    bool isTrackLoading,
  ) {
    return Stack(
      children: [
        currentTrack.when(
          data: (track) {
            if (track == null) {
              return Center(
                child: Text(
                  S.of(context).noAudioPlaying,
                  style: TextStyle(color: p.muted),
                ),
              );
            }

            if (track.workId != null && _currentWorkId != track.workId) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  setState(() {
                    _currentWorkId = track.workId;
                  });
                }
              });
            }

            final workCoverUrl =
                _buildWorkCoverUrl(track.workId, track.artworkUrl);
            final asrState = ref.watch(localAsrProvider);
            final trackJob = asrState.jobForTrack(track.id);

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Column(
                children: [
                  if (_showLyricView)
                    Expanded(child: _buildPortraitLyricView(p))
                  else ...[
                    Expanded(
                      child: Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Consumer(
                                builder: (context, ref, _) {
                                  final lyricState =
                                      ref.watch(lyricControllerProvider);
                                  final hasLyrics =
                                      lyricState.lyrics.isNotEmpty;
                                  return PlayerCoverWidget(
                                    track: track,
                                    workCoverUrl: workCoverUrl,
                                    onSeekBackward: () => ref
                                        .read(audioPlayerControllerProvider
                                            .notifier)
                                        .seekBackward(
                                            const Duration(seconds: 10)),
                                    onSeekForward: () => ref
                                        .read(audioPlayerControllerProvider
                                            .notifier)
                                        .seekForward(
                                            const Duration(seconds: 10)),
                                    onTap: hasLyrics
                                        ? () => setState(
                                            () => _showLyricView = true)
                                        : null,
                                  );
                                },
                              ),
                            ),
                            if (trackJob != null) ...[
                              const SizedBox(height: 10),
                              _buildInlineAsrPill(p, trackJob),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    GestureDetector(
                      onTap: () {
                        if (ref
                            .read(lyricControllerProvider)
                            .lyrics
                            .isNotEmpty) {
                          setState(() => _showLyricView = true);
                        }
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            track.title,
                            style: TextStyle(
                              color: p.text,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          if (track.album != null || track.artist != null)
                            Text(
                              [
                                if (track.album != null &&
                                    track.album!.isNotEmpty)
                                  track.album!,
                                if (track.artist != null &&
                                    track.artist!.isNotEmpty)
                                  track.artist!,
                              ].join(' · '),
                              style: TextStyle(
                                color: p.muted,
                                fontSize: 12.5,
                              ),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          const SizedBox(height: 4),
                          const LyricDisplay(albumName: null),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  _buildFlatControls(
                    context,
                    p,
                    track: track,
                    audioState: audioState,
                    isPlaying: isPlaying,
                    position: position,
                    duration: duration,
                  ),
                ],
              ),
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: Text(S.of(context).errorWithMessage(error.toString())),
          ),
        ),
        if (isTrackLoading) _buildTrackLoadingOverlay(context, p),
      ],
    );
  }

  Widget _buildLandscapeLayout(
    BuildContext context,
    KikoNextPalette p,
    AsyncValue<AudioTrack?> currentTrack,
    bool isPlaying,
    AsyncValue<Duration> position,
    AsyncValue<Duration?> duration,
    AudioPlayerState audioState,
    bool isTrackLoading,
  ) {
    return Stack(
      children: [
        currentTrack.when(
          data: (track) {
            if (track == null) {
              return Center(child: Text(S.of(context).noAudioPlaying));
            }
            final workCoverUrl =
                _buildWorkCoverUrl(track.workId, track.artworkUrl);
            return Row(
              children: [
                Expanded(
                  flex: 2,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        PlayerCoverWidget(
                          track: track,
                          workCoverUrl: workCoverUrl,
                          isLandscape: true,
                          onSeekBackward: () => ref
                              .read(audioPlayerControllerProvider.notifier)
                              .seekBackward(const Duration(seconds: 10)),
                          onSeekForward: () => ref
                              .read(audioPlayerControllerProvider.notifier)
                              .seekForward(const Duration(seconds: 10)),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          track.title,
                          style: TextStyle(
                            color: p.text,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 12),
                        _buildFlatControls(
                          context,
                          p,
                          track: track,
                          audioState: audioState,
                          isPlaying: isPlaying,
                          position: position,
                          duration: duration,
                        ),
                      ],
                    ),
                  ),
                ),
                VerticalDivider(width: 1, thickness: 1, color: p.border),
                Expanded(
                  flex: 3,
                  child: Consumer(
                    builder: (context, ref, _) {
                      final lyricState = ref.watch(lyricControllerProvider);
                      if (lyricState.lyrics.isEmpty) {
                        return Center(
                          child: Text(
                            S.of(context).noSubtitlesAvailable,
                            style: TextStyle(color: p.muted),
                          ),
                        );
                      }
                      return FullLyricDisplay(
                        seekingPosition: _seekingPosition,
                      );
                    },
                  ),
                ),
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: Text(S.of(context).errorWithMessage(error.toString())),
          ),
        ),
        if (isTrackLoading) _buildTrackLoadingOverlay(context, p),
      ],
    );
  }

  Widget _buildFlatControls(
    BuildContext context,
    KikoNextPalette p, {
    required AudioTrack track,
    required AudioPlayerState audioState,
    required bool isPlaying,
    required AsyncValue<Duration> position,
    required AsyncValue<Duration?> duration,
  }) {
    final pos = position.value ?? Duration.zero;
    final dur = duration.value ?? Duration.zero;
    final sliderValue = (_isSeekingManually
            ? _seekValue
            : (dur.inMilliseconds > 0
                ? pos.inMilliseconds / dur.inMilliseconds
                : 0.0))
        .clamp(0.0, 1.0);
    final displayPos = _isSeekingManually
        ? Duration(milliseconds: (_seekValue * dur.inMilliseconds).round())
        : pos;
    final gain = ref.watch(audioGainSettingsProvider);
    final gainBoostOn = gain.decibels > 0.5;
    final timerState = ref.watch(sleepTimerProvider);
    final asrState = ref.watch(localAsrProvider);
    final trackJob = asrState.jobForTrack(track.id);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            activeTrackColor: p.accent,
            inactiveTrackColor: p.track,
            thumbColor: p.accent,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          ),
          child: Slider(
            value: sliderValue,
            onChanged: _handleSeekChanged,
            onChangeEnd: _handleSeekEnd,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDuration(displayPos, padHours: false),
                style: TextStyle(
                  color: p.dim,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                formatDuration(dur, padHours: false),
                style: TextStyle(
                  color: p.dim,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Main transport row (Screenshot 2)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              onPressed: () {
                final nextMode = switch (audioState.repeatMode) {
                  LoopMode.off => LoopMode.one,
                  LoopMode.one => LoopMode.all,
                  LoopMode.all => LoopMode.off,
                };
                ref
                    .read(audioPlayerControllerProvider.notifier)
                    .setRepeatMode(nextMode);
              },
              icon: Icon(
                switch (audioState.repeatMode) {
                  LoopMode.off => Icons.playlist_play,
                  LoopMode.one => Icons.repeat_one,
                  LoopMode.all => Icons.repeat_on,
                },
                color: audioState.repeatMode == LoopMode.off
                    ? p.muted
                    : p.accent,
                size: 24,
              ),
            ),
            IconButton(
              onPressed: () => ref
                  .read(audioPlayerControllerProvider.notifier)
                  .skipToPrevious(),
              icon: Icon(Icons.skip_previous, color: p.text, size: 30),
            ),
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: p.accent,
              ),
              child: IconButton(
                onPressed: () {
                  if (isPlaying) {
                    ref.read(audioPlayerControllerProvider.notifier).pause();
                  } else {
                    ref.read(audioPlayerControllerProvider.notifier).play();
                  }
                },
                icon: Icon(
                  isPlaying ? Icons.pause : Icons.play_arrow,
                  color: Colors.white,
                  size: 32,
                ),
              ),
            ),
            IconButton(
              onPressed: () =>
                  ref.read(audioPlayerControllerProvider.notifier).skipToNext(),
              icon: Icon(Icons.skip_next, color: p.text, size: 30),
            ),
            IconButton(
              onPressed: () => _showSpeedDialog(context, p, audioState.speed),
              icon: Text(
                '${audioState.speed.toStringAsFixed(1)}x',
                style: TextStyle(
                  color: audioState.speed != 1.0 ? p.accent : p.muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Volume row + 响度提升 card (Screenshot 2)
        Row(
          children: [
            Icon(Icons.volume_up_outlined, color: p.muted, size: 19),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.5,
                  activeTrackColor: p.accent,
                  inactiveTrackColor: p.track,
                  thumbColor: p.accent,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 12),
                ),
                child: Slider(
                  value: audioState.volume.clamp(0.0, 1.0),
                  onChanged: (value) => ref
                      .read(audioPlayerControllerProvider.notifier)
                      .setVolume(value),
                ),
              ),
            ),
            SizedBox(
              width: 34,
              child: Text(
                '${(audioState.volume * 100).round()}',
                textAlign: TextAlign.end,
                style: TextStyle(
                  color: p.muted,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 10),
            InkWell(
              onTap: () {
                final nextDb = gainBoostOn ? 0.0 : 6.0;
                ref.read(audioGainSettingsProvider.notifier).setDecibels(nextDb);
                SnackBarUtil.showInfo(
                  context,
                  gainBoostOn ? '已关闭响度提升 (0 dB)' : '已开启响度提升 (+6.0 dB)',
                );
              },
              onLongPress: () => _showGainDialog(context, p, gain.decibels),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: gainBoostOn
                      ? p.accent.withValues(alpha: 0.16)
                      : p.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: gainBoostOn ? p.accent : p.border,
                    width: 1,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.volume_up,
                      size: 16,
                      color: gainBoostOn ? p.accent : p.muted,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      gainBoostOn
                          ? '+${gain.decibels.toStringAsFixed(0)}dB'
                          : '响度提升',
                      style: TextStyle(
                        color: gainBoostOn ? p.accent : p.muted,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Bottom 4-item flat utility bar (Screenshot 2 + 本地听写)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _bottomAction(
              p,
              icon: Icons.article_outlined,
              label: '作品详情',
              onTap: track.workId != null
                  ? () => _navigateToWorkDetail(context, track.workId!)
                  : null,
            ),
            _bottomAction(
              p,
              icon: Icons.graphic_eq,
              label: trackJob != null && trackJob.isActive
                  ? '${(trackJob.progress * 100).round()}%'
                  : '本地听写',
              active: trackJob != null && trackJob.isActive,
              onTap: () => _handleLocalAsrAction(context, track, trackJob),
            ),
            _bottomAction(
              p,
              icon: Icons.tune,
              label: '字幕工具',
              onTap: () => _showSubtitleToolsSheet(context, p),
            ),
            _bottomAction(
              p,
              icon: timerState.isActive ? Icons.timer : Icons.timer_outlined,
              label: timerState.isActive ? timerState.formattedTime : '定时',
              active: timerState.isActive,
              onTap: () => SleepTimerDialog.show(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _bottomAction(
    KikoNextPalette p, {
    required IconData icon,
    required String label,
    VoidCallback? onTap,
    bool active = false,
  }) {
    final fg = onTap == null
        ? p.dim
        : (active ? p.accent : p.muted);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: fg),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineAsrPill(KikoNextPalette p, LocalAsrJob job) {
    final color = job.isCompleted
        ? p.green
        : (job.isFailed ? p.red : p.accent);
    final label = job.isCompleted
        ? '本地字幕已生成'
        : (job.isFailed
            ? '本地听写失败'
            : '本地听写 ${(job.progress * 100).round()}%${job.latestRtf != null ? ' · RTF ${job.latestRtf!.toStringAsFixed(2)}' : ''}');
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const LocalAsrScreen()),
      ),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.35), width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq, size: 14, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleLocalAsrAction(
    BuildContext context,
    AudioTrack track,
    LocalAsrJob? existingJob,
  ) async {
    final asrState = ref.read(localAsrProvider);
    if (!asrState.runtimeInfo.supported ||
        !asrState.modelStatus.installed ||
        (existingJob != null && existingJob.isActive)) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LocalAsrScreen(
            initialTab: asrState.modelStatus.installed ? 0 : 1,
          ),
        ),
      );
      return;
    }
    final trackTitle = track.title;
    try {
      await ref.read(localAsrProvider.notifier).enqueueTrack(track: track);
      if (context.mounted) {
        SnackBarUtil.showSuccess(context, '已开始本地听写: $trackTitle');
      }
    } catch (e) {
      if (context.mounted) {
        SnackBarUtil.showError(context, '发起本地听写失败: $e');
      }
    }
  }

  void _showSubtitleToolsSheet(BuildContext context, KikoNextPalette p) {
    final isFloating = ref.read(floatingLyricEnabledProvider);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.tune, color: p.accent),
              title: Text(S.of(context).subtitleTimingAdjustment),
              onTap: () {
                Navigator.pop(sheetCtx);
                showDialog(
                  context: context,
                  barrierColor: Colors.transparent,
                  builder: (_) => const SubtitleAdjustmentDialog(),
                );
              },
            ),
            ListTile(
              leading: Icon(
                Icons.picture_in_picture_alt,
                color: isFloating ? p.accent : p.muted,
              ),
              title: Text(S.of(context).floatingSubtitle),
              trailing: Switch(
                value: isFloating,
                onChanged: (_) {
                  ref.read(floatingLyricEnabledProvider.notifier).toggle();
                  Navigator.pop(sheetCtx);
                },
              ),
              onTap: () {
                ref.read(floatingLyricEnabledProvider.notifier).toggle();
                Navigator.pop(sheetCtx);
              },
            ),
            ListTile(
              leading: Icon(Icons.graphic_eq, color: p.accent),
              title: const Text('打开本地听写控制台'),
              onTap: () {
                Navigator.pop(sheetCtx);
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const LocalAsrScreen()),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showSpeedDialog(
    BuildContext context,
    KikoNextPalette p,
    double currentSpeed,
  ) {
    double localSpeed = currentSpeed;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(S.of(context).playbackSpeed),
        content: StatefulBuilder(
          builder: (ctx, setLocal) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Slider(
                value: localSpeed,
                min: 0.5,
                max: 2.5,
                divisions: 8,
                label: '${localSpeed.toStringAsFixed(2)}x',
                onChanged: (v) {
                  setLocal(() => localSpeed = v);
                  ref.read(audioPlayerControllerProvider.notifier).setSpeed(v);
                },
              ),
              Text('${localSpeed.toStringAsFixed(2)}x'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(S.of(context).confirm),
          ),
        ],
      ),
    );
  }

  void _showGainDialog(
    BuildContext context,
    KikoNextPalette p,
    double currentDb,
  ) {
    double localDb = currentDb;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: const Text('响度增益'),
        content: StatefulBuilder(
          builder: (ctx, setLocal) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Slider(
                value: localDb,
                min: AudioGainSettings.minDecibels,
                max: AudioGainSettings.maxDecibels,
                divisions: 48,
                label: '${localDb >= 0 ? '+' : ''}${localDb.toStringAsFixed(1)} dB',
                onChanged: (v) {
                  setLocal(() => localDb = v);
                  ref.read(audioGainSettingsProvider.notifier).setDecibels(v);
                },
              ),
              Text(
                '${localDb >= 0 ? '+' : ''}${localDb.toStringAsFixed(1)} dB',
                style: TextStyle(color: p.muted),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              ref
                  .read(audioGainSettingsProvider.notifier)
                  .setDecibels(AudioGainSettings.defaultDecibels);
              Navigator.pop(ctx);
            },
            child: const Text('重置'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(S.of(context).confirm),
          ),
        ],
      ),
    );
  }

  Widget _buildTrackLoadingOverlay(BuildContext context, KikoNextPalette p) {
    return Positioned.fill(
      child: AbsorbPointer(
        child: ColoredBox(
          color: p.bg.withValues(alpha: 0.4),
          child: Center(
            child: CircularProgressIndicator(color: p.accent),
          ),
        ),
      ),
    );
  }

  Widget _buildPortraitLyricView(KikoNextPalette p) {
    if (_isLyricLocked) {
      return GestureDetector(
        onTap: _handleLockedTap,
        onLongPress: _handleLockedTap,
        child: Stack(
          children: [
            FullLyricDisplay(
              seekingPosition: _seekingPosition,
              isPortrait: true,
              isLocked: true,
            ),
            if (_showUnlockButton)
              Positioned(
                top: MediaQuery.of(context).padding.top + 16,
                left: 0,
                right: 0,
                child: Center(
                  child: FilledButton.icon(
                    onPressed: _exitLyricFullscreen,
                    icon: const Icon(Icons.lock_open, size: 18),
                    label: Text(S.of(context).unlock),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return Stack(
      children: [
        FullLyricDisplay(
          seekingPosition: _seekingPosition,
          isPortrait: true,
          onLongPress: _enterLyricFullscreen,
        ),
        Positioned(
          right: 12,
          bottom: 12,
          child: FloatingActionButton.small(
            elevation: 0,
            backgroundColor: p.surface2,
            foregroundColor: p.text,
            onPressed: () => setState(() => _showLyricView = false),
            tooltip: S.of(context).backToCover,
            child: const Icon(Icons.album),
          ),
        ),
      ],
    );
  }

  Widget _buildLyricTranslateAppBarButton(
    BuildContext context,
    KikoNextPalette p,
  ) {
    return Consumer(
      builder: (context, ref, _) {
        final lyricState = ref.watch(lyricControllerProvider);
        if (lyricState.lyrics.isEmpty || lyricState.isLoading) {
          return const SizedBox.shrink();
        }
        final isTranslating = lyricState.isTranslating;
        final isTranslated = lyricState.isTranslated;
        final showTranslated = lyricState.showTranslated;

        return IconButton(
          onPressed: isTranslating
              ? null
              : () async {
                  try {
                    final controller =
                        ref.read(lyricControllerProvider.notifier);
                    if (isTranslated) {
                      await controller.toggleTranslation();
                      return;
                    }
                    final confirmed =
                        await _confirmLyricTranslationIfNeeded(context);
                    if (!confirmed) return;
                    final savedPath =
                        await controller.translateAndSaveCurrentLyrics();
                    if (context.mounted) {
                      SnackBarUtil.showInfo(
                        context,
                        savedPath != null
                            ? S.of(context).savedToSubtitleLibrary
                            : S.of(context).translatedLyricsNotSaved,
                      );
                    }
                  } catch (_) {
                    if (context.mounted) {
                      SnackBarUtil.showError(
                        context,
                        S.of(context).lyricTranslationFailed,
                      );
                    }
                  }
                },
          icon: isTranslating
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: p.accent,
                  ),
                )
              : Icon(
                  Icons.translate,
                  color: (isTranslated && showTranslated) ? p.accent : p.muted,
                  size: 20,
                ),
        );
      },
    );
  }

  Future<void> _navigateToWorkDetail(BuildContext context, int workId) async {
    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );
      final apiService = ref.read(kikoeruApiServiceProvider);
      final workData = await apiService.getWork(workId);
      final work = Work.fromJson(workData);
      if (context.mounted) {
        Navigator.of(context).pop();
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => WorkDetailScreen(work: work)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context).pop();
        SnackBarUtil.showError(
          context,
          S.of(context).loadFailedWithError(e.toString()),
        );
      }
    }
  }
}
