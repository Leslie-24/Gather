import 'package:flutter/material.dart';

import 'app_colors.dart';

const _family = 'Manrope';

/// Manrope is bundled as a variable font; pass the weight axis explicitly so
/// every weight renders correctly on all Android versions.
TextStyle manrope(double size, FontWeight weight, {double? height, double letterSpacing = 0, Color? color}) {
  return TextStyle(
    fontFamily: _family,
    fontSize: size,
    fontWeight: weight,
    fontVariations: [FontVariation('wght', weight.value.toDouble())],
    height: height == null ? null : height / size,
    letterSpacing: letterSpacing * size,
    color: color,
  );
}

abstract final class AppText {
  static final headlineXl = manrope(32, FontWeight.w700, height: 40, letterSpacing: -0.03, color: AppColors.charcoal);
  static final headlineLg = manrope(26, FontWeight.w700, height: 34, letterSpacing: -0.025, color: AppColors.charcoal);
  static final headlineMd = manrope(20, FontWeight.w600, height: 28, letterSpacing: -0.02, color: AppColors.charcoal);
  static final headlineSm = manrope(18, FontWeight.w600, height: 24, letterSpacing: -0.015, color: AppColors.charcoal);
  static final bodyLg = manrope(16, FontWeight.w400, height: 24, letterSpacing: -0.01, color: AppColors.charcoal);
  static final bodyMd = manrope(14, FontWeight.w400, height: 20, letterSpacing: -0.005, color: AppColors.charcoal);
  static final bodySm = manrope(13, FontWeight.w400, height: 18, color: AppColors.muted);
  static final labelLg = manrope(14, FontWeight.w600, height: 20, letterSpacing: -0.005, color: AppColors.charcoal);
  static final labelMd = manrope(12, FontWeight.w600, height: 16, letterSpacing: 0.01, color: AppColors.charcoal);
  static final labelSm = manrope(11, FontWeight.w700, height: 14, letterSpacing: 0.03, color: AppColors.muted);
  static final monoTime = manrope(
    13,
    FontWeight.w500,
    height: 16,
    letterSpacing: -0.01,
    color: AppColors.charcoal,
  ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.forest,
    primary: AppColors.forest,
    onPrimary: AppColors.white,
    primaryContainer: AppColors.lightGreen,
    onPrimaryContainer: AppColors.forest,
    secondary: AppColors.sage,
    surface: AppColors.ivory,
    onSurface: AppColors.charcoal,
    error: AppColors.coral,
  );
  final textTheme = TextTheme(
    displaySmall: AppText.headlineXl,
    headlineLarge: AppText.headlineXl,
    headlineMedium: AppText.headlineLg,
    headlineSmall: AppText.headlineMd,
    titleLarge: AppText.headlineMd,
    titleMedium: AppText.headlineSm,
    titleSmall: AppText.labelLg,
    bodyLarge: AppText.bodyLg,
    bodyMedium: AppText.bodyMd,
    bodySmall: AppText.bodySm,
    labelLarge: AppText.labelLg,
    labelMedium: AppText.labelMd,
    labelSmall: AppText.labelSm,
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(AppRadius.md),
    borderSide: const BorderSide(color: AppColors.inputBorder),
  );
  return ThemeData(
    useMaterial3: true,
    fontFamily: _family,
    colorScheme: scheme,
    textTheme: textTheme,
    scaffoldBackgroundColor: AppColors.ivory,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.ivory,
      surfaceTintColor: Colors.transparent,
      foregroundColor: AppColors.charcoal,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: AppText.headlineSm,
    ),
    cardTheme: CardThemeData(
      color: AppColors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        side: const BorderSide(color: AppColors.hairline),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      hintStyle: AppText.bodyMd.copyWith(color: AppColors.muted),
      labelStyle: AppText.bodyMd.copyWith(color: AppColors.muted),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(borderSide: const BorderSide(color: AppColors.forest, width: 1.5)),
      errorBorder: inputBorder.copyWith(borderSide: const BorderSide(color: AppColors.coral)),
      focusedErrorBorder: inputBorder.copyWith(borderSide: const BorderSide(color: AppColors.coral, width: 1.5)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.forest,
        foregroundColor: AppColors.white,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
        textStyle: AppText.labelLg,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.charcoal,
        minimumSize: const Size(48, 48),
        side: const BorderSide(color: AppColors.inputBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
        textStyle: AppText.labelLg,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AppColors.forest, textStyle: AppText.labelLg),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.white,
      selectedColor: AppColors.forest,
      labelStyle: AppText.labelMd,
      side: const BorderSide(color: AppColors.hairline),
      shape: const StadiumBorder(),
      showCheckmark: false,
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: const BorderSide(color: AppColors.muted, width: 1.5),
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.forest : AppColors.white),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.ivory,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xl)),
      titleTextStyle: AppText.headlineSm,
      contentTextStyle: AppText.bodyMd,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.charcoal,
      contentTextStyle: AppText.bodyMd.copyWith(color: AppColors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.hairline, thickness: 1, space: 1),
    tabBarTheme: TabBarThemeData(
      labelStyle: AppText.labelLg,
      unselectedLabelStyle: AppText.labelLg,
      labelColor: AppColors.forest,
      unselectedLabelColor: AppColors.muted,
      indicatorColor: AppColors.forest,
      dividerColor: AppColors.hairline,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.forest, linearTrackColor: AppColors.lightGreen),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.white : AppColors.muted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.forest : AppColors.lightGreen),
    ),
  );
}
