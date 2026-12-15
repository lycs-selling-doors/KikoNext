import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../models/smart_sleep_settings.dart';
import '../../providers/audio_provider.dart';
import '../../utils/kiko_next_palette.dart';

/// Inline animated Smart Sleep status bar rendered directly on the player screen.
/// Uses a calm 3.8-second lunar breathing rhythm and stops its ticker immediately
/// when Smart Sleep is inactive.
class SmartSleepStatusBanner extends ConsumerStatefulWidget {
  final VoidCallback onTap;

  const SmartSleepStatusBanner({super.key, required this.onTap});

  @override
  ConsumerState<SmartSleepStatusBanner> createState() =>
      _SmartSleepStatusBannerState();
}

class _SmartSleepStatusBannerState extends ConsumerState<SmartSleepStatusBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3800),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _syncAnimation(bool active, bool fadingOut) {
    final targetDuration = fadingOut
        ? const Duration(milliseconds: 2200)
        : const Duration(milliseconds: 3800);
    if (_controller.duration != targetDuration) {
      _controller.duration = targetDuration;
      if (_controller.isAnimating) {
        _controller.repeat();
      }
    }
    if (active && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!active && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final timerState = ref.watch(sleepTimerProvider);
    final active = timerState.isSmartSleep;
    final fadingOut = timerState.isFadingOut;
    _syncAnimation(active, fadingOut);

    return AnimatedSize(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, -0.18),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: !active
            ? const SizedBox.shrink(key: ValueKey('smart_sleep_banner_empty'))
            : Padding(
                key: const ValueKey('smart_sleep_banner_active'),
                padding: const EdgeInsets.only(bottom: 8),
                child: _buildActiveCard(context, timerState),
              ),
      ),
    );
  }

  Widget _buildActiveCard(BuildContext context, SleepTimerState timerState) {
    final s = S.of(context);
    final p = context.kikoPalette;
    final phase = timerState.smartSleepPhase;
    final fadingOut = phase == SmartSleepPhase.fadingOut;
    final detecting = phase == SmartSleepPhase.detectingStillness;
    final accent = fadingOut ? p.orange : p.accent;

    final String title = switch (phase) {
      SmartSleepPhase.fadingOut => s.smartSleepFadingOut,
      SmartSleepPhase.detectingStillness => s.smartSleepDetectingStillness,
      SmartSleepPhase.waitingScreenOff ||
      SmartSleepPhase.idle => s.smartSleepWaitingScreenOff,
    };

    final String subtitle = switch (phase) {
      SmartSleepPhase.fadingOut => s.smartSleepSeconds(
        timerState.fadeRemaining?.inSeconds ?? 0,
      ),
      SmartSleepPhase.detectingStillness => s.smartSleepStillProgress(
        timerState.formattedStillElapsed,
        timerState.formattedStillTarget,
      ),
      SmartSleepPhase.waitingScreenOff || SmartSleepPhase.idle =>
        '${s.smartSleepStillDuration}: ${s.nMinutes(timerState.smartSleepSettings.stillMinutes)}',
    };

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final breath = 0.5 - 0.5 * math.cos(_controller.value * 2 * math.pi);
          final borderAlpha = 0.24 + 0.30 * breath;
          final washAlpha = 0.08 + 0.07 * breath;
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Color.alphaBlend(
                        accent.withValues(alpha: washAlpha),
                        p.surface,
                      ),
                      p.surface,
                    ],
                  ),
                  border: Border.all(
                    color: accent.withValues(alpha: borderAlpha),
                    width: 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 38,
                            height: 38,
                            child: CustomPaint(
                              painter: _SmartSleepOrbPainter(
                                phase: _controller.value,
                                color: accent,
                                progress: detecting
                                    ? timerState.stillnessProgress
                                    : null,
                                fadingOut: fadingOut,
                              ),
                              child: Center(
                                child: Transform.rotate(
                                  angle:
                                      math.sin(
                                        _controller.value * 2 * math.pi,
                                      ) *
                                      0.09,
                                  child: Transform.scale(
                                    scale: 0.94 + 0.10 * breath,
                                    child: Icon(
                                      fadingOut
                                          ? Icons.volume_down_rounded
                                          : Icons.nights_stay_rounded,
                                      size: 18,
                                      color: accent,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: p.text,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: fadingOut ? accent : p.muted,
                                    fontSize: 11.5,
                                    fontWeight: fadingOut
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (fadingOut)
                            TextButton(
                              onPressed: () {
                                ref
                                    .read(sleepTimerProvider.notifier)
                                    .notifyUserInteraction();
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: accent,
                                backgroundColor: accent.withValues(alpha: 0.14),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                              child: Text(
                                s.smartSleepImAwake,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            )
                          else
                            IconButton(
                              tooltip: s.smartSleepCancel,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: p.muted,
                              ),
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              onPressed: () {
                                ref
                                    .read(sleepTimerProvider.notifier)
                                    .cancelTimer();
                              },
                            ),
                        ],
                      ),
                    ),
                    if (detecting)
                      SizedBox(
                        height: 2.5,
                        child: LinearProgressIndicator(
                          value: timerState.stillnessProgress,
                          backgroundColor: accent.withValues(alpha: 0.12),
                          color: accent.withValues(alpha: 0.85),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SmartSleepOrbPainter extends CustomPainter {
  final double phase;
  final Color color;
  final double? progress;
  final bool fadingOut;

  _SmartSleepOrbPainter({
    required this.phase,
    required this.color,
    required this.progress,
    required this.fadingOut,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = size.shortestSide / 2;

    // Two concentric sleep-breathing sonar rings.
    for (final offset in const [0.0, 0.5]) {
      final raw = (phase + offset) % 1.0;
      final t = fadingOut ? (1.0 - raw) : raw;
      final radius = maxR * (0.42 + 0.56 * t);
      final alpha = (1.0 - raw) * (fadingOut ? 0.36 : 0.28);
      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = color.withValues(alpha: alpha.clamp(0.0, 1.0));
      canvas.drawCircle(center, radius, ringPaint);
    }

    // Soft core ambient fill.
    final breath = 0.5 - 0.5 * math.cos(phase * 2 * math.pi);
    final corePaint = Paint()
      ..style = PaintingStyle.fill
      ..color = color.withValues(alpha: 0.12 + 0.08 * breath);
    canvas.drawCircle(center, maxR * 0.66, corePaint);

    // Optional stillness progress arc around the orb.
    if (progress != null && progress! > 0) {
      final arcPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: 0.85);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: maxR * 0.86),
        -math.pi / 2,
        2 * math.pi * progress!.clamp(0.0, 1.0),
        false,
        arcPaint,
      );
    }

    // Subtle twinkling stars on the upper-right perimeter.
    final star1Alpha =
        (0.25 + 0.65 * (0.5 + 0.5 * math.sin(phase * 2 * math.pi))).clamp(
          0.0,
          1.0,
        );
    final star2Alpha =
        (0.20 + 0.60 * (0.5 + 0.5 * math.cos(phase * 2 * math.pi))).clamp(
          0.0,
          1.0,
        );
    canvas.drawCircle(
      Offset(center.dx + maxR * 0.58, center.dy - maxR * 0.52),
      1.6,
      Paint()..color = color.withValues(alpha: star1Alpha),
    );
    canvas.drawCircle(
      Offset(center.dx - maxR * 0.56, center.dy - maxR * 0.44),
      1.2,
      Paint()..color = color.withValues(alpha: star2Alpha),
    );
  }

  @override
  bool shouldRepaint(covariant _SmartSleepOrbPainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.color != color ||
        oldDelegate.progress != progress ||
        oldDelegate.fadingOut != fadingOut;
  }
}

/// Serene nocturnal breathing halo around the album artwork while Smart Sleep is armed.
class SmartSleepCoverAura extends StatefulWidget {
  final bool active;
  final bool fadingOut;
  final Widget child;

  const SmartSleepCoverAura({
    super.key,
    required this.active,
    required this.fadingOut,
    required this.child,
  });

  @override
  State<SmartSleepCoverAura> createState() => _SmartSleepCoverAuraState();
}

class _SmartSleepCoverAuraState extends State<SmartSleepCoverAura>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    );
    if (widget.active) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant SmartSleepCoverAura oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.active && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      return widget.child;
    }
    final p = context.kikoPalette;
    final accent = widget.fadingOut ? p.orange : p.accent;

    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final breath = 0.5 - 0.5 * math.cos(_controller.value * 2 * math.pi);
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.14 + 0.16 * breath),
                blurRadius: 22 + 16 * breath,
                spreadRadius: 1 + 4 * breath,
              ),
            ],
          ),
          child: child,
        );
      },
    );
  }
}

/// Gently pulsing moon icon for the player bottom action bar while Smart Sleep is active.
class SmartSleepAnimatedIcon extends StatefulWidget {
  final bool active;
  final bool fadingOut;
  final Color color;
  final double size;

  const SmartSleepAnimatedIcon({
    super.key,
    required this.active,
    required this.fadingOut,
    required this.color,
    this.size = 20,
  });

  @override
  State<SmartSleepAnimatedIcon> createState() => _SmartSleepAnimatedIconState();
}

class _SmartSleepAnimatedIconState extends State<SmartSleepAnimatedIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    );
    if (widget.active) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant SmartSleepAnimatedIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.active && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final iconData = widget.fadingOut
        ? Icons.volume_down_rounded
        : widget.active
        ? Icons.nights_stay_rounded
        : Icons.bedtime_outlined;
    if (!widget.active) {
      return Icon(iconData, size: widget.size, color: widget.color);
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final breath = 0.5 - 0.5 * math.cos(_controller.value * 2 * math.pi);
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            Container(
              width: widget.size + 6 + 6 * breath,
              height: widget.size + 6 + 6 * breath,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.color.withValues(alpha: 0.10 + 0.12 * breath),
              ),
            ),
            Transform.scale(
              scale: 0.96 + 0.08 * breath,
              child: Icon(iconData, size: widget.size, color: widget.color),
            ),
          ],
        );
      },
    );
  }
}
