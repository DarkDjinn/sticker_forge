import 'package:flutter/material.dart';

/// Shared studio palette for application chrome.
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

  static const AppColors light = AppColors(
    surface: Color(0xFFF5F6F3),
    surfaceRaised: Color(0xFFFFFFFF),
    ink: Color(0xFF202823),
    inkMuted: Color(0xFF606B63),
    accent: Color(0xFF246B4B),
    pop: Color(0xFFDCE9DF),
    success: Color(0xFF246B4B),
    danger: Color(0xFFB3261E),
    checkerboardA: Color(0xFFE4E7E2),
    checkerboardB: Color(0xFFF5F6F3),
  );

  static const AppColors dark = AppColors(
    // Keep the verified canvas and checkerboard values stable for artwork.
    surface: Color(0xFF17181C),
    surfaceRaised: Color(0xFF222725),
    ink: Color(0xFFE8EDE8),
    inkMuted: Color(0xFFAAB6AD),
    accent: Color(0xFF94D3AD),
    pop: Color(0xFFBCD5C2),
    success: Color(0xFF94D3AD),
    danger: Color(0xFFFFB4AB),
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
  static const double card = 12;
  static const double fab = 12;
  static const double sheet = 16;
  static const double chip = 8;

  /// Reserved for compact status badges.
  static const double pill = 999;
}

abstract final class AppSizes {
  static const double minTouchTarget = 48;
}

/// Convenience accessor used across the app.
extension AppThemeContextX on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>()!;
}

/// Shared responsive boundaries; use available layout width, not device type.
abstract final class AppLayout {
  static const double contentWidth = 1200;
  static const double formWidth = 720;
  static const double editorBreakpoint = 1000;
  static const double inspectorWidth = 340;
}
