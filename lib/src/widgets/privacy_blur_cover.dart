import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/settings_provider.dart';
import '../utils/age_rating.dart';

class PrivacyBlurCover extends ConsumerStatefulWidget {
  const PrivacyBlurCover({
    super.key,
    required this.child,
    this.borderRadius,
    this.sigma = 27,
    this.enabled = true,
    this.ageRating,
    this.allowTapReveal = false,
    this.compactBadge = false,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final double sigma;
  final bool enabled;
  final String? ageRating;
  final bool allowTapReveal;
  final bool compactBadge;

  @override
  ConsumerState<PrivacyBlurCover> createState() => _PrivacyBlurCoverState();
}

class _PrivacyBlurCoverState extends ConsumerState<PrivacyBlurCover> {
  bool _temporarilyRevealed = false;

  @override
  void didUpdateWidget(covariant PrivacyBlurCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ageRating != widget.ageRating ||
        oldWidget.enabled != widget.enabled ||
        oldWidget.allowTapReveal != widget.allowTapReveal) {
      _temporarilyRevealed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(privacyModeSettingsProvider, (previous, next) {
      if (!_temporarilyRevealed || previous == null) return;
      if (previous.nsfwShieldMode != next.nsfwShieldMode ||
          (previous.enabled && previous.blurCoverInApp) !=
              (next.enabled && next.blurCoverInApp)) {
        setState(() => _temporarilyRevealed = false);
      }
    });
    final settings = ref.watch(privacyModeSettingsProvider);
    final blurByPrivacy = settings.enabled && settings.blurCoverInApp;
    final blurByNsfw = settings.nsfwShieldMode.shouldBlur(widget.ageRating);
    final shielded = widget.enabled && (blurByPrivacy || blurByNsfw);
    final shouldBlur = shielded && !_temporarilyRevealed;

    if (!shielded) return widget.child;

    final cover = Stack(
      fit: StackFit.passthrough,
      children: [
        ImageFiltered(
          enabled: shouldBlur,
          imageFilter: ui.ImageFilter.blur(
            sigmaX: widget.sigma,
            sigmaY: widget.sigma,
          ),
          child: widget.child,
        ),
        if (shouldBlur) ...[
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.24)),
            ),
          ),
          if (blurByNsfw)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _buildBadge(),
                    ),
                  ),
                ),
              ),
            ),
        ] else if (widget.allowTapReveal)
          Positioned(
            top: 5,
            right: 5,
            child: IgnorePointer(
              child: _pill(
                const Icon(Icons.visibility_off, size: 14, color: Colors.white),
              ),
            ),
          ),
      ],
    );

    final clipped = widget.borderRadius == null
        ? ClipRect(child: cover)
        : ClipRRect(borderRadius: widget.borderRadius!, child: cover);
    if (!widget.allowTapReveal) return clipped;
    return Semantics(
      button: true,
      label: shouldBlur ? '点击预览' : '隐藏封面',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () =>
            setState(() => _temporarilyRevealed = !_temporarilyRevealed),
        child: clipped,
      ),
    );
  }

  Widget _buildBadge() {
    const icon = Icon(
      Icons.visibility_off_outlined,
      size: 15,
      color: Colors.white,
    );
    if (widget.compactBadge) return _pill(icon);
    final label = switch (AgeRatingFormatter.level(widget.ageRating)) {
      AgeRatingLevel.r18 => 'R18',
      AgeRatingLevel.r15 => 'R15',
      _ => 'NSFW',
    };
    return _pill(
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 5),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (widget.allowTapReveal)
                const Text(
                  '点击预览',
                  style: TextStyle(color: Colors.white70, fontSize: 10),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _pill(Widget child) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xCC111113),
        border: Border.all(color: Colors.white24),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: child,
      ),
    );
  }
}
