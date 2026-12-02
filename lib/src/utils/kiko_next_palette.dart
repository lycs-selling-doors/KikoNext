// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// KikoNext original flat "Acoustic Studio" color system
/// (Obsidian Charcoal + Electric Violet in dark mode; Warm Architectural Paper + Deep Indigo in light mode).
class KikoNextPalette extends ThemeExtension<KikoNextPalette> {
  const KikoNextPalette({
    required this.bg,
    required this.bg2,
    required this.surface,
    required this.surface2,
    required this.surface3,
    required this.track,
    required this.text,
    required this.muted,
    required this.dim,
    required this.accent,
    required this.accent2,
    required this.green,
    required this.orange,
    required this.red,
    required this.line,
    required this.tabbar,
    required this.mini,
    required this.toast,
    required this.border,
  });

  final Color bg;
  final Color bg2;
  final Color surface;
  final Color surface2;
  final Color surface3;
  final Color track;
  final Color text;
  final Color muted;
  final Color dim;
  final Color accent;
  final Color accent2;
  final Color green;
  final Color orange;
  Color get amber => orange;
  final Color red;
  final Color line;
  final Color tabbar;
  final Color mini;
  final Color toast;
  final Color border;

  static const dark = KikoNextPalette(
    bg: Color(0xFF111113),
    bg2: Color(0xFF17171B),
    surface: Color(0xFF1B1B20),
    surface2: Color(0xFF23232A),
    surface3: Color(0xFF2D2D36),
    track: Color(0xFF3A3A47),
    text: Color(0xFFF4F4F6),
    muted: Color(0xFFA0A1AD),
    dim: Color(0xFF6E707D),
    accent: Color(0xFF7C6CF6),
    accent2: Color(0xFF6454E8),
    green: Color(0xFF2DD4BF),
    orange: Color(0xFFF59E0B),
    red: Color(0xFFF43F5E),
    line: Color(0x28FFFFFF),
    tabbar: Color(0xFF141418),
    mini: Color(0xFF19191F),
    toast: Color(0xFF222229),
    border: Color(0xFF2E2E38),
  );

  static const light = KikoNextPalette(
    bg: Color(0xFFF7F6F2),
    bg2: Color(0xFFEFECE6),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFF2F0EB),
    surface3: Color(0xFFE6E3DC),
    track: Color(0xFFC9C5BC),
    text: Color(0xFF18181B),
    muted: Color(0xFF5C5C66),
    dim: Color(0xFF8C8C96),
    accent: Color(0xFF5B4CE2),
    accent2: Color(0xFF4738C9),
    green: Color(0xFF0D9488),
    orange: Color(0xFFD97706),
    red: Color(0xFFE11D48),
    line: Color(0x1A18181B),
    tabbar: Color(0xFFFFFFFF),
    mini: Color(0xFFFFFFFF),
    toast: Color(0xFFFFFFFF),
    border: Color(0xFFE2DFD7),
  );

  @override
  KikoNextPalette copyWith({
    Color? bg,
    Color? bg2,
    Color? surface,
    Color? surface2,
    Color? surface3,
    Color? track,
    Color? text,
    Color? muted,
    Color? dim,
    Color? accent,
    Color? accent2,
    Color? green,
    Color? orange,
    Color? amber,
    Color? red,
    Color? line,
    Color? tabbar,
    Color? mini,
    Color? toast,
    Color? border,
  }) {
    return KikoNextPalette(
      bg: bg ?? this.bg,
      bg2: bg2 ?? this.bg2,
      surface: surface ?? this.surface,
      surface2: surface2 ?? this.surface2,
      surface3: surface3 ?? this.surface3,
      track: track ?? this.track,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      dim: dim ?? this.dim,
      accent: accent ?? this.accent,
      accent2: accent2 ?? this.accent2,
      green: green ?? this.green,
      orange: orange ?? amber ?? this.orange,
      red: red ?? this.red,
      line: line ?? this.line,
      tabbar: tabbar ?? this.tabbar,
      mini: mini ?? this.mini,
      toast: toast ?? this.toast,
      border: border ?? this.border,
    );
  }

  @override
  KikoNextPalette lerp(ThemeExtension<KikoNextPalette>? other, double t) {
    if (other is! KikoNextPalette) return this;
    return KikoNextPalette(
      bg: Color.lerp(bg, other.bg, t)!,
      bg2: Color.lerp(bg2, other.bg2, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      surface3: Color.lerp(surface3, other.surface3, t)!,
      track: Color.lerp(track, other.track, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      dim: Color.lerp(dim, other.dim, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accent2: Color.lerp(accent2, other.accent2, t)!,
      green: Color.lerp(green, other.green, t)!,
      orange: Color.lerp(orange, other.orange, t)!,
      red: Color.lerp(red, other.red, t)!,
      line: Color.lerp(line, other.line, t)!,
      tabbar: Color.lerp(tabbar, other.tabbar, t)!,
      mini: Color.lerp(mini, other.mini, t)!,
      toast: Color.lerp(toast, other.toast, t)!,
      border: Color.lerp(border, other.border, t)!,
    );
  }
}

extension KikoNextThemeContext on BuildContext {
  KikoNextPalette get kikoPalette {
    final theme = Theme.of(this);
    return theme.extension<KikoNextPalette>() ??
        (theme.brightness == Brightness.dark
            ? KikoNextPalette.dark
            : KikoNextPalette.light);
  }
}
