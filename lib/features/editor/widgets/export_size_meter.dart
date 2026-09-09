/// Encoded-size readout vs the WhatsApp cap (100 KB still / 500 KB animated).
library;

import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';
import '../../../domain/sticker_specs.dart';

const exportSizeMeterKey = Key('editorExportSizeMeter');

/// Compact `142 / 500 KB` label. Hidden when [encodedBytes] is null.
class ExportSizeMeter extends StatelessWidget {
  const ExportSizeMeter({
    super.key,
    required this.encodedBytes,
    required this.maxBytes,
  });

  final int? encodedBytes;
  final int maxBytes;

  static int stillCap() => StickerSpecs.maxStaticStickerBytes;

  static int animatedCap() => StickerSpecs.maxAnimatedStickerBytes;

  @override
  Widget build(BuildContext context) {
    final bytes = encodedBytes;
    if (bytes == null) return const SizedBox.shrink();
    final colors = context.colors;
    final over = bytes > maxBytes;
    final usedKb = (bytes / 1024).round();
    final capKb = (maxBytes / 1024).round();
    return Text(
      '$usedKb / $capKb KB',
      key: exportSizeMeterKey,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: over ? colors.danger : colors.inkMuted,
      ),
    );
  }
}
