import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/lyric.dart';
import '../../providers/audio_provider.dart';
import '../../providers/live_subtitle_provider.dart';
import '../../providers/player_lyric_style_provider.dart';
import '../../../l10n/app_localizations.dart';

/// 小字幕显示组件（在封面下方显示当前字幕）
class LyricDisplay extends ConsumerWidget {
  final String? albumName;

  const LyricDisplay({super.key, this.albumName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lyricState = ref.watch(playerLyricsProvider);
    final currentLyric = ref
        .watch(positionProvider)
        .whenOrNull(
          data: (pos) =>
              LyricParser.getCurrentLyric(lyricState.displayLyrics, pos),
        );
    final lyricSettings = ref.watch(playerLyricSettingsProvider);

    // 如果有字幕，显示字幕
    if (lyricState.lyrics.isNotEmpty) {
      return AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        child: Container(
          constraints: const BoxConstraints(minHeight: 23),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
          child: Center(
            child: Text(
              currentLyric ?? '♪',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.bold,
                height: lyricSettings.smallLineHeight,
                fontSize: lyricSettings.smallFontSize,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    // 没有字幕时显示专辑名
    if (albumName != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
        child: Text(
          albumName!,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    return const SizedBox.shrink();
  }
}

/// 全屏字幕显示组件（横屏或竖屏全屏模式）
class FullLyricDisplay extends ConsumerStatefulWidget {
  final Duration? seekingPosition;
  final bool isPortrait;
  final bool isLocked;
  final VoidCallback? onLongPress;

  const FullLyricDisplay({
    super.key,
    this.seekingPosition,
    this.isPortrait = false,
    this.isLocked = false,
    this.onLongPress,
  });

  @override
  ConsumerState<FullLyricDisplay> createState() => _FullLyricDisplayState();
}

class _FullLyricDisplayState extends ConsumerState<FullLyricDisplay> {
  static const _center = ValueKey('lyric-center');
  int _anchor = 0;
  int? _currentLyricIndex;
  List<LyricLine>? _lines;
  int? _generation;
  GlobalKey _activeKey = GlobalKey();
  int _revision = 0;
  Size? _viewport;

  // A distant seek starts a new viewport at the target, without measuring
  // the wrapped text of every earlier cue. Adjacent cues scroll smoothly.
  void _follow(int index, List<LyricLine> lines, int? generation) {
    final continuous = generation != null && generation == _generation;
    _generation = generation;
    if (continuous &&
        index == _currentLyricIndex &&
        _anchor <= lines.length &&
        (index < 0 ||
            (index < (_lines?.length ?? 0) &&
                _lines![index].text == lines[index].text))) {
      _lines = lines;
      return;
    }
    if (index == _currentLyricIndex && identical(lines, _lines)) return;
    final previous = _currentLyricIndex;
    final jump =
        previous == null ||
        (index - previous).abs() > 1 ||
        (!continuous && !identical(lines, _lines)) ||
        _anchor > lines.length ||
        index < 0;
    _currentLyricIndex = index;
    _lines = lines;
    if (jump || previous != index) _activeKey = GlobalKey();
    final key = _activeKey;
    if (jump) {
      _anchor = index < 0 ? 0 : index;
      _revision++;
    }
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || key != _activeKey) return;
      final item = key.currentContext;
      if (item == null) {
        // A manual scroll can move even the next cue outside the cache.
        if (!jump) {
          setState(() {
            _currentLyricIndex = null;
          });
        }
        return;
      }
      // Measure in viewport coordinates so both forward and reverse slivers
      // use the same center, including after a wrapped cue changes height.
      final scrollable = Scrollable.of(item);
      final position = scrollable.position;
      final box = item.findRenderObject() as RenderBox;
      final center = box.localToGlobal(
        box.size.center(Offset.zero),
        ancestor: scrollable.context.findRenderObject(),
      );
      final target =
          (position.pixels + center.dy - position.viewportDimension / 2).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          );
      if (jump || widget.seekingPosition != null) {
        position.jumpTo(target);
      } else {
        position.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _onLyricTap(int index) {
    final lyrics = ref.read(playerLyricsProvider);
    if (lyrics.isLoading || index >= lyrics.lyrics.length) return;
    final time = lyrics.seekTime(index, ref.read(durationProvider).valueOrNull);
    ref.read(audioPlayerControllerProvider.notifier).seekAndPersist(time);
  }

  @override
  Widget build(BuildContext context) {
    final lyricState = ref.watch(playerLyricsProvider);
    final position = ref.watch(positionProvider);
    final lyricSettings = ref.watch(playerLyricSettingsProvider);

    return position.when(
      data: (pos) {
        final displayLyrics = lyricState.displayLyrics;
        final generation = ref.watch(
          liveSubtitleProvider.select((v) => v?.generation),
        );
        final currentIndex = LyricParser.indexAt(
          displayLyrics,
          widget.seekingPosition ?? pos,
        );
        Widget buildLine(int index, GlobalKey activeKey) {
          final lyric = displayLyrics[index];
          final isActive = index == currentIndex;
          final isPast = index < currentIndex;

          return GestureDetector(
            key: isActive ? activeKey : null,
            onTap: widget.isLocked ? null : () => _onLyricTap(index),
            onLongPress: widget.onLongPress,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              margin: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(
                color: isActive
                    ? Theme.of(
                        context,
                      ).colorScheme.primaryContainer.withValues(alpha: 0.3)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                lyric.text,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: isActive
                      ? Theme.of(context).colorScheme.primary
                      : isPast
                      ? Theme.of(
                          context,
                        ).colorScheme.onSurfaceVariant.withValues(alpha: 0.5)
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                  fontSize: isActive
                      ? lyricSettings.fullActiveFontSize
                      : lyricSettings.fullInactiveFontSize,
                  height: lyricSettings.fullLineHeight,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          );
        }

        return GestureDetector(
          onLongPress: widget.onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (_viewport != constraints.biggest) {
                  _viewport = constraints.biggest;
                  _currentLyricIndex = null;
                }
                _follow(currentIndex, displayLyrics, generation);
                final activeKey = _activeKey;
                final anchor = _anchor;
                // Leave enough scroll range to center even a single short cue.
                final edge = constraints.maxHeight / 2;
                return CustomScrollView(
                  key: ValueKey(_revision),
                  primary: false,
                  center: _center,
                  anchor: 0.5,
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.only(top: edge),
                      sliver: SliverList.builder(
                        itemCount: anchor,
                        itemBuilder: (context, i) =>
                            buildLine(anchor - 1 - i, activeKey),
                      ),
                    ),
                    SliverPadding(
                      key: _center,
                      padding: EdgeInsets.only(bottom: edge),
                      sliver: SliverList.builder(
                        itemCount: displayLyrics.length - anchor,
                        itemBuilder: (context, i) =>
                            buildLine(anchor + i, activeKey),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => Center(child: Text(S.of(context).loadFailed)),
    );
  }
}
