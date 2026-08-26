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
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/features/packs/pack_list_screen.dart';
import 'package:sticker_forge/features/packs/providers.dart';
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
          // A live drift query stream cannot be torn down safely under the
          // fake-async test clock (its cleanup races the database close and
          // hangs the runner at shutdown). Boot smoke test only needs a
          // static value; drift streaming is covered in test/data/.
          packListProvider.overrideWith(
            (ref) => Stream.value(const <StickerPack>[]),
          ),
        ],
        child: const StickerForgeApp(),
      ),
    );
    // Bounded pumps, never pumpAndSettle: the screen shows an indefinite
    // loading spinner until the drift stream emits, and pumpAndSettle would
    // wait out its full 10-minute timeout on that animation.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(PackListScreen), findsOneWidget);

    final context = tester.element(find.byType(PackListScreen));
    expect(Theme.of(context).extension<AppColors>(), isNotNull);

    // Dispose the tree inside the test body and pump once: cancelling the
    // drift watch stream schedules a zero-duration cleanup timer, and the
    // framework's pending-timer check would otherwise flag it as a leak.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
