import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';
import 'checkerboard.dart';

/// A level, neutral thumbnail that preserves the original sticker artwork.
class DieCutThumbnail extends StatelessWidget {
  const DieCutThumbnail({super.key, required this.seedId, required this.child});

  final String seedId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = BorderRadius.circular(AppRadii.card);
    final hairline = colors.ink.withValues(alpha: 0.08);

    return Container(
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
    );
  }
}
