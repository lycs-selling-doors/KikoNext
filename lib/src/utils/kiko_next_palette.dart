import 'package:flutter/material.dart';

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
  final Color red;
  final Color line;
  final Color tabbar;
  final Color mini;
  final Color toast;
  final Color border;

  static const dark = KikoNextPalette(
    bg: Color(0xFF0B0E15),
    bg2: Color(0xFF10141F),
    surface: Color(0xFF131826),
    surface2: Color(0xFF1A2133),
    surface3: Color(0xFF232C44),
    track: Color(0xFF3A4A6E),
    text: Color(0xFFE9EEFB),
    muted: Color(0xFF9DB0D4),
    dim: Color(0xFF6C7EA3),
    accent: Color(0xFF4F8EF7),
    accent2: Color(0xFF3B6FE0),
    green: Color(0xFF3ECF9A),
    orange: Color(0xFFF0B44C),
    red: Color(0xFFEF6B7C),
    line: Color(0x22000000),
    tabbar: Color(0xFF0E131E),
    mini: Color(0xFF131826),
    toast: Color(0xFF181F30),
    border: Color(0xFF242E46),
  );

  static const light = KikoNextPalette(
    bg: Color(0xFFF2F5FB),
    bg2: Color(0xFFE9EEF8),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFEEF2FA),
    surface3: Color(0xFFDCE5F2),
    track: Color(0xFFB7C4DC),
    text: Color(0xFF17233D),
    muted: Color(0xFF5D6F96),
    dim: Color(0xFF8A97B8),
    accent: Color(0xFF2F6FE4),
    accent2: Color(0xFF4F46E5),
    green: Color(0xFF0EA371),
    orange: Color(0xFFC07E12),
    red: Color(0xFFD6455A),
    line: Color(0x1A17233D),
    tabbar: Color(0xFFFFFFFF),
    mini: Color(0xFFFFFFFF),
    toast: Color(0xFFFFFFFF),
    border: Color(0xFFD5DDED),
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
      orange: orange ?? this.orange,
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
