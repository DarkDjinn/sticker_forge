import 'package:flutter/material.dart';

/// All color roles. Registered as a ThemeExtension so widgets read it from context.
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

  static const Color _accent = Color(0xFF5B4DFF);
  static const Color _pop = Color(0xFFFF5D8F);
  static const Color _success = Color(0xFF2E9E5B);
  static const Color _danger = Color(0xFFE5484D);

  static const AppColors light = AppColors(
    surface: Color(0xFFF6F6F4),
    surfaceRaised: Color(0xFFFFFFFF),
    ink: Color(0xFF17181C),
    inkMuted: Color(0xFF6B6E76),
    accent: _accent,
    pop: _pop,
    success: _success,
    danger: _danger,
    checkerboardA: Color(0xFFECECF1),
    checkerboardB: Color(0xFFF6F6F4),
  );

  static const AppColors dark = AppColors(
    surface: Color(0xFF17181C),
    surfaceRaised: Color(0xFF212228),
    ink: Color(0xFFF2F2F5),
    inkMuted: Color(0xFF9A9DA6),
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
  static const double card = 16; // cards & sheets
  static const double fab = 24;
}

abstract final class AppSizes {
  static const double minTouchTarget = 48;
}

/// Convenience accessor used across the app.
extension AppThemeContextX on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>()!;
}
