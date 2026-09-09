import 'package:flutter/material.dart';

/// Die-cut studio tokens. Same role names as before — only values changed.
/// Registered as a ThemeExtension so widgets read it from context.
class AppColors extends ThemeExtension<AppColors> {
  final Color surface;
  final Color surfaceRaised;
  final Color ink;
  final Color inkMuted;
  final Color accent;
  final Color pop;
  final Color success;
  final Color danger;
  final Color checkerboardA;
  final Color checkerboardB;

  const AppColors({
    required this.surface,
    required this.surfaceRaised,
    required this.ink,
    required this.inkMuted,
    required this.accent,
    required this.pop,
    required this.success,
    required this.danger,
    required this.checkerboardA,
    required this.checkerboardB,
  });

  /// Hot sticker pink — primary actions, selected tools.
  static const Color _accent = Color(0xFFFF2E63);

  /// Acid lime — badges, FAB energy, highlights.
  static const Color _pop = Color(0xFFB8F000);

  static const Color _success = Color(0xFF1F9D55);
  static const Color _danger = Color(0xFFE5484D);

  static const AppColors light = AppColors(
    surface: Color(0xFFF4EFE6),
    surfaceRaised: Color(0xFFFFFCF7),
    ink: Color(0xFF1A1410),
    inkMuted: Color(0xFF6F655C),
    accent: _accent,
    pop: _pop,
    success: _success,
    danger: _danger,
    checkerboardA: Color(0xFFE8E0D4),
    checkerboardB: Color(0xFFF4EFE6),
  );

  static const AppColors dark = AppColors(
    // Canvas + checkerboard stay on the verified darkroom values so
    // artwork color tests and true-color editing do not drift.
    surface: Color(0xFF17181C),
    surfaceRaised: Color(0xFF1C1916),
    ink: Color(0xFFF6F0E8),
    inkMuted: Color(0xFFA39A90),
    accent: _accent,
    pop: _pop,
    success: _success,
    danger: _danger,
    checkerboardA: Color(0xFF26272C),
    checkerboardB: Color(0xFF1C1D21),
  );

  @override
  AppColors copyWith({
    Color? surface,
    Color? surfaceRaised,
    Color? ink,
    Color? inkMuted,
    Color? accent,
    Color? pop,
    Color? success,
    Color? danger,
    Color? checkerboardA,
    Color? checkerboardB,
  }) {
    return AppColors(
      surface: surface ?? this.surface,
      surfaceRaised: surfaceRaised ?? this.surfaceRaised,
      ink: ink ?? this.ink,
      inkMuted: inkMuted ?? this.inkMuted,
      accent: accent ?? this.accent,
      pop: pop ?? this.pop,
      success: success ?? this.success,
      danger: danger ?? this.danger,
      checkerboardA: checkerboardA ?? this.checkerboardA,
      checkerboardB: checkerboardB ?? this.checkerboardB,
    );
  }

  @override
  AppColors lerp(covariant ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) {
      return this;
    }
    return AppColors(
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      pop: Color.lerp(pop, other.pop, t)!,
      success: Color.lerp(success, other.success, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      checkerboardA: Color.lerp(checkerboardA, other.checkerboardA, t)!,
      checkerboardB: Color.lerp(checkerboardB, other.checkerboardB, t)!,
    );
  }
}

/// 4-pt spacing grid. Use these, never raw numbers.
abstract final class AppSpacing {
  static const double x1 = 4,
      x2 = 8,
      x3 = 12,
      x4 = 16,
      x5 = 20,
      x6 = 24,
      x8 = 32,
      x10 = 40,
      x12 = 48;
}

abstract final class AppRadii {
  static const double card = 20;
  static const double fab = 28;
  static const double sheet = 28;
  static const double chip = 14;

  /// Stadium / pill — primary buttons.
  static const double pill = 999;
}

abstract final class AppSizes {
  static const double minTouchTarget = 48;
}

/// Convenience accessor used across the app.
extension AppThemeContextX on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>()!;
}
