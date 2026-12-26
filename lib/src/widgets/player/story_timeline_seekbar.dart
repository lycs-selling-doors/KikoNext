import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/story_chapter.dart';
import '../../utils/kiko_next_palette.dart';
import '../../utils/string_utils.dart';

/// Audio seekbar enhanced with clickable story-chapter dots on the track and a
/// floating knowledge/preview overlay card while scrubbing.
class StoryTimelineSeekbar extends StatefulWidget {
  const StoryTimelineSeekbar({
    super.key,
    required this.chapters,
    required this.value,
    required this.duration,
    required this.displayPosition,
    required this.isDragging,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final List<StoryChapter> chapters;
  final double value;
  final Duration duration;
  final Duration displayPosition;
  final bool isDragging;
  final ValueChanged<double> onChangeStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  /// Resolves the chapter index active at [positionMs], or -1 when empty.
  static int chapterIndexAt(List<StoryChapter> chapters, int positionMs) {
    if (chapters.isEmpty) return -1;
    var active = 0;
    for (var i = 0; i < chapters.length; i++) {
      if (chapters[i].startMs <= positionMs) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  /// Finds the nearest chapter within [maxFractionDelta] of [fraction] for
  /// magnetic tap-on-dot snapping.
  static StoryChapter? findNearestChapter(
    List<StoryChapter> chapters,
    Duration duration,
    double fraction, {
    double maxFractionDelta = 0.04,
  }) {
    final totalMs = duration.inMilliseconds;
    if (chapters.isEmpty || totalMs <= 0) return null;
    StoryChapter? best;
    var bestDist = maxFractionDelta;
    for (final chapter in chapters) {
      final dotFrac = (chapter.startMs / totalMs).clamp(0.0, 1.0);
      final dist = (fraction - dotFrac).abs();
      if (dist <= bestDist) {
        bestDist = dist;
        best = chapter;
      }
    }
    return best;
  }

  @override
  State<StoryTimelineSeekbar> createState() => _StoryTimelineSeekbarState();
}

class _StoryTimelineSeekbarState extends State<StoryTimelineSeekbar> {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _scrubOverlay;
  double _sliderWidth = 320;
  double? _firstChangedValue;
  double _dragMaxDelta = 0;
  int _changeCount = 0;
  double _localDragValue = 0;
  bool _localDragging = false;
  int _lastHapticChapterIndex = -1;

  bool get _showingPreview =>
      (_localDragging || widget.isDragging) && widget.chapters.isNotEmpty;

  @override
  void didUpdateWidget(covariant StoryTimelineSeekbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_showingPreview) {
      _removeOverlay();
    } else if (_scrubOverlay != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrubOverlay?.markNeedsBuild();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showingPreview) _ensureOverlay();
      });
    }
  }

  @override
  void deactivate() {
    _removeOverlay();
    super.deactivate();
  }

  @override
  void dispose() {
    _removeOverlay();
    super.dispose();
  }

  void _ensureOverlay() {
    if (_scrubOverlay != null || !mounted || !_showingPreview) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    _scrubOverlay = OverlayEntry(builder: _buildScrubOverlay);
    overlay.insert(_scrubOverlay!);
  }

  void _removeOverlay() {
    _scrubOverlay?.remove();
    _scrubOverlay = null;
  }

  void _handleStart(double value) {
    _localDragging = true;
    _firstChangedValue = null;
    _dragMaxDelta = 0;
    _changeCount = 0;
    _localDragValue = value;
    final ms = (value * widget.duration.inMilliseconds).round();
    _lastHapticChapterIndex = StoryTimelineSeekbar.chapterIndexAt(
      widget.chapters,
      ms,
    );
    widget.onChangeStart(value);
    if (widget.chapters.isNotEmpty) {
      _ensureOverlay();
      _scrubOverlay?.markNeedsBuild();
    }
  }

  void _handleChanged(double value) {
    _localDragging = true;
    _localDragValue = value;
    _changeCount++;
    if (_firstChangedValue == null) {
      _firstChangedValue = value;
    } else {
      _dragMaxDelta = math.max(
        _dragMaxDelta,
        (value - _firstChangedValue!).abs(),
      );
    }
    if (widget.chapters.isNotEmpty && widget.duration.inMilliseconds > 0) {
      final ms = (value * widget.duration.inMilliseconds).round();
      final idx = StoryTimelineSeekbar.chapterIndexAt(widget.chapters, ms);
      if (idx != _lastHapticChapterIndex && idx >= 0) {
        _lastHapticChapterIndex = idx;
        HapticFeedback.selectionClick();
      }
      _ensureOverlay();
      _scrubOverlay?.markNeedsBuild();
    }
    widget.onChanged(value);
  }

  void _handleEnd(double value) {
    var targetValue = value;
    final totalMs = widget.duration.inMilliseconds;
    // Magnetic snap when the user taps directly on a chapter dot on the track.
    final isTap = _changeCount <= 1 || _dragMaxDelta < 0.02;
    if (isTap && widget.chapters.isNotEmpty && totalMs > 0) {
      final nearest = StoryTimelineSeekbar.findNearestChapter(
        widget.chapters,
        widget.duration,
        value,
      );
      if (nearest != null) {
        targetValue = (nearest.startMs / totalMs).clamp(0.0, 1.0);
        HapticFeedback.selectionClick();
      }
    }
    _localDragging = false;
    _removeOverlay();
    widget.onChangeEnd(targetValue);
  }

  Color _moodColor(KikoNextPalette p, String mood) => switch (mood) {
    '耳边' || '高能' => p.orange,
    '助眠' => p.green,
    '互动' => p.amber,
    _ => p.accent,
  };

  Widget _buildScrubOverlay(BuildContext overlayContext) {
    if (!mounted || widget.chapters.isEmpty) return const SizedBox.shrink();
    final p = context.kikoPalette;
    final totalMs = widget.duration.inMilliseconds;
    final frac = (_localDragging ? _localDragValue : widget.value).clamp(
      0.0,
      1.0,
    );
    final scrubMs = totalMs > 0
        ? (frac * totalMs).round()
        : widget.displayPosition.inMilliseconds;
    final activeIdx = StoryTimelineSeekbar.chapterIndexAt(
      widget.chapters,
      scrubMs,
    );
    if (activeIdx < 0) return const SizedBox.shrink();
    final chapter = widget.chapters[activeIdx];
    final nextChapter = activeIdx + 1 < widget.chapters.length
        ? widget.chapters[activeIdx + 1]
        : null;
    final endMs = nextChapter?.startMs ?? totalMs;
    final segLen = math.max(1, endMs - chapter.startMs);
    final segProgress = ((scrubMs - chapter.startMs) / segLen).clamp(0.0, 1.0);
    final moodColor = _moodColor(p, chapter.mood);
    final cardWidth = _sliderWidth.clamp(220.0, 340.0);
    final arrowX = (14 + frac * (cardWidth - 28)).clamp(20.0, cardWidth - 20.0);

    return Positioned(
      width: cardWidth,
      child: IgnorePointer(
        child: CompositedTransformFollower(
          link: _layerLink,
          showWhenUnlinked: false,
          targetAnchor: Alignment.topCenter,
          followerAnchor: Alignment.bottomCenter,
          offset: const Offset(0, -8),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                  Container(
                    key: const ValueKey('story_scrub_knowledge_card'),
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 11),
                    decoration: BoxDecoration(
                      color: p.surface.withValues(alpha: 0.96),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: moodColor.withValues(alpha: 0.45),
                        width: 1.1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: p.accent.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                formatDuration(
                                  Duration(milliseconds: scrubMs),
                                  padHours: false,
                                ),
                                style: TextStyle(
                                  color: p.accent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            if (chapter.mood.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: moodColor.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  chapter.mood,
                                  style: TextStyle(
                                    color: moodColor,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                            const Spacer(),
                            Text(
                              '第 ${activeIdx + 1}/${widget.chapters.length} 章',
                              style: TextStyle(
                                color: p.dim,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          chapter.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.text,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          chapter.summary.isNotEmpty
                              ? chapter.summary
                              : '起始于 ${formatDuration(chapter.position, padHours: false)} · 可在剧情时间轴补充本章剧情摘要',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.muted,
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 9),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: segProgress,
                            minHeight: 3,
                            backgroundColor: p.track,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              moodColor,
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Row(
                          children: [
                            Text(
                              '${formatDuration(chapter.position, padHours: false)} – ${formatDuration(Duration(milliseconds: math.max(endMs, chapter.startMs)), padHours: false)}',
                              style: TextStyle(
                                color: p.dim,
                                fontSize: 10.5,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            if (nextChapter != null) ...[
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '下一章 · ${nextChapter.title}',
                                  textAlign: TextAlign.end,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: p.dim,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: cardWidth,
                    height: 8,
                    child: CustomPaint(
                      painter: _ScrubArrowPainter(
                        centerX: arrowX,
                        fillColor: p.surface.withValues(alpha: 0.96),
                        borderColor: moodColor.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                ],
              ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final chapters = widget.chapters;
    final totalMs = widget.duration.inMilliseconds;
    final displayMs = widget.displayPosition.inMilliseconds;
    final activeIdx = StoryTimelineSeekbar.chapterIndexAt(chapters, displayMs);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Seekbar with pixel-aligned chapter dots & floating scrub card anchor
        LayoutBuilder(
          builder: (context, constraints) {
            _sliderWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 320;
            final dotSpecs = totalMs > 0
                ? [
                    for (var i = 0; i < chapters.length; i++)
                      _ChapterDotSpec(
                        fraction: (chapters[i].startMs / totalMs).clamp(
                          0.0,
                          1.0,
                        ),
                        color: _moodColor(p, chapters[i].mood),
                        active: i == activeIdx,
                      ),
                  ]
                : const <_ChapterDotSpec>[];

            return CompositedTransformTarget(
              link: _layerLink,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4.5,
                  activeTrackColor: p.accent,
                  inactiveTrackColor: p.track,
                  thumbColor: p.accent,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                  trackShape: _ChapterDotSliderTrackShape(
                    dots: dotSpecs,
                    haloColor: p.bg,
                  ),
                ),
                child: Slider(
                  value: widget.value.clamp(0.0, 1.0),
                  onChangeStart: _handleStart,
                  onChanged: _handleChanged,
                  onChangeEnd: _handleEnd,
                ),
              ),
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDuration(widget.displayPosition, padHours: false),
                style: TextStyle(
                  color: p.dim,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                formatDuration(widget.duration, padHours: false),
                style: TextStyle(
                  color: p.dim,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ChapterDotSpec {
  const _ChapterDotSpec({
    required this.fraction,
    required this.color,
    required this.active,
  });

  final double fraction;
  final Color color;
  final bool active;
}

class _ChapterDotSliderTrackShape extends RoundedRectSliderTrackShape {
  const _ChapterDotSliderTrackShape({
    required this.dots,
    required this.haloColor,
  });

  final List<_ChapterDotSpec> dots;
  final Color haloColor;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    if (dots.isEmpty) return;

    final trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final canvas = context.canvas;
    final haloPaint = Paint()..color = haloColor;

    for (final dot in dots) {
      final frac = textDirection == TextDirection.rtl
          ? 1.0 - dot.fraction
          : dot.fraction;
      final cx = trackRect.left + trackRect.width * frac;
      final cy = trackRect.center.dy;
      final center = Offset(cx, cy);
      final haloR = dot.active ? 6.0 : 5.2;
      final dotR = dot.active ? 4.2 : 3.4;

      canvas.drawCircle(center, haloR, haloPaint);
      canvas.drawCircle(center, dotR, Paint()..color = dot.color);
    }
  }
}

class _ScrubArrowPainter extends CustomPainter {
  const _ScrubArrowPainter({
    required this.centerX,
    required this.fillColor,
    required this.borderColor,
  });

  final double centerX;
  final Color fillColor;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(centerX - 7, 0)
      ..lineTo(centerX, size.height)
      ..lineTo(centerX + 7, 0)
      ..close();
    canvas.drawPath(path, Paint()..color = fillColor);

    final borderPath = Path()
      ..moveTo(centerX - 7, 0)
      ..lineTo(centerX, size.height)
      ..lineTo(centerX + 7, 0);
    canvas.drawPath(
      borderPath,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
  }

  @override
  bool shouldRepaint(covariant _ScrubArrowPainter oldDelegate) =>
      oldDelegate.centerX != centerX ||
      oldDelegate.fillColor != fillColor ||
      oldDelegate.borderColor != borderColor;
}
