import 'package:flutter/material.dart';
import '../utils/kiko_next_palette.dart';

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
        color: p.accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(
          color: p.accent.withValues(alpha: 0.45),
          width: 1,
        ),
      ),
      child: Center(
        child: CustomPaint(
          size: Size(size * 0.56, size * 0.56),
          painter: _KikoMarkPainter(
            primary: p.accent,
            secondary: p.green,
          ),
        ),
      ),
    );
  }
}

class _KikoMarkPainter extends CustomPainter {
  const _KikoMarkPainter({
    required this.primary,
    required this.secondary,
  });

  final Color primary;
  final Color secondary;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stemPaint = Paint()
      ..color = primary
      ..strokeWidth = w * 0.22
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final armPaint = Paint()
      ..color = secondary
      ..strokeWidth = w * 0.20
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    canvas.drawLine(
      Offset(w * 0.22, h * 0.14),
      Offset(w * 0.22, h * 0.86),
      stemPaint,
    );
    canvas.drawLine(
      Offset(w * 0.78, h * 0.18),
      Offset(w * 0.30, h * 0.50),
      armPaint,
    );
    canvas.drawLine(
      Offset(w * 0.30, h * 0.50),
      Offset(w * 0.80, h * 0.84),
      stemPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _KikoMarkPainter oldDelegate) =>
      oldDelegate.primary != primary || oldDelegate.secondary != secondary;
}

class FlatSectionCard extends StatelessWidget {
  const FlatSectionCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.radius = 14,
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
        border: Border.all(
          color: borderColor ?? p.border,
          width: 1,
        ),
      ),
      child: child,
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
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
  });

  final String label;
  final Color? color;
  final Color? textColor;
  final Color? borderColor;
  final IconData? icon;
  final double fontSize;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final fg = textColor ?? p.muted;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? p.surface2,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: borderColor ?? p.border,
          width: 1,
        ),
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
