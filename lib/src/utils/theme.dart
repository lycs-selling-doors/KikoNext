import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../providers/theme_provider.dart';
import 'kiko_next_palette.dart';

export 'kiko_next_palette.dart';

class AppTheme {
  // iOS 使用 Cupertino 转场以支持侧滑返回
  static const _pageTransitionsTheme = PageTransitionsTheme();

  /// Apple 平台对应语言的原生 CJK 字体。
  ///
  /// 显式给出有限 fallback 可避免信息流滚动时反复搜索系统字体；把当前
  /// 语言的字体放在首位，则不会再把中文界面优先渲染成日文字形。
  @visibleForTesting
  static List<String> iosFontFamilyFallback(Locale locale) {
    if (locale.languageCode == 'zh') {
      final isTraditional =
          locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK' ||
          locale.countryCode == 'MO';
      return isTraditional
          ? const ['PingFang TC', 'PingFang HK', 'Hiragino Sans']
          : const ['PingFang SC', 'PingFang TC', 'Hiragino Sans'];
    }

    return const ['Hiragino Sans', 'PingFang SC', 'PingFang TC'];
  }

  static List<String>? _platformFontFamilyFallback(Locale locale) =>
      Platform.isIOS ? iosFontFamilyFallback(locale) : null;

  // 平台字体配置
  static TextTheme? _getTextTheme() {
    if (Platform.isWindows) {
      // 使用 Microsoft YaHei 作为主字体，确保中文显示一致
      const fontFamily = 'Microsoft YaHei';
      return const TextTheme(
        displayLarge: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
        ),
        displayMedium: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
        ),
        displaySmall: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
        ),
        headlineLarge: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
        ),
        headlineMedium: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
        ),
        headlineSmall: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
        ),
        titleLarge: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w500,
        ),
        titleMedium: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w500,
        ),
        titleSmall: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w500,
        ),
        bodyLarge: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
        ),
        bodyMedium: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
        ),
        bodySmall: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
        ),
        labelLarge: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w500,
        ),
        labelMedium: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w500,
        ),
        labelSmall: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w500,
        ),
      );
    }
    if (Platform.isLinux) {
      // Linux 上 Flutter 默认使用 Roboto，不含 CJK 字符
      // 通过 fontFamilyFallback 回退到系统 CJK 字体
      const fallback = [
        'Noto Sans CJK SC',
        'Noto Sans CJK TC',
        'Noto Sans CJK JP',
        'Source Han Sans SC',
        'WenQuanYi Micro Hei',
        'Droid Sans Fallback',
      ];
      return const TextTheme(
        displayLarge: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w400,
        ),
        displayMedium: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w400,
        ),
        displaySmall: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w400,
        ),
        headlineLarge: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w400,
        ),
        headlineMedium: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w400,
        ),
        headlineSmall: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w400,
        ),
        titleLarge: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w500,
        ),
        titleMedium: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w500,
        ),
        titleSmall: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w500,
        ),
        bodyLarge: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w400,
        ),
        bodyMedium: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w400,
        ),
        bodySmall: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w400,
        ),
        labelLarge: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w500,
        ),
        labelMedium: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w500,
        ),
        labelSmall: TextStyle(
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w500,
        ),
      );
    }
    return null;
  }

  static ThemeData lightTheme(
    ColorScheme? lightDynamic, [
    ColorSchemeType? themeType,
    Locale? locale,
  ]) {
    final resolvedType = themeType ?? ColorSchemeType.oceanBlue;
    const palette = KikoNextPalette.light;
    final ColorScheme colorScheme;
    if (lightDynamic != null) {
      colorScheme = lightDynamic;
    } else {
      colorScheme = _getColorScheme(resolvedType, false);
    }

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: resolvedType == ColorSchemeType.oceanBlue
          ? palette.bg
          : colorScheme.surface,
      textTheme: _getTextTheme(),
      fontFamilyFallback: _platformFontFamilyFallback(
        locale ?? WidgetsBinding.instance.platformDispatcher.locale,
      ),
      pageTransitionsTheme: _pageTransitionsTheme,
      splashFactory: NoSplash.splashFactory,
      highlightColor: colorScheme.primary.withValues(alpha: 0.10),
      hoverColor: colorScheme.primary.withValues(alpha: 0.04),
      dividerColor: palette.border,
      extensions: const [KikoNextPalette.light],
      dividerTheme: DividerThemeData(
        color: palette.line,
        space: 1,
        thickness: 0.6,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: palette.surface3,
        linearMinHeight: 3,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          iconSize: 22,
          minimumSize: const Size.square(44),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          minimumSize: const Size(48, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: palette.border),
          minimumSize: const Size(48, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: palette.surface2,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: palette.muted,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      tabBarTheme: TabBarThemeData(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.label,
        labelColor: colorScheme.primary,
        unselectedLabelColor: palette.muted,
        labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        unselectedLabelStyle: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        titleSpacing: 16,
        titleTextStyle: TextStyle(
          fontSize: 20,
          color: palette.text,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: resolvedType == ColorSchemeType.oceanBlue
            ? palette.bg
            : colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        color: resolvedType == ColorSchemeType.oceanBlue
            ? palette.surface
            : colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(18)),
          side: BorderSide.none,
        ),
      ),
      dialogTheme: DialogThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(16)),
          side: BorderSide(color: palette.border, width: 1),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        elevation: 0,
        backgroundColor: palette.tabbar,
        surfaceTintColor: Colors.transparent,
        indicatorColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? colorScheme.primary : palette.dim,
          );
        }),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: palette.surface,
        dragHandleColor: palette.dim.withValues(alpha: 0.45),
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: Colors.black.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: palette.border, width: 1),
        ),
        textStyle: TextStyle(
          color: palette.text,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      listTileTheme: ListTileThemeData(
        minLeadingWidth: 22,
        horizontalTitleGap: 14,
        minVerticalPadding: 9,
        iconColor: palette.muted,
        titleTextStyle: TextStyle(
          color: palette.text,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
        subtitleTextStyle: TextStyle(
          color: palette.muted,
          fontSize: 13,
          height: 1.4,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  static ThemeData darkTheme(
    ColorScheme? darkDynamic, [
    ColorSchemeType? themeType,
    Locale? locale,
  ]) {
    final resolvedType = themeType ?? ColorSchemeType.oceanBlue;
    const palette = KikoNextPalette.dark;
    final ColorScheme colorScheme;
    if (darkDynamic != null) {
      colorScheme = darkDynamic;
    } else {
      colorScheme = _getColorScheme(resolvedType, true);
    }

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: resolvedType == ColorSchemeType.oceanBlue
          ? palette.bg
          : colorScheme.surface,
      textTheme: _getTextTheme(),
      fontFamilyFallback: _platformFontFamilyFallback(
        locale ?? WidgetsBinding.instance.platformDispatcher.locale,
      ),
      pageTransitionsTheme: _pageTransitionsTheme,
      splashFactory: NoSplash.splashFactory,
      highlightColor: colorScheme.primary.withValues(alpha: 0.10),
      hoverColor: colorScheme.primary.withValues(alpha: 0.04),
      dividerColor: palette.border,
      extensions: const [KikoNextPalette.dark],
      dividerTheme: DividerThemeData(
        color: palette.line,
        space: 1,
        thickness: 0.6,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: palette.surface3,
        linearMinHeight: 3,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          iconSize: 22,
          minimumSize: const Size.square(44),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          minimumSize: const Size(48, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: palette.border),
          minimumSize: const Size(48, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: palette.surface2,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: palette.muted,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      tabBarTheme: TabBarThemeData(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.label,
        labelColor: colorScheme.primary,
        unselectedLabelColor: palette.muted,
        labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        unselectedLabelStyle: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        titleSpacing: 16,
        titleTextStyle: TextStyle(
          fontSize: 20,
          color: palette.text,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: resolvedType == ColorSchemeType.oceanBlue
            ? palette.bg
            : colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        color: resolvedType == ColorSchemeType.oceanBlue
            ? palette.surface
            : colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(18)),
          side: BorderSide.none,
        ),
      ),
      dialogTheme: DialogThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(16)),
          side: BorderSide(color: palette.border, width: 1),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        elevation: 0,
        backgroundColor: palette.tabbar,
        surfaceTintColor: Colors.transparent,
        indicatorColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? colorScheme.primary : palette.dim,
          );
        }),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: palette.surface,
        dragHandleColor: palette.dim.withValues(alpha: 0.45),
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: Colors.black.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: palette.border, width: 1),
        ),
        textStyle: TextStyle(
          color: palette.text,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      listTileTheme: ListTileThemeData(
        minLeadingWidth: 22,
        horizontalTitleGap: 14,
        minVerticalPadding: 9,
        iconColor: palette.muted,
        titleTextStyle: TextStyle(
          color: palette.text,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
        subtitleTextStyle: TextStyle(
          color: palette.muted,
          fontSize: 13,
          height: 1.4,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  // 根据主题类型获取对应的颜色方案
  static ColorScheme getColorScheme(ColorSchemeType type, bool isDark) {
    switch (type) {
      case ColorSchemeType.oceanBlue:
        return isDark ? _oceanBlueDark : _oceanBlueLight;
      case ColorSchemeType.forestGreen:
        return isDark ? _forestGreenDark : _forestGreenLight;
      case ColorSchemeType.sunsetOrange:
        return isDark ? _sunsetOrangeDark : _sunsetOrangeLight;
      case ColorSchemeType.lavenderPurple:
        return isDark ? _lavenderPurpleDark : _lavenderPurpleLight;
      case ColorSchemeType.sakuraPink:
        return isDark ? _sakuraPinkDark : _sakuraPinkLight;
      case ColorSchemeType.dynamic:
        return isDark ? _oceanBlueDark : _oceanBlueLight; // 动态主题的后备方案
    }
  }

  // 根据主题类型获取对应的颜色方案
  static ColorScheme _getColorScheme(ColorSchemeType type, bool isDark) {
    return getColorScheme(type, isDark);
  }

  // ========== KikoNext Original Flat Studio Theme ==========
  static const _oceanBlueLight = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF5B4CE2),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFEBE8FC),
    onPrimaryContainer: Color(0xFF18181B),
    secondary: Color(0xFF4738C9),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFF2F0EB),
    onSecondaryContainer: Color(0xFF18181B),
    tertiary: Color(0xFF0D9488),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFD6F3EE),
    onTertiaryContainer: Color(0xFF083834),
    error: Color(0xFFE11D48),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFDE4EA),
    onErrorContainer: Color(0xFF5A0B1E),
    surface: Color(0xFFFFFFFF),
    onSurface: Color(0xFF18181B),
    onSurfaceVariant: Color(0xFF5C5C66),
    surfaceContainerLowest: Color(0xFFF7F6F2),
    surfaceContainerLow: Color(0xFFFFFFFF),
    surfaceContainer: Color(0xFFF2F0EB),
    surfaceContainerHigh: Color(0xFFE6E3DC),
    surfaceContainerHighest: Color(0xFFE6E3DC),
    outline: Color(0xFF8C8C96),
    outlineVariant: Color(0xFFE2DFD7),
  );

  static const _oceanBlueDark = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFF7C6CF6),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFF28244A),
    onPrimaryContainer: Color(0xFFF4F4F6),
    secondary: Color(0xFF6454E8),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFF23232A),
    onSecondaryContainer: Color(0xFFA0A1AD),
    tertiary: Color(0xFF2DD4BF),
    onTertiary: Color(0xFF062622),
    tertiaryContainer: Color(0xFF13332F),
    onTertiaryContainer: Color(0xFF2DD4BF),
    error: Color(0xFFF43F5E),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFF3E1823),
    onErrorContainer: Color(0xFFF43F5E),
    surface: Color(0xFF1B1B20),
    onSurface: Color(0xFFF4F4F6),
    onSurfaceVariant: Color(0xFFA0A1AD),
    surfaceContainerLowest: Color(0xFF111113),
    surfaceContainerLow: Color(0xFF1B1B20),
    surfaceContainer: Color(0xFF23232A),
    surfaceContainerHigh: Color(0xFF2D2D36),
    surfaceContainerHighest: Color(0xFF2D2D36),
    outline: Color(0xFF6E707D),
    outlineVariant: Color(0xFF2E2E38),
  );

  // ========== 森林绿主题 ==========
  static const _forestGreenLight = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF3A6F41),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFBBF6BD),
    onPrimaryContainer: Color(0xFF00210A),
    secondary: Color(0xFF52634F),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFD5E8CF),
    onSecondaryContainer: Color(0xFF101F10),
    tertiary: Color(0xFF38656A),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFBCEBF0),
    onTertiaryContainer: Color(0xFF002023),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFFFFBFF),
    onSurface: Color(0xFF1A1C19),
    onSurfaceVariant: Color(0xFF424940),
  );

  static const _forestGreenDark = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFA0D9A3),
    onPrimary: Color(0xFF0A3917),
    primaryContainer: Color(0xFF22522A),
    onPrimaryContainer: Color(0xFFBBF6BD),
    secondary: Color(0xFFB9CCB4),
    onSecondary: Color(0xFF243423),
    secondaryContainer: Color(0xFF3A4B38),
    onSecondaryContainer: Color(0xFFD5E8CF),
    tertiary: Color(0xFFA0CFD4),
    onTertiary: Color(0xFF00363B),
    tertiaryContainer: Color(0xFF1F4D52),
    onTertiaryContainer: Color(0xFFBCEBF0),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFB4AB),
    surface: Color(0xFF1A1C19),
    onSurface: Color(0xFFE1E3DF),
    onSurfaceVariant: Color(0xFFC1C9BF),
  );

  // ========== 日落橙主题 ==========
  static const _sunsetOrangeLight = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF904D00),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFFFDCC2),
    onPrimaryContainer: Color(0xFF2E1500),
    secondary: Color(0xFF735A48),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFFFDCC2),
    onSecondaryContainer: Color(0xFF2A150A),
    tertiary: Color(0xFF5D5F2E),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFE2E4A6),
    onTertiaryContainer: Color(0xFF1A1C00),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFFFFBFF),
    onSurface: Color(0xFF201B16),
    onSurfaceVariant: Color(0xFF50453A),
  );

  static const _sunsetOrangeDark = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFFFB871),
    onPrimary: Color(0xFF4D2700),
    primaryContainer: Color(0xFF6E3900),
    onPrimaryContainer: Color(0xFFFFDCC2),
    secondary: Color(0xFFE3C1A8),
    onSecondary: Color(0xFF42291C),
    secondaryContainer: Color(0xFF5A3F31),
    onSecondaryContainer: Color(0xFFFFDCC2),
    tertiary: Color(0xFFC6C88C),
    onTertiary: Color(0xFF2F3104),
    tertiaryContainer: Color(0xFF454819),
    onTertiaryContainer: Color(0xFFE2E4A6),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFB4AB),
    surface: Color(0xFF18130E),
    onSurface: Color(0xFFEDE0D8),
    onSurfaceVariant: Color(0xFFD3C4B8),
  );

  // ========== 薰衣草紫主题 ==========
  static const _lavenderPurpleLight = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF6750A4),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFE9DDFF),
    onPrimaryContainer: Color(0xFF22005D),
    secondary: Color(0xFF625B71),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFE8DEF8),
    onSecondaryContainer: Color(0xFF1E192B),
    tertiary: Color(0xFF7E5260),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFFFD9E3),
    onTertiaryContainer: Color(0xFF31101D),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFFFFBFF),
    onSurface: Color(0xFF1C1B1E),
    onSurfaceVariant: Color(0xFF49454E),
  );

  static const _lavenderPurpleDark = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFCFBCFF),
    onPrimary: Color(0xFF381E72),
    primaryContainer: Color(0xFF4F378A),
    onPrimaryContainer: Color(0xFFE9DDFF),
    secondary: Color(0xFFCCC2DC),
    onSecondary: Color(0xFF332D41),
    secondaryContainer: Color(0xFF4A4458),
    onSecondaryContainer: Color(0xFFE8DEF8),
    tertiary: Color(0xFFEFB8C8),
    onTertiary: Color(0xFF4A2532),
    tertiaryContainer: Color(0xFF633B48),
    onTertiaryContainer: Color(0xFFFFD9E3),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFB4AB),
    surface: Color(0xFF141218),
    onSurface: Color(0xFFE6E1E6),
    onSurfaceVariant: Color(0xFFCAC4CF),
  );

  // ========== 樱花粉主题 ==========
  static const _sakuraPinkLight = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFFB4276E),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFFFD8E8),
    onPrimaryContainer: Color(0xFF3E0025),
    secondary: Color(0xFF73565E),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFFFD8E1),
    onSecondaryContainer: Color(0xFF2A151C),
    tertiary: Color(0xFF7C5635),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFFFDCC1),
    onTertiaryContainer: Color(0xFF2E1500),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFFFFBFF),
    onSurface: Color(0xFF201A1B),
    onSurfaceVariant: Color(0xFF514347),
  );

  static const _sakuraPinkDark = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFFFB0CB),
    onPrimary: Color(0xFF64003E),
    primaryContainer: Color(0xFF8E0056),
    onPrimaryContainer: Color(0xFFFFD8E8),
    secondary: Color(0xFFE3BDC6),
    onSecondary: Color(0xFF422930),
    secondaryContainer: Color(0xFF5A3F47),
    onSecondaryContainer: Color(0xFFFFD8E1),
    tertiary: Color(0xFFEDBD94),
    onTertiary: Color(0xFF48290C),
    tertiaryContainer: Color(0xFF623F20),
    onTertiaryContainer: Color(0xFFFFDCC1),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFB4AB),
    surface: Color(0xFF1A1A1A),
    onSurface: Color(0xFFEBE0E1),
    onSurfaceVariant: Color(0xFFD5C2C6),
  );
}
