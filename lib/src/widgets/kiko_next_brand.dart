import 'package:flutter/material.dart';
import '../utils/kiko_next_palette.dart';

/// Original KikoNext geometric emblem: folded sound ribbon mark with waveform fallback.
class KikoNextLogoMark extends StatelessWidget {
  const KikoNextLogoMark({
    super.key,
    this.size = 28,
  });

  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(
          color: p.border,
          width: 1,
        ),
      ),
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(size * 0.14),
          child: Image.asset(
            'assets/icons/app_icon_login.png',
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => CustomPaint(
              size: Size(size * 0.62, size * 0.62),
              painter: _AcousticPrismPainter(
                accent: p.accent,
                teal: p.green,
                neutral: p.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AcousticPrismPainter extends CustomPainter {
  const _AcousticPrismPainter({
    required this.accent,
    required this.teal,
    required this.neutral,
  });

  final Color accent;
  final Color teal;
  final Color neutral;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final barWidth = w * 0.20;
    final radius = Radius.circular(barWidth * 0.45);

    // Left medium bar (neutral ink)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.08, h * 0.30, barWidth, h * 0.50),
        radius,
      ),
      Paint()..color = neutral,
    );

    // Center tall bar (studio violet accent)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.40, h * 0.12, barWidth, h * 0.76),
        radius,
      ),
      Paint()..color = accent,
    );

    // Right elevated pulse bar + whisper dot (studio teal)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.72, h * 0.24, barWidth, h * 0.38),
        radius,
      ),
      Paint()..color = teal,
    );
    canvas.drawCircle(
      Offset(w * 0.82, h * 0.78),
      barWidth * 0.42,
      Paint()..color = teal,
    );
  }

  @override
  bool shouldRepaint(covariant _AcousticPrismPainter oldDelegate) =>
      oldDelegate.accent != accent ||
      oldDelegate.teal != teal ||
      oldDelegate.neutral != neutral;
}

class FlatSectionCard extends StatelessWidget {
  const FlatSectionCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.radius = 16,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? p.surface,
        borderRadius: BorderRadius.circular(radius),
        border: borderColor == null ? null : Border.all(color:borderColor!),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

class FlatBadgePill extends StatelessWidget {
  const FlatBadgePill({
    super.key,
    required this.label,
    this.color,
    this.textColor,
    this.borderColor,
    this.icon,
    this.fontSize = 11,
  });

  final String label;
  final Color? color;
  final Color? textColor;
  final Color? borderColor;
  final IconData? icon;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final fg = textColor ?? p.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color ?? p.surface2,
        borderRadius: BorderRadius.circular(6),
        border: borderColor == null ? null : Border.all(color:borderColor!),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: fontSize + 2, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: fg,
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              height: 1.15,
            ),
          ),
        ],
      ),
    );
  }
}
