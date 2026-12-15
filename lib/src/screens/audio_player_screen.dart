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
import '../models/work.dart';
import '../providers/audio_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/floating_lyric_provider.dart';
import '../providers/local_asr_provider.dart';
import '../providers/lyric_provider.dart';
import '../providers/live_subtitle_provider.dart';
import '../providers/settings_provider.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';
import '../utils/string_utils.dart';
import '../utils/system_ui_style.dart';
import '../utils/local_file_url.dart';
import '../widgets/confirmation_dialog.dart';
import '../widgets/player/lyric_display_widget.dart';
import '../widgets/player/live_setup_sheet.dart';
import '../widgets/player/live_controls.dart';
import '../services/deepseek_live.dart';
import '../widgets/player/lyric_search_sheet.dart';
import '../widgets/player/player_cover_widget.dart';
import '../widgets/player/playlist_dialog.dart';
import '../widgets/player/sleep_timer_dialog.dart';
import '../widgets/player/smart_sleep_ambient.dart';
import '../widgets/subtitle_adjustment_dialog.dart';
import '../widgets/subtitle_polish_dialog.dart';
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
  static final _artworkColorCache = <String, ({Color accent, Color wash})>{};

  String? _extractedCoverKey;
  ({Color accent, Color wash})? _artworkColors;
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
        body: _buildPortraitLyricView(effectivePalette),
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
      centerTitle: true,
      leading: IconButton(
        icon: Icon(Icons.keyboard_arrow_down, color: p.text, size: 28),
        onPressed: () => Navigator.of(context).pop(),
      ),
      title: SizedBox(
        child: Row(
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
      ),
      actions: [
        Consumer(
          builder: (context, ref, _) {
            final lyricState = ref.watch(playerLyricsProvider);
            final hasLyrics =
                lyricState.lyrics.isNotEmpty && !lyricState.isLoading;
            if (!hasLyrics || !_showLyricView) {
              return const SizedBox.shrink();
            }
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(Icons.fullscreen, color: p.muted, size: 20),
                  onPressed: _enterLyricFullscreen,
                  tooltip: S.of(context).fullscreenLyrics,
                ),
                if (ref.watch(displayedLiveRowsProvider) == null)
                  _buildLyricTranslateAppBarButton(context, p),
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
            final asrState = ref.watch(localAsrProvider);
            final trackJob = asrState.jobForTrack(track);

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
                    Expanded(child: _buildPortraitLyricView(p))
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
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: trackJob != null
                          ? _buildInlineAsrPill(p, trackJob)
                          : InkWell(
                              onTap: () => _handleLocalAsrAction(
                                context,
                                track,
                                trackJob,
                              ),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: p.surface,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: p.border, width: 1),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.graphic_eq,
                                      size: 14,
                                      color: p.accent,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '本地 AI 听写字幕',
                                      style: TextStyle(
                                        color: p.muted,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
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
                      if (lyricState.lyrics.isEmpty) {
                        return Center(
                          child: Text(
                            ref.watch(liveSubtitleProvider)?.status ??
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
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: p.surface,
      builder: (sheet) => Consumer(
        builder: (_, ref, child) {
          final audio = ref.watch(audioPlayerControllerProvider);
          final gain = ref.watch(audioGainSettingsProvider);
          final job = ref.watch(localAsrProvider).jobForTrack(track);
          final mode = audio.repeatMode;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Row(
                      children: [
                        Icon(Icons.volume_up_outlined, color: p.muted),
                        Expanded(
                          child: Slider(
                            value: audio.volume.clamp(0.0, 1.0),
                            onChanged: (v) => ref
                                .read(audioPlayerControllerProvider.notifier)
                                .setVolume(v),
                          ),
                        ),
                        Text('${(audio.volume * 100).round()}%'),
                      ],
                    ),
                  ),
                  ListTile(
                    leading: Icon(
                      mode == LoopMode.one ? Icons.repeat_one : Icons.repeat,
                    ),
                    title: const Text('播放顺序'),
                    trailing: Text(switch (mode) {
                      LoopMode.off => '顺序播放',
                      LoopMode.one => '单曲循环',
                      LoopMode.all => '列表循环',
                    }),
                    onTap: () => ref
                        .read(audioPlayerControllerProvider.notifier)
                        .setRepeatMode(switch (mode) {
                          LoopMode.off => LoopMode.one,
                          LoopMode.one => LoopMode.all,
                          LoopMode.all => LoopMode.off,
                        }),
                  ),
                  ListTile(
                    leading: const Icon(Icons.tune_rounded),
                    title: const Text('响度调节'),
                    trailing: Text('${gain.decibels.toStringAsFixed(1)} dB'),
                    onTap: () {
                      Navigator.pop(sheet);
                      _showGainDialog(context, p, gain.decibels);
                    },
                  ),
                  if (track.workId != null)
                    ListTile(
                      leading: const Icon(Icons.album_outlined),
                      title: const Text('作品详情'),
                      onTap: () {
                        Navigator.pop(sheet);
                        _navigateToWorkDetail(context, track.workId!);
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.graphic_eq),
                    title: const Text('本地听写'),
                    onTap: () {
                      Navigator.pop(sheet);
                      _handleLocalAsrAction(context, track, job);
                    },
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
    if (!mounted) return;
    final llmSettings = ref.read(llmSettingsProvider);
    final saved = prefs.getString('live_effort');
    final effort =
        LiveEffort.values.where((e) => e.name == saved).firstOrNull ??
        switch (llmSettings.thinkingEffort.name) {
          'low' => LiveEffort.low,
          'high' || 'medium' => LiveEffort.high,
          _ => LiveEffort.none,
        };
    final config = liveTranslationConfig(llmSettings);
    final setup = await showModalBottomSheet<LiveSetup>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.kikoPalette.surface,
      builder: (_) => LiveSetupSheet(
        initialEffort: effort,
        savedKey: config?.key,
        serviceHost: config?.endpoint?.host,
        model: asr.modelStatus.displayName,
        workId: track.workId,
        localDirectory: track.subtitleWorkDirPath,
      ),
    );
    if (!mounted ||
        setup == null ||
        track != ref.read(currentTrackProvider).valueOrNull) {
      return;
    }
    setState(() => _showLyricView = true);
    if (setup.key.isNotEmpty) {
      unawaited(prefs.setString('live_effort', setup.effort.name));
    }
    ref.read(archiveChoiceProvider(track).notifier).state = true;
    await controller.start(
      track,
      effort: setup.effort,
      setup.key,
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
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      elevation: 0,
      isScrollControlled: true,
      useSafeArea: true,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: p.border),
      ),
      builder: (sheetCtx) => Consumer(
        builder: (_, ref, _) {
          final isFloating = ref.watch(floatingLyricEnabledProvider);
          final dynamicColorEnabled = ref.watch(playerDynamicColorProvider);
          final lyricState = ref.watch(lyricControllerProvider);
          final live = ref.watch(liveSubtitleProvider);
          final hasLyrics =
              live == null &&
              lyricState.lyrics.isNotEmpty &&
              ref.watch(displayedLiveRowsProvider) == null;
          final searchable = ref.watch(playerLyricsProvider).lyrics.isNotEmpty;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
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
                  if (searchable)
                    ListTile(
                      leading: Icon(
                        Icons.search,
                        color: searchable ? p.accent : p.dim,
                      ),
                      title: const Text('搜索当前字幕'),

                      enabled: searchable && !lyricState.isLoading,
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        _searchLyrics(p);
                      },
                    ),
                  if(searchable)ListTile(
                    leading: Icon(Icons.tune, color: p.muted),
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
                        ref
                            .read(floatingLyricEnabledProvider.notifier)
                            .toggle();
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
                    title: const Text('听写任务'),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const LocalAsrScreen(),
                        ),
                      );
                    },
                  ),
                  if (hasLyrics)
                    ListTile(
                      enabled: hasLyrics,
                      leading: Icon(
                        Icons.auto_awesome,
                        color: hasLyrics ? p.accent : p.dim,
                      ),
                      title: const Text('精校已有字幕'),
                      subtitle: Text(
                        hasLyrics ? '保留时间轴，精校本地字幕或生成双语字幕' : '需先加载字幕',
                      ),
                      onTap: hasLyrics
                          ? () {
                              final localPath = LocalFileUrl.pathFromUrl(
                                lyricState.lyricUrl,
                              );
                              final canSave =
                                  localPath != null &&
                                  RegExp(
                                    r'\.(lrc|vtt)$',
                                    caseSensitive: false,
                                  ).hasMatch(localPath);
                              final currentTrack = ref
                                  .read(currentTrackProvider)
                                  .valueOrNull;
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
                            }
                          : null,
                    ),
                  ListTile(
                    leading: Icon(Icons.palette_outlined, color: p.accent),
                    title: const Text('封面自动选色'),
                    trailing: Switch(
                      value: dynamicColorEnabled,
                      activeThumbColor: p.accent,
                      onChanged: (_) => ref
                          .read(playerDynamicColorProvider.notifier)
                          .toggle(),
                    ),
                    onTap: () =>
                        ref.read(playerDynamicColorProvider.notifier).toggle(),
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

  Widget _buildPortraitLyricView(KikoNextPalette p) {
    final state=ref.watch(playerLyricsProvider);
    final live=ref.watch(liveSubtitleProvider);
    if(state.lyrics.isEmpty && !_isLyricLocked) {
      if(live!=null || state.isLoading) {
        return Center(child:Text(live?.status??'正在载入字幕',style:TextStyle(color:p.muted)));
      }
      return Center(child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        Icon(Icons.subtitles_outlined,color:p.muted,size:36),
        const SizedBox(height:12),
        Text('这首音轨还没有字幕',style:TextStyle(color:p.text,fontWeight:FontWeight.w600,fontSize:16)),
        const SizedBox(height:14),
        FilledButton.icon(onPressed:_toggleLive,icon:const Icon(Icons.auto_awesome_outlined,size:18),label:const Text('生成字幕')),
      ])));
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
                    final controller = ref.read(
                      lyricControllerProvider.notifier,
                    );
                    if (isTranslated) {
                      await controller.toggleTranslation();
                      return;
                    }
                    final confirmed = await _confirmLyricTranslationIfNeeded(
                      context,
                    );
                    if (!confirmed) return;
                    final savedPath = await controller
                        .translateAndSaveCurrentLyrics();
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
