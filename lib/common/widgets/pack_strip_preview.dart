import 'package:flutter/material.dart';

const packStripPreview = Key('packStripPreview');

const _lightStripBackground = Color(0xFFF0F0F0);
const _darkStripBackground = Color(0xFF1F2C34);

/// Horizontal WhatsApp-like sticker-picker strip: optional tray, then tiles.
///
/// Does not load files — [tray] and [tiles] are already-built widgets.
class PackStripPreview extends StatelessWidget {
  const PackStripPreview({super.key, this.tray, required this.tiles});

  final Widget? tray;
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background = isDark ? _darkStripBackground : _lightStripBackground;

    return Container(
      key: packStripPreview,
      height: 80,
      color: background,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        children: [?tray, ...tiles],
      ),
    );
  }
}
