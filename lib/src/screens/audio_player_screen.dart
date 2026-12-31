import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../models/audio_gain_settings.dart';
import '../models/audio_track.dart';
import '../models/local_asr_models.dart';
import '../models/story_chapter.dart';
import '../models/work.dart';
import '../providers/audio_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/floating_lyric_provider.dart';
import '../providers/local_asr_provider.dart';
import '../providers/local_translate_provider.dart';
import '../providers/lyric_provider.dart';
import '../providers/live_subtitle_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/story_chapter_provider.dart';
import '../services/story_chapter_service.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';
import '../utils/system_ui_style.dart';
import '../utils/local_file_url.dart';
import '../widgets/player/lyric_display_widget.dart';
import '../widgets/player/live_setup_sheet.dart';
import '../widgets/player/live_controls.dart';
import '../services/deepseek_live.dart';
import '../widgets/player/lyric_search_sheet.dart';
import '../widgets/player/player_cover_widget.dart';
import '../widgets/player/playlist_dialog.dart';
import '../widgets/player/sleep_timer_dialog.dart';
import '../widgets/player/smart_sleep_ambient.dart';
import '../widgets/player/story_chapters_sheet.dart';
import '../widgets/player/story_timeline_seekbar.dart';
import '../widgets/studio_menu.dart';
import '../widgets/subtitle_adjustment_dialog.dart';
import '../widgets/subtitle_polish_dialog.dart';
import '../widgets/work_notes_sheet.dart';
import 'llm_settings_screen.dart';
import 'local_asr_screen.dart';
import 'local_translate_screen.dart';
import 'work_detail_screen.dart';

/// KikoNext Flat Audio Player Screen (Screenshot 2)
class AudioPlayerScreen extends ConsumerStatefulWidget {
  const AudioPlayerScreen({super.key});

  @override
  ConsumerState<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends ConsumerState<AudioPlayerScreen> {
  static final _artworkColorCache = <String, ({Color accent, Color wash})>{};

  String? _extractedCoverKey;
  ({Color accent, Color wash})? _artworkColors;
  String? _timelineTrackKey;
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

  void _updateArtworkColors(String? coverUrl, Brightness brightness) {
    final cacheKey = coverUrl == null ? null : '${brightness.name}|$coverUrl';
    if (_extractedCoverKey == cacheKey) return;
    _extractedCoverKey = cacheKey;
    _artworkColors = cacheKey == null ? null : _artworkColorCache[cacheKey];
    if (cacheKey == null || coverUrl == null || _artworkColors != null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _extractedCoverKey == cacheKey) {
        unawaited(_extractArtworkColors(coverUrl, brightness, cacheKey));
      }
    });
  }

  Future<void> _extractArtworkColors(
    String coverUrl,
    Brightness brightness,
    String cacheKey,
  ) async {
    try {
      final ImageProvider provider = LocalFileUrl.isLocalFileUrl(coverUrl)
          ? FileImage(File(LocalFileUrl.pathFromUrl(coverUrl)!))
          : CachedNetworkImageProvider(coverUrl);
      final scheme = await ColorScheme.fromImageProvider(
        provider: ResizeImage(provider, width: 72, height: 72),
        brightness: brightness,
      );
      if (!mounted || _extractedCoverKey != cacheKey) return;

      final isDark = brightness == Brightness.dark;
      final hsl = HSLColor.fromColor(scheme.primary);
      final accent = hsl
          .withSaturation(hsl.saturation.clamp(0.38, 0.78))
          .withLightness(
            hsl.lightness.clamp(isDark ? 0.56 : 0.34, isDark ? 0.72 : 0.50),
          )
          .toColor();
      final colors = (accent: accent, wash: scheme.primary);
      if (_artworkColorCache.length == 24 &&
          !_artworkColorCache.containsKey(cacheKey)) {
        _artworkColorCache.remove(_artworkColorCache.keys.first);
      }
      _artworkColorCache[cacheKey] = colors;
      setState(() => _artworkColors = colors);
    } catch (_) {
      // The studio palette remains available when artwork cannot be decoded.
    }
  }

  Color _whiteControlFill(KikoNextPalette p) {
    final accent = p.accent;
    const maxLuminance = 1.05 / 4.5 - 0.05;
    if (_artworkColors?.accent != accent ||
        accent.computeLuminance() <= maxLuminance) {
      return accent;
    }
    // Preserve the artwork hue while giving white text 4.5:1 contrast.
    var lower = 0.0;
    var upper = 1.0;
    for (var i = 0; i < 8; i++) {
      final mid = (lower + upper) / 2;
      if (Color.lerp(accent, Colors.black, mid)!.computeLuminance() >
          maxLuminance) {
        lower = mid;
      } else {
        upper = mid;
      }
    }
    return Color.lerp(accent, Colors.black, upper)!;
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
    ref
        .read(audioPlayerControllerProvider.notifier)
        .seekAndPersist(newPosition);
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted) {
        setState(() {
          _isSeekingManually = false;
          _seekingPosition = null;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final currentTrack = ref.watch(currentTrackProvider);
    final dynamicColorEnabled = ref.watch(playerDynamicColorProvider);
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
    final track = currentTrack.valueOrNull;
    final coverUrl = track == null
        ? null
        : _buildWorkCoverUrl(track.workId, track.artworkUrl) ??
              track.artworkUrl;
    _updateArtworkColors(dynamicColorEnabled ? coverUrl : null, brightness);
    final colors = _artworkColors;
    final effectivePalette = dynamicColorEnabled && colors != null
        ? p.copyWith(accent: colors.accent)
        : p;
    final wash = colors?.wash;
    final isDark = brightness == Brightness.dark;
    final ambientColor = wash == null
        ? p.bg
        : Color.alphaBlend(wash.withValues(alpha: isDark ? 0.22 : 0.13), p.bg);
    final appBarColor = wash == null
        ? p.bg
        : Color.alphaBlend(wash.withValues(alpha: isDark ? 0.12 : 0.07), p.bg);

    if (_isLyricLocked) {
      return Scaffold(
        backgroundColor: p.bg,
        body: _buildPortraitLyricView(effectivePalette, track),
      );
    }

    return Scaffold(
      backgroundColor: p.bg,
      appBar: _buildAppBar(
        context,
        effectivePalette,
        systemOverlayStyle,
        appBarColor,
      ),
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 380),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [ambientColor, p.bg],
          ),
        ),
        child: SafeArea(
          top: false,
          child: isLandscape
              ? _buildLandscapeLayout(
                  context,
                  effectivePalette,
                  currentTrack,
                  isPlaying,
                  position,
                  duration,
                  audioState,
                  isTrackLoading,
                )
              : _buildPortraitLayout(
                  context,
                  effectivePalette,
                  currentTrack,
                  isPlaying,
                  position,
                  duration,
                  audioState,
                  isTrackLoading,
                ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    KikoNextPalette p,
    SystemUiOverlayStyle systemOverlayStyle,
    Color backgroundColor,
  ) {
    return AppBar(
      backgroundColor: backgroundColor,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: systemOverlayStyle,
      automaticallyImplyLeading: false,
      titleSpacing: 0,
      title: SizedBox(
        height: kToolbarHeight,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: IconButton(
                  icon: Icon(
                    Icons.keyboard_arrow_down,
                    color: p.text,
                    size: 28,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _stageModeButton(
                  p,
                  label: '封面',
                  selected: !_showLyricView,
                  onTap: () => setState(() => _showLyricView = false),
                ),
                const SizedBox(width: 2),
                _stageModeButton(
                  p,
                  label: '字幕',
                  selected: _showLyricView,
                  onTap: () => setState(() => _showLyricView = true),
                ),
              ],
            ),
            if (_showLyricView)
              Align(
                alignment: Alignment.centerRight,
                child: Consumer(
                  builder: (context, ref, _) {
                    final track = ref.watch(currentTrackProvider).valueOrNull;
                    if (track == null) return const SizedBox.shrink();
                    final trackJob = ref
                        .watch(localAsrProvider)
                        .jobForTrack(track);
                    return Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: _buildSubtitlePageAsrButton(
                        p,
                        track,
                        trackJob,
                        compact: true,
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _stageModeButton(
    KikoNextPalette p, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Semantics(selected:selected,button:true,child:InkWell(onTap:onTap,
      borderRadius:BorderRadius.circular(12),
      child:Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:9),
        child:Text(label,style:TextStyle(color:selected?p.text:p.muted,fontSize:15,
          fontWeight:selected?FontWeight.w800:FontWeight.w400))))) ;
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

            final workCoverUrl = _buildWorkCoverUrl(
              track.workId,
              track.artworkUrl,
            );

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Column(
                children: [
                  if (ref.watch(liveSubtitleProvider) case final live?)
                    LiveStatusBar(live: live, onStop: _toggleLive),
                  SmartSleepStatusBanner(
                    onTap: () => SleepTimerDialog.show(context),
                  ),
                  if (_showLyricView)
                    Expanded(child: _buildPortraitLyricView(p, track))
                  else ...[
                    Expanded(
                      child: Center(
                        child: Consumer(
                          builder: (context, ref, _) {
                            final lyricState = ref.watch(playerLyricsProvider);
                            final timerState = ref.watch(sleepTimerProvider);
                            final hasLyrics = lyricState.lyrics.isNotEmpty;
                            return SmartSleepCoverAura(
                              active: timerState.isSmartSleep,
                              fadingOut: timerState.isFadingOut,
                              child: PlayerCoverWidget(
                                track: track,
                                workCoverUrl: workCoverUrl,
                                onTap: hasLyrics
                                    ? () => setState(() => _showLyricView = true)
                                    : null,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: GestureDetector(
                        onTap: () {
                          if (ref
                              .read(playerLyricsProvider)
                              .lyrics
                              .isNotEmpty) {
                            setState(() => _showLyricView = true);
                          }
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              track.title,
                              style: TextStyle(
                                color: p.text,
                                fontSize: 17.5,
                                fontWeight: FontWeight.w800,
                                height: 1.25,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (track.album != null ||
                                track.artist != null) ...[
                              const SizedBox(height: 4),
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
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                            const SizedBox(height: 4),
                            const LyricDisplay(albumName: null),
                          ],
                        ),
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
            final workCoverUrl = _buildWorkCoverUrl(
              track.workId,
              track.artworkUrl,
            );
            return Row(
              children: [
                Expanded(
                  flex: 2,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        SmartSleepStatusBanner(
                          onTap: () => SleepTimerDialog.show(context),
                        ),
                        Consumer(
                          builder: (context, ref, _) {
                            final timerState = ref.watch(sleepTimerProvider);
                            return SmartSleepCoverAura(
                              active: timerState.isSmartSleep,
                              fadingOut: timerState.isFadingOut,
                              child: PlayerCoverWidget(
                                track: track,
                                workCoverUrl: workCoverUrl,
                                isLandscape: true,
                              ),
                            );
                          },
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
                      final lyricState = ref.watch(playerLyricsProvider);
                      final trackJob = ref
                          .watch(localAsrProvider)
                          .jobForTrack(track);
                      if (lyricState.lyrics.isEmpty) {
                        final live = ref.watch(liveSubtitleProvider);
                        if (live != null || lyricState.isLoading) {
                          return Center(
                            child: Text(
                              live?.status ?? '正在载入字幕',
                              style: TextStyle(color: p.muted),
                            ),
                          );
                        }
                        return _buildEmptySubtitlePrompt(p, track, trackJob);
                      }
                      return Stack(
                        children: [
                          FullLyricDisplay(seekingPosition: _seekingPosition),
                          Positioned(
                            top: 10,
                            right: 12,
                            child: _buildSubtitlePageAsrButton(
                              p,
                              track,
                              trackJob,
                              compact: true,
                            ),
                          ),
                        ],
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
    final sliderValue =
        (_isSeekingManually
                ? _seekValue
                : (dur.inMilliseconds > 0
                      ? pos.inMilliseconds / dur.inMilliseconds
                      : 0.0))
            .clamp(0.0, 1.0);
    final displayPos = _isSeekingManually
        ? Duration(milliseconds: (_seekValue * dur.inMilliseconds).round())
        : pos;
    final timerState = ref.watch(sleepTimerProvider);
    final asrState = ref.watch(localAsrProvider);
    final trackJob = asrState.jobForTrack(track);
    final chapterState = ref.watch(storyChapterProvider);
    final trackKey = StoryChapterService.trackKey(track);
    if (_timelineTrackKey != trackKey) {
      _timelineTrackKey = trackKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(storyChapterProvider.notifier).loadForTrack(track);
      });
    }
    final activeChapters = chapterState.trackKey == trackKey
        ? chapterState.chapters
        : const <StoryChapter>[];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        StoryTimelineSeekbar(
          chapters: activeChapters,
          value: sliderValue,
          duration: dur,
          displayPosition: displayPos,
          isDragging: _isSeekingManually,
          onChangeStart: _handleSeekChanged,
          onChanged: _handleSeekChanged,
          onChangeEnd: _handleSeekEnd,
        ),
        const SizedBox(height: 8),

        // Main transport row (KikoNext Studio)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              onPressed: () => ref
                  .read(audioPlayerControllerProvider.notifier)
                  .seekBackward(const Duration(seconds: 10)),
              icon: Icon(Icons.replay_10_rounded, color: p.muted, size: 25),
              tooltip: '-10s',
            ),
            IconButton(
              onPressed: () => ref
                  .read(audioPlayerControllerProvider.notifier)
                  .skipToPrevious(),
              icon: Icon(Icons.skip_previous_rounded, color: p.text, size: 30),
            ),
            Container(
              width: 58,
              height: 46,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: _whiteControlFill(p),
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
                  isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 30,
                ),
              ),
            ),
            IconButton(
              onPressed: () =>
                  ref.read(audioPlayerControllerProvider.notifier).skipToNext(),
              icon: Icon(Icons.skip_next_rounded, color: p.text, size: 30),
            ),
            IconButton(
              onPressed: () => ref
                  .read(audioPlayerControllerProvider.notifier)
                  .seekForward(const Duration(seconds: 10)),
              icon: Icon(Icons.forward_10_rounded, color: p.muted, size: 25),
              tooltip: '+10s',
            ),
          ],
        ),
        const SizedBox(height: 10),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            Expanded(
              child: _bottomAction(
                p,
                icon: Icons.speed_rounded,
                label: '${audioState.speed.toStringAsFixed(1)}×',
                active: audioState.speed != 1,
                onTap: () => _showSpeedDialog(context, p, audioState.speed),
              ),
            ),
            Expanded(
              child: _bottomAction(
                p,
                icon: Icons.subtitles_outlined,
                label: '字幕工具',
                active: ref.watch(
                  liveSubtitleProvider.select((s) => s != null),
                ),
                onTap: () => _showSubtitleToolsSheet(context, p),
              ),
            ),
            Expanded(
              child: _bottomAction(
                p,
                icon: timerState.isFadingOut
                    ? Icons.volume_down_rounded
                    : timerState.isSmartSleep
                    ? Icons.nights_stay_rounded
                    : Icons.bedtime_outlined,
                iconWidget: timerState.isSmartSleep
                    ? SmartSleepAnimatedIcon(
                        active: true,
                        fadingOut: timerState.isFadingOut,
                        color: timerState.isFadingOut ? p.orange : p.accent,
                      )
                    : null,
                label: !timerState.isActive
                    ? '定时'
                    : (timerState.remainingTime != null
                          ? timerState.formattedTime
                          : S.of(context).smartSleepShort),
                active: timerState.isActive,
                onTap: () => SleepTimerDialog.show(context),
              ),
            ),
            Expanded(
              child: _bottomAction(
                p,
                icon: Icons.more_horiz_rounded,
                label: '更多',
                active: trackJob?.isActive ?? false,
                onTap: () => _showPlaybackOptions(context, p, track),
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _showPlaybackOptions(
    BuildContext context,
    KikoNextPalette p,
    AudioTrack track,
  ) {
    showStudioBottomSheet<void>(
      context: context,
      builder: (sheet) => Consumer(
        builder: (_, ref, child) {
          final audio = ref.watch(audioPlayerControllerProvider);
          final gain = ref.watch(audioGainSettingsProvider);
          final job = ref.watch(localAsrProvider).jobForTrack(track);
          final liveActive = ref.watch(liveSubtitleProvider) != null;
          final chaptersCount = ref.watch(storyChapterProvider).chapters.length;
          final mode = audio.repeatMode;
          final modeLabel = switch (mode) {
            LoopMode.off => '顺序播放',
            LoopMode.one => '单曲循环',
            LoopMode.all => '列表循环',
          };
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StudioSheetHeader(
                    title: '播放与工具',
                    subtitle: track.title,
                    padding: const EdgeInsets.fromLTRB(4, 2, 0, 12),
                  ),
                  // Volume capsule card
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                    decoration: BoxDecoration(
                      color: p.surface2,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: p.border),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.volume_up_rounded,
                          color: p.muted,
                          size: 20,
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 4,
                              activeTrackColor: p.accent,
                              inactiveTrackColor: p.track,
                              thumbColor: p.accent,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 7,
                              ),
                            ),
                            child: Slider(
                              value: audio.volume.clamp(0.0, 1.0),
                              onChanged: (v) => ref
                                  .read(audioPlayerControllerProvider.notifier)
                                  .setVolume(v),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 40,
                          child: Text(
                            '${(audio.volume * 100).round()}%',
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              color: p.muted,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Bento 2x2 Quick Tiles
                  Row(
                    children: [
                      Expanded(
                        child: StudioBentoTile(
                          icon: mode == LoopMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          label: '播放顺序',
                          value: modeLabel,
                          active: mode != LoopMode.off,
                          onTap: () => ref
                              .read(audioPlayerControllerProvider.notifier)
                              .setRepeatMode(switch (mode) {
                                LoopMode.off => LoopMode.one,
                                LoopMode.one => LoopMode.all,
                                LoopMode.all => LoopMode.off,
                              }),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: StudioBentoTile(
                          icon: Icons.tune_rounded,
                          label: '响度调节',
                          value: '${gain.decibels.toStringAsFixed(1)} dB',
                          active: gain.decibels.abs() >= 0.25,
                          onTap: () {
                            Navigator.pop(sheet);
                            _showGainDialog(context, p, gain.decibels);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: StudioBentoTile(
                          icon: Icons.translate_rounded,
                          label: '随听随译',
                          value: liveActive ? '运行中' : '实时听写翻译',
                          active: liveActive,
                          onTap: () {
                            Navigator.pop(sheet);
                            _toggleLive();
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: StudioBentoTile(
                          icon: Icons.auto_stories_rounded,
                          label: '剧情时间轴',
                          value: chaptersCount > 0
                              ? '$chaptersCount 个章节'
                              : 'AI 提取 / 手动打点',
                          active: chaptersCount > 0,
                          accentColor: p.green,
                          onTap: () {
                            Navigator.pop(sheet);
                            StoryChaptersSheet.show(context, track);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Grouped secondary actions
                  Material(
                    color: p.surface2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: p.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.queue_music_rounded,
                            color: p.accent,
                          ),
                          title: Text(S.of(context).playlistTitle),
                          subtitle: const Text('查看与切换当前播放队列'),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: p.dim,
                          ),
                          onTap: () {
                            Navigator.pop(sheet);
                            PlaylistDialog.show(context);
                          },
                        ),
                        Divider(height: 1, color: p.border),
                        if (track.workId != null) ...[
                          ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.edit_note_rounded,
                              color: p.accent,
                            ),
                            title: const Text('私密笔记与时间戳'),
                            subtitle: const Text('记录此刻亮点、雷点或助眠备注'),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              color: p.dim,
                            ),
                            onTap: () {
                              Navigator.pop(sheet);
                              WorkNotesSheet.show(
                                context,
                                workId: track.workId!,
                                workTitle: track.album ?? track.title,
                                activeTrack: track,
                                currentPosition:
                                    ref.read(positionProvider).valueOrNull ??
                                    Duration.zero,
                              );
                            },
                          ),
                          Divider(height: 1, color: p.border),
                          ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.album_outlined,
                              color: p.muted,
                            ),
                            title: const Text('作品详情'),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              color: p.dim,
                            ),
                            onTap: () {
                              Navigator.pop(sheet);
                              _navigateToWorkDetail(context, track.workId!);
                            },
                          ),
                          Divider(height: 1, color: p.border),
                        ],
                        ListTile(
                          dense: true,
                          leading: Icon(Icons.graphic_eq, color: p.accent),
                          title: const Text('本地听写'),
                          subtitle: const Text('使用 Transcribe 2 离线生成字幕'),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: p.dim,
                          ),
                          onTap: () {
                            Navigator.pop(sheet);
                            _handleLocalAsrAction(context, track, job);
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _bottomAction(
    KikoNextPalette p, {
    required IconData icon,
    Widget? iconWidget,
    required String label,
    VoidCallback? onTap,
    bool active = false,
  }) {
    final fg = onTap == null ? p.dim : (active ? p.accent : p.muted);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconWidget ?? Icon(icon, size: 20, color: fg),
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
    final color = job.isCompleted ? p.green : (job.isFailed ? p.red : p.accent);
    final label = job.isCompleted
        ? '本地字幕已生成'
        : (job.isFailed ? '本地听写失败' : '本地听写 ${(job.progress * 100).round()}%');
    return InkWell(
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const LocalAsrScreen())),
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

  Future<void> _toggleLive() async {
    final controller = ref.read(liveSubtitleProvider.notifier);
    if (ref.read(liveSubtitleProvider) != null) {
      controller.stop(resume: true);
      return;
    }
    final track = ref.read(currentTrackProvider).valueOrNull;
    if (track == null) return;
    var asr = ref.read(localAsrProvider);
    if (asr.isLoading) {
      await ref.read(localAsrProvider.notifier).refreshAll();
      if (!mounted) return;
      asr = ref.read(localAsrProvider);
    }
    if (asr.activeJob != null) {
      SnackBarUtil.showInfo(context, '请等待当前听写任务完成');
      return;
    }
    if (!asr.modelStatus.installed) {
      await ref.read(llmSettingsProvider.notifier).ensureLoaded();
      if (!mounted) return;
      final llmReady =
          liveTranslationConfig(ref.read(llmSettingsProvider)) != null;
      final action = await showStudioBottomSheet<String>(
        context: context,
        builder: (sheetCtx) {
          final palette = sheetCtx.kikoPalette;
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StudioSheetHeader(
                    title: '开启随听随译前还需准备',
                    subtitle: '本机先离线听写日语，再调用大模型实时翻译',
                    leading: Icon(
                      Icons.translate_rounded,
                      color: palette.accent,
                      size: 20,
                    ),
                    padding: const EdgeInsets.fromLTRB(4, 2, 0, 12),
                  ),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: palette.surface2,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.border),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.radio_button_unchecked_rounded,
                              size: 18,
                              color: palette.orange,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '1. 离线听写模型（必需）',
                                    style: TextStyle(
                                      color: palette.text,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    '推荐下载或导入 Transcribe 2 Nano W8',
                                    style: TextStyle(
                                      color: palette.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        Divider(height: 18, color: palette.border),
                        Row(
                          children: [
                            Icon(
                              llmReady
                                  ? Icons.check_circle_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              size: 18,
                              color: llmReady ? palette.green : palette.muted,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '2. DeepSeek / LLM 密钥（译文可选）',
                                    style: TextStyle(
                                      color: palette.text,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    llmReady
                                        ? '已配置，安装模型后即可双语随译'
                                        : '未配置密钥时仍可仅出日文听写，配置后支持中译',
                                    style: TextStyle(
                                      color: palette.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () => Navigator.pop(sheetCtx, 'model'),
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('去安装听写模型'),
                  ),
                  if (!llmReady) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.pop(sheetCtx, 'llm'),
                      icon: const Icon(Icons.key_rounded, size: 18),
                      label: const Text('去配置 LLM / DeepSeek 密钥'),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );
      if (!mounted || action == null) return;
      if (action == 'llm') {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const LLMSettingsScreen()),
        );
        return;
      }
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LocalAsrScreen(initialTab: 1)),
      );
      if (!mounted) return;
      asr = ref.read(localAsrProvider);
      if (!asr.modelStatus.installed ||
          asr.activeJob != null ||
          track != ref.read(currentTrackProvider).valueOrNull) {
        return;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await ref.read(llmSettingsProvider.notifier).ensureLoaded();
    await ref.read(localTranslateProvider.notifier).refreshAll();
    if (!mounted) return;
    final llmSettings = ref.read(llmSettingsProvider);
    final localTranslate = ref.read(localTranslateProvider).status;
    final saved = prefs.getString('live_effort');
    final effort =
        LiveEffort.values.where((e) => e.name == saved).firstOrNull ??
        switch (llmSettings.thinkingEffort.name) {
          'low' => LiveEffort.low,
          'high' || 'medium' => LiveEffort.high,
          _ => LiveEffort.none,
        };
    final config = liveTranslationConfig(llmSettings);
    var openLocalPlamoAfterDismiss = false;
    final setup = await showModalBottomSheet<LiveSetup>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.kikoPalette.surface,
      builder: (sheetCtx) => LiveSetupSheet(
        initialEffort: effort,
        savedKey: config?.key,
        serviceHost: config?.endpoint?.host,
        model: asr.modelStatus.displayName,
        workId: track.workId,
        localDirectory: track.subtitleWorkDirPath,
        localPlamoReady: localTranslate.installed,
        localPlamoModelName: localTranslate.activeDisplayName,
        localPlamoGlossaryCount: localTranslate.glossary.count,
        localPlamoGlossaryEnabled: localTranslate.settings.glossaryEnabled,
        onOpenLocalPlamo: () {
          openLocalPlamoAfterDismiss = true;
          Navigator.pop(sheetCtx);
        },
      ),
    );
    if (!mounted) return;
    if (openLocalPlamoAfterDismiss) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LocalTranslateScreen()),
      );
      return;
    }
    if (setup == null ||
        track != ref.read(currentTrackProvider).valueOrNull) {
      return;
    }
    setState(() => _showLyricView = true);
    if (!setup.useLocalPlamo && setup.key.isNotEmpty) {
      unawaited(prefs.setString('live_effort', setup.effort.name));
    }
    ref.read(archiveChoiceProvider(track).notifier).state = true;
    await controller.start(
      track,
      setup.key,
      useLocalPlamo: setup.useLocalPlamo,
      effort: setup.effort,
      scriptAttachment: setup.script,
      config: config,
      batchSize: setup.batch,
      preloadSeconds: setup.preload,
    );
  }

  Future<void> _searchLyrics(KikoNextPalette p) async {
    final track = ref.read(currentTrackProvider).valueOrNull;
    final lyrics = ref.read(playerLyricsProvider);
    if (track == null || lyrics.isLoading || lyrics.lyrics.isEmpty) return;
    final duration = ref.read(durationProvider).valueOrNull;
    final index = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: p.surface,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => LyricSearchSheet(lyrics: lyrics, duration: duration),
    );
    if (!mounted || index == null) return;
    final playing = ref.read(currentTrackProvider).valueOrNull;
    final time = ref.read(playerLyricsProvider).resolveSearchHit(
      lyrics,
      index,
      ref.read(durationProvider).valueOrNull,
    );
    if (playing == null ||
        playing.id != track.id ||
        playing.url != track.url ||
        playing.workId != track.workId ||
        time == null) {
      SnackBarUtil.showInfo(context, '音轨或字幕已切换，请重新搜索');
      return;
    }
    try {
      await ref
          .read(audioPlayerControllerProvider.notifier)
          .seekAndPersist(time);
      if (mounted) setState(() => _showLyricView = true);
    } catch (_) {
      if (mounted) SnackBarUtil.showError(context, '无法跳转到该字幕');
    }
  }

  void _showSubtitleToolsSheet(BuildContext context, KikoNextPalette p) {
    showStudioBottomSheet<void>(
      context: context,
      builder: (sheetCtx) => Consumer(
        builder: (_, ref, _) {
          final isFloating = ref.watch(floatingLyricEnabledProvider);
          final dynamicColorEnabled = ref.watch(playerDynamicColorProvider);
          final lyricState = ref.watch(lyricControllerProvider);
          final live = ref.watch(liveSubtitleProvider);
          final currentTrack = ref.watch(currentTrackProvider).valueOrNull;
          final chaptersCount = ref.watch(storyChapterProvider).chapters.length;
          final hasLyrics =
              live == null &&
              lyricState.lyrics.isNotEmpty &&
              ref.watch(displayedLiveRowsProvider) == null;
          final searchable = ref.watch(playerLyricsProvider).lyrics.isNotEmpty;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StudioSheetHeader(
                    title: '字幕与剧情工具',
                    subtitle: currentTrack?.title,
                    padding: const EdgeInsets.fromLTRB(4, 2, 0, 12),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: StudioBentoTile(
                          icon: Icons.auto_stories_rounded,
                          label: '剧情时间轴',
                          value: chaptersCount > 0
                              ? '$chaptersCount 个章节'
                              : 'AI 提炼章节',
                          active: chaptersCount > 0,
                          accentColor: p.green,
                          enabled: currentTrack != null,
                          onTap: currentTrack == null
                              ? null
                              : () {
                                  Navigator.pop(sheetCtx);
                                  StoryChaptersSheet.show(
                                    context,
                                    currentTrack,
                                  );
                                },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: StudioBentoTile(
                          icon: Icons.graphic_eq_rounded,
                          label: '听写队列',
                          value: '管理本地转写',
                          onTap: () {
                            Navigator.pop(sheetCtx);
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const LocalAsrScreen(),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Material(
                    color: p.surface2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: p.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        LiveTools(
                          onToggle: () {
                            Navigator.pop(sheetCtx);
                            _toggleLive();
                          },
                          onShow: () {
                            Navigator.pop(sheetCtx);
                            setState(() => _showLyricView = true);
                          },
                        ),
                        if (searchable) ...[
                          Divider(height: 1, color: p.border),
                          ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.search_rounded,
                              color: searchable ? p.accent : p.dim,
                            ),
                            title: const Text('搜索当前字幕'),
                            enabled: searchable && !lyricState.isLoading,
                            onTap: () {
                              Navigator.pop(sheetCtx);
                              _searchLyrics(p);
                            },
                          ),
                          Divider(height: 1, color: p.border),
                          ListTile(
                            dense: true,
                            leading: Icon(Icons.tune_rounded, color: p.muted),
                            title: Text(
                              S.of(context).subtitleTimingAdjustment,
                            ),
                            onTap: () {
                              Navigator.pop(sheetCtx);
                              showDialog(
                                context: context,
                                barrierColor: Colors.transparent,
                                builder: (_) =>
                                    const SubtitleAdjustmentDialog(),
                              );
                            },
                          ),
                        ],
                        if (hasLyrics) ...[
                          Divider(height: 1, color: p.border),
                          ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.auto_awesome_rounded,
                              color: p.accent,
                            ),
                            title: const Text('精校已有字幕'),
                            subtitle: const Text('保留时间轴，精校本地字幕或生成双语字幕'),
                            onTap: () {
                              final localPath = LocalFileUrl.pathFromUrl(
                                lyricState.lyricUrl,
                              );
                              final canSave =
                                  localPath != null &&
                                  RegExp(
                                    r'\.(lrc|vtt)$',
                                    caseSensitive: false,
                                  ).hasMatch(localPath);
                              Navigator.pop(sheetCtx);
                              SubtitlePolishDialog.show(
                                context,
                                localFilePath: canSave ? localPath : null,
                                initialLines: lyricState.lyrics,
                                titleHint: currentTrack?.title,
                                workId: currentTrack?.workId,
                                workTitle:
                                    currentTrack?.album ?? currentTrack?.title,
                                localDirectory:
                                    currentTrack?.subtitleWorkDirPath,
                              );
                            },
                          ),
                        ],
                        Divider(height: 1, color: p.border),
                        ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.picture_in_picture_alt_rounded,
                            color: isFloating ? p.accent : p.muted,
                          ),
                          title: Text(S.of(context).floatingSubtitle),
                          subtitle: Text(
                            isFloating ? '已开启桌面悬浮显示' : '需授予应用悬浮窗权限',
                            style: TextStyle(color: p.muted, fontSize: 11.5),
                          ),
                          trailing: Switch(
                            value: isFloating,
                            onChanged: (_) {
                              ref
                                  .read(floatingLyricEnabledProvider.notifier)
                                  .toggle();
                              Navigator.pop(sheetCtx);
                            },
                          ),
                          onTap: () {
                            ref
                                .read(floatingLyricEnabledProvider.notifier)
                                .toggle();
                            Navigator.pop(sheetCtx);
                          },
                        ),
                        Divider(height: 1, color: p.border),
                        ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.palette_outlined,
                            color: p.accent,
                          ),
                          title: const Text('封面自动选色'),
                          trailing: Switch(
                            value: dynamicColorEnabled,
                            activeThumbColor: p.accent,
                            onChanged: (_) => ref
                                .read(playerDynamicColorProvider.notifier)
                                .toggle(),
                          ),
                          onTap: () => ref
                              .read(playerDynamicColorProvider.notifier)
                              .toggle(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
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
    showDialog<void>(
      context: context,
      builder: (_) => AudioGainDialog(palette: p, initialDb: currentDb),
    );
  }

  Widget _buildTrackLoadingOverlay(BuildContext context, KikoNextPalette p) {
    return Positioned.fill(
      child: AbsorbPointer(
        child: ColoredBox(
          color: p.bg.withValues(alpha: 0.4),
          child: Center(child: CircularProgressIndicator(color: p.accent)),
        ),
      ),
    );
  }

  Widget _buildSubtitlePageAsrButton(
    KikoNextPalette p,
    AudioTrack? track,
    LocalAsrJob? trackJob, {
    bool compact = false,
  }) {
    if (track == null) return const SizedBox.shrink();
    if (trackJob != null) {
      if (!compact) return _buildInlineAsrPill(p, trackJob);
      final color = trackJob.isCompleted
          ? p.green
          : (trackJob.isFailed ? p.red : p.accent);
      final label = trackJob.isCompleted
          ? '本地字幕'
          : (trackJob.isFailed
                ? '听写失败'
                : '听写 ${(trackJob.progress * 100).round()}%');
      return Tooltip(
        message: trackJob.isCompleted ? '本地字幕已生成（点击管理）' : '查看本地听写进度',
        child: Material(
          color: color.withValues(alpha: 0.14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: color.withValues(alpha: 0.4)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const LocalAsrScreen())),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    trackJob.isCompleted
                        ? Icons.check_circle_outline_rounded
                        : Icons.graphic_eq_rounded,
                    size: 14,
                    color: color,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Tooltip(
      message: '本地 AI 听写字幕',
      child: Material(
        color: p.surface2.withValues(alpha: 0.94),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _handleLocalAsrAction(context, track, trackJob),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 12,
              vertical: compact ? 5 : 7,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.graphic_eq_rounded,
                  size: compact ? 14 : 15,
                  color: p.accent,
                ),
                const SizedBox(width: 5),
                Text(
                  compact ? '本地字幕' : '本地 AI 听写字幕',
                  style: TextStyle(
                    color: p.text,
                    fontSize: compact ? 11.5 : 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptySubtitlePrompt(
    KikoNextPalette p,
    AudioTrack? track,
    LocalAsrJob? trackJob,
  ) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.subtitles_outlined, color: p.muted, size: 38),
            const SizedBox(height: 12),
            Text(
              '这首音轨还没有字幕',
              style: TextStyle(
                color: p.text,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '离线本地听写生成整轨字幕，或使用随听随译实时生成',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.muted, fontSize: 12.5),
            ),
            const SizedBox(height: 16),
            if (trackJob != null) ...[
              _buildInlineAsrPill(p, trackJob),
              const SizedBox(height: 10),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                if (track != null && trackJob == null)
                  FilledButton.icon(
                    onPressed: () =>
                        _handleLocalAsrAction(context, track, trackJob),
                    icon: const Icon(Icons.graphic_eq_rounded, size: 18),
                    label: const Text('本地 AI 听写字幕'),
                  ),
                OutlinedButton.icon(
                  onPressed: _toggleLive,
                  icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: const Text('随听随译'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPortraitLyricView(KikoNextPalette p, AudioTrack? track) {
    final state = ref.watch(playerLyricsProvider);
    final live = ref.watch(liveSubtitleProvider);
    final trackJob = track == null
        ? null
        : ref.watch(localAsrProvider).jobForTrack(track);
    if (state.lyrics.isEmpty && !_isLyricLocked) {
      if (live != null || state.isLoading) {
        return Center(
          child: Text(
            live?.status ?? '正在载入字幕',
            style: TextStyle(color: p.muted),
          ),
        );
      }
      return _buildEmptySubtitlePrompt(p, track, trackJob);
    }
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
        Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => WorkDetailScreen(work: work)));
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

/// Gentle ASMR loudness adjustment dialog with preset chips and fine 0.5 dB control.
class AudioGainDialog extends ConsumerStatefulWidget {
  const AudioGainDialog({
    super.key,
    required this.palette,
    required this.initialDb,
  });

  static const presets = <double>[-3.0, 0.0, 1.5, 2.5, 3.5, 5.0];

  final KikoNextPalette palette;
  final double initialDb;

  static String formatPillLabel(double db) {
    final normalized = AudioGainSettings.normalize(db);
    if (normalized.abs() < 0.25) return '0dB';
    final sign = normalized > 0 ? '+' : '';
    final value = (normalized - normalized.roundToDouble()).abs() < 0.01
        ? normalized.round().toString()
        : normalized.toStringAsFixed(1);
    return '$sign${value}dB';
  }

  @override
  ConsumerState<AudioGainDialog> createState() => _AudioGainDialogState();
}

class _AudioGainDialogState extends ConsumerState<AudioGainDialog> {
  late double _localDb;

  @override
  void initState() {
    super.initState();
    _localDb = AudioGainSettings.normalize(widget.initialDb);
  }

  void _updateDecibels(double value) {
    final normalized = AudioGainSettings.normalize(value);
    setState(() => _localDb = normalized);
    ref.read(audioGainSettingsProvider.notifier).setDecibels(normalized);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final highGain = _localDb > 4.0;
    return AlertDialog(
      backgroundColor: p.surface,
      title: const Text('响度增益'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              for (final preset in AudioGainDialog.presets)
                ChoiceChip(
                  label: Text(
                    AudioGainDialog.formatPillLabel(preset),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: (_localDb - preset).abs() < 0.1
                          ? p.accent
                          : p.muted,
                    ),
                  ),
                  selected: (_localDb - preset).abs() < 0.1,
                  selectedColor: p.accent.withValues(alpha: 0.16),
                  backgroundColor: p.surface2,
                  side: BorderSide(
                    color: (_localDb - preset).abs() < 0.1
                        ? p.accent
                        : p.border,
                  ),
                  showCheckmark: false,
                  onSelected: (_) => _updateDecibels(preset),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Slider(
            value: _localDb.clamp(
              AudioGainSettings.minDecibels,
              AudioGainSettings.maxDecibels,
            ),
            min: AudioGainSettings.minDecibels,
            max: AudioGainSettings.maxDecibels,
            divisions: 48,
            label:
                '${_localDb >= 0 ? '+' : ''}${_localDb.toStringAsFixed(1)} dB',
            onChanged: _updateDecibels,
          ),
          Text(
            '${_localDb >= 0 ? '+' : ''}${_localDb.toStringAsFixed(1)} dB',
            style: TextStyle(
              color: highGain ? p.amber : p.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (highGain) ...[
            const SizedBox(height: 6),
            Text(
              '增益较高，请注意保护听力并避免削波爆音',
              style: TextStyle(color: p.amber, fontSize: 11.5),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _updateDecibels(AudioGainSettings.defaultDecibels);
            Navigator.pop(context);
          },
          child: const Text('重置'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(S.of(context).confirm),
        ),
      ],
    );
  }
}
