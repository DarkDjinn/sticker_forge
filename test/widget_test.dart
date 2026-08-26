import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/theme/tokens.dart';
import 'package:sticker_forge/features/dev_gallery/gallery_screen.dart';
import 'package:sticker_forge/main.dart';

void main() {
  testWidgets('boots into GalleryScreen with theme applied', (
    WidgetTester tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;

    await tester.pumpWidget(const ProviderScope(child: StickerForgeApp()));
    await tester.pumpAndSettle();

    expect(find.byType(GalleryScreen), findsOneWidget);

    final context = tester.element(find.byType(GalleryScreen));
    expect(Theme.of(context).extension<AppColors>(), isNotNull);
  });
}
