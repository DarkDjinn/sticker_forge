import 'package:flutter/material.dart';

import 'tokens.dart';

ThemeData buildAppTheme(Brightness brightness) {
  final colors = brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  final isDark = brightness == Brightness.dark;
  final onAccent = isDark ? const Color(0xFF103823) : Colors.white;
  final disabledInk = colors.ink.withValues(alpha: 0.38);
  final disabledFill = colors.ink.withValues(alpha: 0.12);
  final colorScheme = ColorScheme(
    brightness: brightness,
    primary: colors.accent,
    onPrimary: onAccent,
    primaryContainer: colors.accent.withValues(alpha: 0.14),
    onPrimaryContainer: colors.accent,
    secondary: colors.pop,
    onSecondary: const Color(0xFF203D2C),
    secondaryContainer: colors.surfaceRaised,
    onSecondaryContainer: colors.ink,
    tertiary: colors.success,
    onTertiary: onAccent,
    error: colors.danger,
    onError: isDark ? const Color(0xFF601410) : Colors.white,
    surface: colors.surface,
    onSurface: colors.ink,
    onSurfaceVariant: colors.inkMuted,
    outline: colors.inkMuted.withValues(alpha: 0.35),
    outlineVariant: colors.inkMuted.withValues(alpha: 0.22),
    shadow: colors.ink.withValues(alpha: 0.10),
    scrim: colors.ink.withValues(alpha: 0.40),
    inverseSurface: colors.ink,
    onInverseSurface: colors.surface,
    inversePrimary: isDark ? AppColors.light.accent : AppColors.dark.accent,
    surfaceContainerHighest: colors.surfaceRaised,
    surfaceContainerHigh: colors.surfaceRaised,
    surfaceContainer: colors.surfaceRaised,
    surfaceContainerLow: colors.surface,
    surfaceContainerLowest: colors.surface,
    surfaceBright: colors.surfaceRaised,
    surfaceDim: colors.surface,
  );

  final textTheme = _buildTextTheme(colors);
  final dividerColor = colors.inkMuted.withValues(alpha: 0.18);
  final fieldRadius = BorderRadius.circular(AppRadii.chip);
  final inputBorder = OutlineInputBorder(
    borderRadius: fieldRadius,
    borderSide: BorderSide(color: colorScheme.outline),
  );

  final pillShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppRadii.chip),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    focusColor: colors.accent.withValues(alpha: 0.20),
    hoverColor: colors.accent.withValues(alpha: 0.08),
    disabledColor: disabledInk,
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
      centerTitle: false,
      titleTextStyle: textTheme.headlineSmall,
      iconTheme: IconThemeData(color: colors.ink),
      actionsIconTheme: IconThemeData(color: colors.ink),
    ),
    cardTheme: CardThemeData(
      color: colors.surfaceRaised,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
        side: BorderSide(color: colors.ink.withValues(alpha: 0.06)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sheet),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: colors.inkMuted.withValues(alpha: 0.4),
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadii.sheet),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: colors.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colors.accent,
      foregroundColor: onAccent,
      elevation: 0,
      highlightElevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.fab),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: colors.accent,
        foregroundColor: onAccent,
        disabledForegroundColor: disabledInk,
        disabledBackgroundColor: disabledFill,
        minimumSize: const Size(0, AppSizes.minTouchTarget),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.x5,
          vertical: AppSpacing.x3,
        ),
        shape: pillShape,
        textStyle: textTheme.labelLarge,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: colors.accent,
        foregroundColor: onAccent,
        disabledForegroundColor: disabledInk,
        disabledBackgroundColor: disabledFill,
        minimumSize: const Size(0, AppSizes.minTouchTarget),
        elevation: 0,
        shape: pillShape,
        textStyle: textTheme.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.ink,
        minimumSize: const Size(0, AppSizes.minTouchTarget),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.x5,
          vertical: AppSpacing.x3,
        ),
        side: BorderSide(color: colors.ink.withValues(alpha: 0.16), width: 1.5),
        shape: pillShape,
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
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return disabledInk;
          if (states.contains(WidgetState.selected)) return onAccent;
          return colors.ink;
        }),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return disabledFill;
          if (states.contains(WidgetState.selected)) return colors.accent;
          return colors.surfaceRaised;
        }),
        side: WidgetStatePropertyAll(
          BorderSide(color: colors.ink.withValues(alpha: 0.10)),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.chip),
          ),
        ),
        textStyle: WidgetStatePropertyAll(textTheme.labelMedium),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceRaised,
      hintStyle: textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
      labelStyle: textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
      border: inputBorder,
      enabledBorder: inputBorder,
      disabledBorder: inputBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: colors.accent, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: colors.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: colors.danger, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.x4,
        vertical: AppSpacing.x4,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colors.surfaceRaised,
      disabledColor: colors.surfaceRaised,
      selectedColor: colors.accent.withValues(alpha: 0.14),
      labelStyle: textTheme.labelMedium!,
      secondaryLabelStyle: textTheme.labelMedium!,
      side: BorderSide(color: colors.ink.withValues(alpha: 0.10)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.chip),
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.x3),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: colors.ink,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: colors.surface),
      actionTextColor: isDark ? AppColors.light.accent : AppColors.dark.accent,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return disabledInk;
        if (states.contains(WidgetState.selected)) return onAccent;
        return colors.surfaceRaised;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return disabledFill;
        if (states.contains(WidgetState.selected)) return colors.accent;
        return colors.inkMuted.withValues(alpha: 0.35);
      }),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: colors.ink,
        disabledForegroundColor: disabledInk,
        shape: RoundedRectangleBorder(borderRadius: fieldRadius),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      checkColor: WidgetStatePropertyAll(onAccent),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return disabledInk;
        return states.contains(WidgetState.selected)
            ? colors.accent
            : colors.inkMuted;
      }),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: colors.accent,
      thumbColor: colors.accent,
      inactiveTrackColor: colorScheme.outlineVariant,
      overlayColor: colors.accent.withValues(alpha: 0.16),
      valueIndicatorColor: colors.accent,
      valueIndicatorTextStyle: textTheme.labelMedium?.copyWith(color: onAccent),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: colors.accent,
      unselectedLabelColor: colors.inkMuted,
      indicatorColor: colors.accent,
      labelStyle: textTheme.labelLarge,
      unselectedLabelStyle: textTheme.labelLarge,
      dividerColor: dividerColor,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(colors.surfaceRaised),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        side: WidgetStatePropertyAll(BorderSide(color: dividerColor)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: fieldRadius),
        ),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: colors.ink, borderRadius: fieldRadius),
      textStyle: textTheme.bodySmall?.copyWith(color: colors.surface),
      padding: const EdgeInsets.all(AppSpacing.x3),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: colors.accent,
      linearTrackColor: colorScheme.outlineVariant,
      circularTrackColor: colorScheme.outlineVariant,
    ),
    dividerTheme: DividerThemeData(color: dividerColor, thickness: 1, space: 1),
    dividerColor: dividerColor,
    iconTheme: IconThemeData(color: colors.ink),
    listTileTheme: ListTileThemeData(
      iconColor: colors.ink,
      textColor: colors.ink,
      minVerticalPadding: AppSpacing.x3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.chip),
      ),
    ),
  );
}

TextTheme _buildTextTheme(AppColors colors) {
  TextStyle display({
    required double fontSize,
    required FontWeight fontWeight,
  }) => TextStyle(fontSize: fontSize, fontWeight: fontWeight, height: 1.15);

  TextStyle ui({required double fontSize, required FontWeight fontWeight}) =>
      TextStyle(fontSize: fontSize, fontWeight: fontWeight, height: 1.25);

  return TextTheme(
    displayLarge: display(fontSize: 32, fontWeight: FontWeight.w600),
    displayMedium: display(fontSize: 24, fontWeight: FontWeight.w600),
    displaySmall: display(fontSize: 20, fontWeight: FontWeight.w600),
    headlineLarge: display(fontSize: 32, fontWeight: FontWeight.w600),
    headlineMedium: display(fontSize: 24, fontWeight: FontWeight.w600),
    headlineSmall: display(fontSize: 24, fontWeight: FontWeight.w600),
    titleLarge: ui(fontSize: 18, fontWeight: FontWeight.w700),
    titleMedium: ui(fontSize: 16, fontWeight: FontWeight.w700),
    titleSmall: ui(fontSize: 14, fontWeight: FontWeight.w700),
    bodyLarge: ui(fontSize: 16, fontWeight: FontWeight.w400),
    bodyMedium: ui(fontSize: 14, fontWeight: FontWeight.w400),
    bodySmall: ui(fontSize: 12, fontWeight: FontWeight.w400),
    labelLarge: ui(fontSize: 14, fontWeight: FontWeight.w700),
    labelMedium: ui(fontSize: 12, fontWeight: FontWeight.w700),
    labelSmall: ui(fontSize: 12, fontWeight: FontWeight.w600),
  ).apply(bodyColor: colors.ink, displayColor: colors.ink);
}

/// The editor canvas is ALWAYS dark regardless of theme, so artwork colors
/// read true. Expose the dark surface for it:
Color get editorCanvasColor => AppColors.dark.surface;
