import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'tokens.dart';

ThemeData buildAppTheme(Brightness brightness) {
  final colors =
      brightness == Brightness.dark ? AppColors.dark : AppColors.light;

  final colorScheme = ColorScheme(
    brightness: brightness,
    primary: colors.accent,
    onPrimary: Colors.white,
    primaryContainer: colors.accent.withValues(alpha: 0.12),
    onPrimaryContainer: colors.accent,
    secondary: colors.accent,
    onSecondary: Colors.white,
    secondaryContainer: colors.surfaceRaised,
    onSecondaryContainer: colors.ink,
    tertiary: colors.success,
    onTertiary: Colors.white,
    error: colors.danger,
    onError: Colors.white,
    surface: colors.surface,
    onSurface: colors.ink,
    onSurfaceVariant: colors.inkMuted,
    outline: colors.inkMuted,
    outlineVariant: colors.inkMuted.withValues(alpha: 0.4),
    shadow: colors.ink.withValues(alpha: 0.12),
    scrim: colors.ink.withValues(alpha: 0.32),
    inverseSurface: colors.ink,
    onInverseSurface: colors.surface,
    inversePrimary: colors.accent,
    surfaceContainerHighest: colors.surfaceRaised,
    surfaceContainerHigh: colors.surfaceRaised,
    surfaceContainer: colors.surfaceRaised,
    surfaceContainerLow: colors.surface,
    surfaceContainerLowest: colors.surface,
    surfaceBright: colors.surfaceRaised,
    surfaceDim: colors.surface,
  );

  final textTheme = _buildTextTheme(colors);
  final dividerColor = colors.inkMuted.withValues(alpha: 0.24);
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(AppRadii.card),
    borderSide: BorderSide(color: colors.inkMuted.withValues(alpha: 0.5)),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: colors.surface,
    textTheme: textTheme,
    extensions: [colors],
    appBarTheme: AppBarTheme(
      backgroundColor: colors.surface,
      foregroundColor: colors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: textTheme.titleLarge,
      iconTheme: IconThemeData(color: colors.ink),
      actionsIconTheme: IconThemeData(color: colors.ink),
    ),
    cardTheme: CardThemeData(
      color: colors.surfaceRaised,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadii.card),
        ),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colors.accent,
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.fab),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: colors.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, AppSizes.minTouchTarget),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
        ),
        textStyle: textTheme.labelLarge,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: colors.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, AppSizes.minTouchTarget),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
        ),
        textStyle: textTheme.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: colors.accent,
        minimumSize: const Size(0, AppSizes.minTouchTarget),
        textStyle: textTheme.labelLarge,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceRaised,
      hintStyle: textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
      labelStyle: textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: colors.accent, width: 2),
      ),
      errorBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: colors.danger),
      ),
      focusedErrorBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: colors.danger, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.x4,
        vertical: AppSpacing.x3,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colors.surfaceRaised,
      disabledColor: colors.surfaceRaised,
      selectedColor: colors.accent.withValues(alpha: 0.12),
      labelStyle: textTheme.labelMedium!,
      secondaryLabelStyle: textTheme.labelMedium!,
      side: BorderSide(color: colors.inkMuted.withValues(alpha: 0.4)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: colors.surfaceRaised,
      contentTextStyle: textTheme.bodyMedium,
      actionTextColor: colors.accent,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: dividerColor,
      thickness: 1,
      space: 1,
    ),
    dividerColor: dividerColor,
    iconTheme: IconThemeData(color: colors.ink),
    listTileTheme: ListTileThemeData(
      iconColor: colors.inkMuted,
      textColor: colors.ink,
      minVerticalPadding: AppSpacing.x2,
    ),
  );
}

TextTheme _buildTextTheme(AppColors colors) {
  TextStyle bricolage({
    required double fontSize,
    required FontWeight fontWeight,
  }) =>
      GoogleFonts.bricolageGrotesque(
        fontSize: fontSize,
        fontWeight: fontWeight,
      );

  TextStyle schibsted({
    required double fontSize,
    required FontWeight fontWeight,
  }) =>
      GoogleFonts.schibstedGrotesk(
        fontSize: fontSize,
        fontWeight: fontWeight,
      );

  return TextTheme(
    displayLarge: bricolage(fontSize: 28, fontWeight: FontWeight.w600),
    displayMedium: bricolage(fontSize: 22, fontWeight: FontWeight.w600),
    displaySmall: schibsted(fontSize: 17, fontWeight: FontWeight.w400),
    headlineLarge: bricolage(fontSize: 28, fontWeight: FontWeight.w600),
    headlineMedium: bricolage(fontSize: 22, fontWeight: FontWeight.w600),
    headlineSmall: schibsted(fontSize: 17, fontWeight: FontWeight.w600),
    titleLarge: schibsted(fontSize: 17, fontWeight: FontWeight.w600),
    titleMedium: schibsted(fontSize: 17, fontWeight: FontWeight.w600),
    titleSmall: schibsted(fontSize: 15, fontWeight: FontWeight.w600),
    bodyLarge: schibsted(fontSize: 17, fontWeight: FontWeight.w400),
    bodyMedium: schibsted(fontSize: 15, fontWeight: FontWeight.w400),
    bodySmall: schibsted(fontSize: 13, fontWeight: FontWeight.w400),
    labelLarge: schibsted(fontSize: 15, fontWeight: FontWeight.w600),
    labelMedium: schibsted(fontSize: 13, fontWeight: FontWeight.w600),
    labelSmall: schibsted(fontSize: 13, fontWeight: FontWeight.w400),
  ).apply(
    bodyColor: colors.ink,
    displayColor: colors.ink,
  );
}

/// The editor canvas is ALWAYS dark regardless of theme, so artwork colors
/// read true. Expose the dark surface for it:
Color get editorCanvasColor => AppColors.dark.surface;
