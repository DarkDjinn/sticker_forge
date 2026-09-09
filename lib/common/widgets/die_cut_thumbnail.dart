import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';
import 'checkerboard.dart';

/// A sticker thumbnail as it appears on the "sticker sheet": checkerboard
/// backing, rounded card, hairline edge, and a tiny stable rotation seeded
/// from [seedId] (-3.5 to +3.5 degrees), so grids read as a physical
/// sticker sheet.
///
/// NOTE: the white die-cut stroke itself is baked into the sticker WebP by
/// the editor (Milestone 5) — this widget does not fake a stroke.
class DieCutThumbnail extends StatelessWidget {
  const DieCutThumbnail({super.key, required this.seedId, required this.child});

  final String seedId;
  final Widget child;

  /// Deterministic rotation in degrees, in the range [-3.5, 3.5], derived
  /// from [seedId].hashCode so the same id always yields the same angle.
  static double _rotationDegreesFor(String seedId) {
    final bucket = seedId.hashCode.abs() % 701; // 0..700 inclusive
    return bucket / 100 - 3.5;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final degrees = _rotationDegreesFor(seedId);
    final radians = degrees * math.pi / 180;
    final radius = BorderRadius.circular(AppRadii.card);
    final hairline = colors.ink.withValues(alpha: 0.08);

    return Transform.rotate(
      angle: radians,
      child: Container(
        decoration: BoxDecoration(
          color: colors.surfaceRaised,
          borderRadius: radius,
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: hairline, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: Checkerboard(child: child),
      ),
    );
  }
}
