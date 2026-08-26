import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/di.dart';
import 'package:sticker_forge/app/theme/tokens.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/features/packs/pack_list_screen.dart';
import 'package:sticker_forge/main.dart';

void main() {
  testWidgets('boots into the pack list with theme applied', (
    WidgetTester tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;

    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    // Synchronous I/O only: real async file I/O awaited inside a testWidgets
    // body never completes under the fake-async test clock and hangs the run.
    final tempDir = Directory.systemTemp.createTempSync('sticker_forge_test');
    addTearDown(() => tempDir.deleteSync(recursive: true));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          fileStorageServiceProvider.overrideWithValue(
            FileStorageService(rootProvider: () async => tempDir),
          ),
        ],
        child: const StickerForgeApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PackListScreen), findsOneWidget);

    final context = tester.element(find.byType(PackListScreen));
    expect(Theme.of(context).extension<AppColors>(), isNotNull);
  });
}
