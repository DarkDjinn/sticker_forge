// Verifies that StickerGrid routes sticker thumbnails through StoredImage
// with sticker.updatedAt as the cache-busting version, so editing a sticker
// (which stamps a new updatedAt at the same file path) produces a different
// VersionedFileImage key instead of reusing the stale cached decode.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/common/widgets/stored_image.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/features/packs/widgets/sticker_grid.dart';

Sticker _sticker({required DateTime? updatedAt}) => Sticker(
  id: 'one',
  filePath: '/missing.png',
  emojis: const [],
  sortOrder: 0,
  updatedAt: updatedAt,
);

Widget _harness(Sticker sticker) {
  return MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: Scaffold(
      body: StickerGrid(
        stickers: [sticker],
        onStickerTap: (_) {},
        onAddSticker: () {},
        onReorder: (_) {},
      ),
    ),
  );
}

VersionedFileImage _thumbnailImageProvider(WidgetTester tester) {
  final image = tester.widget<Image>(find.byType(Image));
  return image.image as VersionedFileImage;
}

void main() {
  testWidgets(
    'thumbnail cell keys its image on sticker.updatedAt, not just the path',
    (tester) async {
      final t1 = DateTime.utc(2026, 1, 1, 12);
      final t2 = DateTime.utc(2026, 1, 1, 13);

      await tester.pumpWidget(_harness(_sticker(updatedAt: t1)));
      await tester.pump();
      final firstProvider = _thumbnailImageProvider(tester);
      expect(firstProvider.path, '/missing.png');
      expect(firstProvider.version, t1);

      // Same file path, later updatedAt — mirrors an in-place sticker edit.
      await tester.pumpWidget(_harness(_sticker(updatedAt: t2)));
      await tester.pump();
      final secondProvider = _thumbnailImageProvider(tester);
      expect(secondProvider.path, '/missing.png');
      expect(secondProvider.version, t2);

      expect(firstProvider, isNot(equals(secondProvider)));
    },
  );
}
