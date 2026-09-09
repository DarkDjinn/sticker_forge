import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';

const packStripPreview = Key('packStripPreview');

const double _stripHeight = 80;
const double _hairlineWidth = 1;
const double _inkHairlineAlpha = 0.10;

/// Horizontal WhatsApp-like sticker-picker strip: optional tray, then tiles.
///
/// Does not load files — [tray] and [tiles] are already-built widgets.
class PackStripPreview extends StatelessWidget {
  const PackStripPreview({super.key, this.tray, required this.tiles});

  final Widget? tray;
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hairline = BorderSide(
      color: colors.ink.withValues(alpha: _inkHairlineAlpha),
      width: _hairlineWidth,
    );

    return Container(
      key: packStripPreview,
      height: _stripHeight,
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        border: Border(top: hairline, bottom: hairline),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.x2,
          vertical: AppSpacing.x2,
        ),
        children: [?tray, ...tiles],
      ),
    );
  }
}
