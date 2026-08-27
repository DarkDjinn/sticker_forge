// Widget tests for PackDetailScreen: missing/empty states, the validation
// banner and its full-issue sheet, per-target install buttons, import
// success/failure, sticker removal, and drag reorder.
//
// The reorder, import-failure, and button-state assertions below are the
// three cases handed over from T3 (see .architect/m3-packs-0826/results/T3.md
// under "handed to T5"); T3's temporary harness proved them and was deleted,
// so this file is their permanent home.
//
// HARD RULES followed here (see .architect/m3-packs-0826/tasks/T5.md):
// - Never a real PackDao watch stream: packDetailProvider/packValidationProvider
//   are overridden directly, and packDaoProvider is always a FakePackDao built
//   on a never-queried in-memory database, closed in addTearDown.
// - Bounded pumps only, never pumpAndSettle (this screen can show an
//   indefinite CircularProgressIndicator).
// - No real file/network I/O is awaited in a testWidgets body; sticker file
//   paths are synchronous strings that are never actually read (Image.file's
//   errorBuilder covers the missing-file case).
// - Every test ends by pumping a SizedBox to flush zero-duration cleanup
//   timers before the framework's pending-timer leak check.

import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/di.dart';
import 'package:sticker_forge/app/router.dart';
import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/pack_validator.dart';
import 'package:sticker_forge/features/editor/editor_screen.dart';
import 'package:sticker_forge/features/packs/pack_detail_screen.dart';
import 'package:sticker_forge/features/packs/pack_list_screen.dart';
import 'package:sticker_forge/features/packs/providers.dart';
import 'package:sticker_forge/features/export/animated_sticker_import_service.dart';
import 'package:sticker_forge/features/export/sticker_import_service.dart';
import 'package:sticker_forge/features/whatsapp/providers.dart';
import 'package:sticker_forge/features/whatsapp/whatsapp_service.dart';
import 'package:sticker_forge/main.dart';

import 'fakes.dart';

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

/// `StickerForgeApp` routes through the app's single global `appRouter`
/// singleton (see lib/app/router.dart), so a test that navigates it away
/// from '/' leaves that location for the next test in this same file/isolate
/// to inherit. Called before `_endTest` in every test that pumps
/// `StickerForgeApp` so later tests always start from a clean '/'.
///
/// Goes through the `appRouter` singleton directly rather than
/// `GoRouter.of(context)`: some routes pushed below (e.g. 'stickerEditor',
/// a bare `SizedBox.shrink()`) have no `Scaffold` to anchor a context on,
/// and pages pushed earlier in the same stack may no longer be reliably
/// findable once several routes deep.
Future<void> _resetGlobalRouterToRoot(WidgetTester tester) async {
  appRouter.go('/');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Pumps [PackDetailScreen] for [pack] inside a plain MaterialApp (no
/// GoRouter needed for these scenarios) with the providers the brief calls
/// out overridden. Returns the [FakePackDao] so tests can assert on
/// recorded mutation calls.
Future<FakePackDao> _pumpDetail(
  WidgetTester tester, {
  required StickerPack pack,
  ValidationReport? report,
  PackInstallState whatsapp = PackInstallState.whatsappUnavailable,
  PackInstallState business = PackInstallState.whatsappUnavailable,
  FakeImagePickService? imagePick,
  FakeStickerImportService? importService,
  FakeAnimatedStickerImportService? animatedImportService,
  FakeWhatsAppService? whatsAppService,
  FakePackPublisher? packPublisher,
}) async {
  final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
  addTearDown(fakeDao.database.close);

  await tester.pumpWidget(
    ProviderScope(
      // A fresh key on every call: pumpWidget() diffs against the previous
      // tree by widget type/position, so without a distinct key a second
      // call within the same test would update the existing ProviderScope
      // element in place, reusing its container and any already-resolved
      // (autoDispose) family providers instead of honoring the new overrides.
      key: UniqueKey(),
      overrides: [
        packDaoProvider.overrideWithValue(fakeDao),
        packDetailProvider.overrideWith((ref, id) => Stream.value(pack)),
        packValidationProvider.overrideWith(
          (ref, id) => Future.value(
            report ?? const ValidationReport(<ValidationIssue>[]),
          ),
        ),
        packInstallStateProvider.overrideWith(
          (ref, arg) => Future.value(
            arg.target == WhatsAppTarget.whatsapp ? whatsapp : business,
          ),
        ),
        if (imagePick != null)
          imagePickServiceProvider.overrideWithValue(imagePick),
        if (importService != null)
          stickerImportServiceProvider.overrideWithValue(importService),
        if (animatedImportService != null)
          animatedStickerImportServiceProvider.overrideWithValue(
            animatedImportService,
          ),
        if (whatsAppService != null)
          whatsAppServiceProvider.overrideWithValue(whatsAppService),
        if (packPublisher != null)
          packPublisherProvider.overrideWithValue(packPublisher),
      ],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: PackDetailScreen(packIdentifier: pack.identifier),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return fakeDao;
}

/// Pumps the full `StickerForgeApp` (its global `appRouter`) and navigates
/// to [pack]'s detail screen, for the scenarios below that need a real
/// GoRouter to assert on the pushed 'stickerEditor' route — see
/// `_resetGlobalRouterToRoot`'s doc comment on the shared-router caveat.
Future<FakePackDao> _pumpDetailWithRouter(
  WidgetTester tester, {
  required StickerPack pack,
  ValidationReport? report,
  FakeImagePickService? imagePick,
  FakeStickerImportService? importService,
}) async {
  final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
  addTearDown(fakeDao.database.close);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        packDaoProvider.overrideWithValue(fakeDao),
        packListProvider.overrideWith(
          (ref) => Stream.value(const <StickerPack>[]),
        ),
        packDetailProvider.overrideWith((ref, id) => Stream.value(pack)),
        packValidationProvider.overrideWith(
          (ref, id) => Future.value(
            report ?? const ValidationReport(<ValidationIssue>[]),
          ),
        ),
        if (imagePick != null)
          imagePickServiceProvider.overrideWithValue(imagePick),
        if (importService != null)
          stickerImportServiceProvider.overrideWithValue(importService),
      ],
      child: const StickerForgeApp(),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));

  final listContext = tester.element(find.byType(PackListScreen));
  GoRouter.of(listContext)
      .pushNamed('packDetail', pathParameters: {'id': pack.identifier});
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));

  return fakeDao;
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('a missing pack shows the gone state with a way back', (
    tester,
  ) async {
    final fakeDao = FakePackDao();
    addTearDown(fakeDao.database.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packDaoProvider.overrideWithValue(fakeDao),
          packListProvider.overrideWith(
            (ref) => Stream.value(const <StickerPack>[]),
          ),
          packDetailProvider.overrideWith(
            (ref, id) => Stream<StickerPack?>.value(null),
          ),
        ],
        child: const StickerForgeApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final listContext = tester.element(find.byType(PackListScreen));
    GoRouter.of(listContext)
        .pushNamed('packDetail', pathParameters: {'id': 'missing'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('This pack is gone'), findsOneWidget);
    final backButton = find.widgetWithText(
      FilledButton,
      'Back to your stickers',
    );
    expect(backButton, findsOneWidget);

    await tester.tap(backButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(PackListScreen), findsOneWidget);
    expect(find.byType(PackDetailScreen), findsNothing);

    await _resetGlobalRouterToRoot(tester);
    await _endTest(tester);
  });

  testWidgets(
    'an empty pack shows the add tile and an invitation to add the first sticker',
    (tester) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
      await _pumpDetail(tester, pack: pack);

      expect(
        find.text('Add your first sticker — pick a photo'),
        findsOneWidget,
      );
      expect(find.textContaining('Sticker 1 of'), findsNothing);

      await _endTest(tester);
    },
  );

  group('validation banner', () {
    testWidgets(
      'a report with errors shows a banner naming the first pack-level error, and opens the full list on tap',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 1);
        final report = const ValidationReport([
          ValidationIssue(
            code: ValidationCode.tooFewStickers,
            severity: ValidationSeverity.error,
            message: 'Add at least 3 stickers to install this pack',
          ),
          ValidationIssue(
            code: ValidationCode.noEmojis,
            severity: ValidationSeverity.warning,
            message: 'Add an emoji so this sticker turns up in search',
            stickerId: 'p1-sticker-0',
          ),
        ]);

        await _pumpDetail(tester, pack: pack, report: report);

        expect(
          find.text('Add at least 3 stickers to install this pack'),
          findsOneWidget,
        );
        expect(find.text('and 1 more'), findsOneWidget);
        expect(find.byIcon(Icons.error_outline), findsOneWidget);

        await tester.tap(
          find.text('Add at least 3 stickers to install this pack'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('What needs fixing'), findsOneWidget);
        expect(
          find.textContaining(
            'Add an emoji so this sticker turns up in search',
          ),
          findsWidgets,
        );

        await _endTest(tester);
      },
    );

    testWidgets('warnings-only shows a muted banner, not a danger one', (
      tester,
    ) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 1);
      final report = const ValidationReport([
        ValidationIssue(
          code: ValidationCode.noEmojis,
          severity: ValidationSeverity.warning,
          message: 'Add an emoji so this sticker turns up in search',
          stickerId: 'p1-sticker-0',
        ),
      ]);

      await _pumpDetail(tester, pack: pack, report: report);

      expect(
        find.text('Add an emoji so this sticker turns up in search'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.info_outline), findsOneWidget);
      expect(find.byIcon(Icons.error_outline), findsNothing);

      await _endTest(tester);
    });

    testWidgets('a clean report shows no banner', (tester) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);

      await _pumpDetail(
        tester,
        pack: pack,
        report: const ValidationReport(<ValidationIssue>[]),
      );

      expect(find.byIcon(Icons.error_outline), findsNothing);
      expect(find.byIcon(Icons.info_outline), findsNothing);

      await _endTest(tester);
    });
  });

  group('handed from T3', () {
    testWidgets(
      'a completed long-press drag calls reorderStickers exactly once with the full new order',
      (tester) async {
        final stickers = [
          buildSticker(id: 'a', sortOrder: 0),
          buildSticker(id: 'b', sortOrder: 1),
          buildSticker(id: 'c', sortOrder: 2),
        ];
        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          stickers: stickers,
        );
        final fakeDao = await _pumpDetail(tester, pack: pack);

        final dragHandle = find.byKey(const ValueKey('a'));
        final target = find.byKey(const ValueKey('c'));
        expect(dragHandle, findsOneWidget);
        expect(target, findsOneWidget);

        final gesture = await tester.startGesture(tester.getCenter(dragHandle));
        await tester.pump(kLongPressTimeout + kPressTimeout);
        await gesture.moveTo(tester.getCenter(target));
        await tester.pump();
        await gesture.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeDao.reorderStickersCalls, hasLength(1));
        expect(fakeDao.reorderStickersCalls.single.packId, 'p1');
        expect(fakeDao.reorderStickersCalls.single.orderedIds, ['b', 'c', 'a']);

        await _endTest(tester);
      },
    );

    testWidgets(
      'an import failure surfaces the exception message verbatim with a way to try again',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
        const failureMessage =
            'Over 100 KB — simplify the image or reduce detail';
        final importService = FakeStickerImportService(
          importError: const StickerImportException(
            'too_large',
            failureMessage,
          ),
        );
        final imagePick = FakeImagePickService(
          bytesToReturn: Uint8List.fromList([1, 2, 3]),
        );

        await _pumpDetail(
          tester,
          pack: pack,
          imagePick: imagePick,
          importService: importService,
        );

        await tester.tap(find.byIcon(Icons.add));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Import as-is'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text(failureMessage), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);

        await _endTest(tester);
      },
    );

    testWidgets(
      'button states: whatsappUnavailable hides the row, notInstalled enables it, installed shows a disabled "In WhatsApp"',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
        const installableReport = ValidationReport(<ValidationIssue>[]);

        // Both targets unavailable: no button row at all.
        await _pumpDetail(
          tester,
          pack: pack,
          report: installableReport,
          whatsapp: PackInstallState.whatsappUnavailable,
          business: PackInstallState.whatsappUnavailable,
        );
        expect(find.text('Add to WhatsApp'), findsNothing);
        expect(find.text('Add to WA Business'), findsNothing);

        // WhatsApp not installed: an enabled add button.
        await _pumpDetail(
          tester,
          pack: pack,
          report: installableReport,
          whatsapp: PackInstallState.notInstalled,
          business: PackInstallState.whatsappUnavailable,
        );
        final addButton = find.widgetWithText(FilledButton, 'Add to WhatsApp');
        expect(addButton, findsOneWidget);
        expect(tester.widget<FilledButton>(addButton).onPressed, isNotNull);

        // WhatsApp installed: a disabled "In WhatsApp" outline button.
        await _pumpDetail(
          tester,
          pack: pack,
          report: installableReport,
          whatsapp: PackInstallState.installed,
          business: PackInstallState.whatsappUnavailable,
        );
        final installedButton = find.widgetWithText(
          OutlinedButton,
          'In WhatsApp',
        );
        expect(installedButton, findsOneWidget);
        expect(
          tester.widget<OutlinedButton>(installedButton).onPressed,
          isNull,
        );

        await _endTest(tester);
      },
    );
  });

  testWidgets(
    'a successful import shows the progress dialog then closes with no error sheet',
    (tester) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
      final newSticker = buildSticker(id: 'new-sticker', sortOrder: 0);
      // A small real delay (a Timer, safely advanced below by
      // tester.pump(duration)) so the progress dialog has a chance to be
      // observed: with zero delay every step here is microtask-only and
      // would resolve before the very first post-tap pump.
      final importService = FakeStickerImportService(
        importResult: newSticker,
        importDelay: const Duration(milliseconds: 50),
      );
      final imagePick = FakeImagePickService(
        bytesToReturn: Uint8List.fromList([9, 9, 9]),
      );

      await _pumpDetail(
        tester,
        pack: pack,
        imagePick: imagePick,
        importService: importService,
      );

      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Import as-is'));
      await tester.pump();
      expect(find.text('Making your sticker'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Making your sticker'), findsNothing);
      expect(find.textContaining('did not become a sticker'), findsNothing);
      expect(importService.importCalls, hasLength(1));

      await _endTest(tester);
    },
  );

  testWidgets('removing a sticker asks first, then deletes it via the DAO', (
    tester,
  ) async {
    final stickers = [buildSticker(id: 'a', sortOrder: 0)];
    final pack = buildPack(identifier: 'p1', name: 'Cats', stickers: stickers);
    final fakeDao = await _pumpDetail(tester, pack: pack);

    await tester.tap(find.byKey(const ValueKey('a')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('This sticker'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Remove sticker'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Remove this sticker?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Remove'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(fakeDao.deleteStickerCalls, [(packId: 'p1', stickerId: 'a')]);

    await _endTest(tester);
  });

  group('add sticker via the editor', () {
    testWidgets(
      "'Add sticker' opens a sheet offering photos, camera, and import as-is",
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
        await _pumpDetail(tester, pack: pack);

        await tester.tap(find.byIcon(Icons.add));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Add a sticker'), findsOneWidget);
        expect(find.text('From photos'), findsOneWidget);
        expect(find.text('Take a photo'), findsOneWidget);
        expect(find.text('Import as-is'), findsOneWidget);

        await _endTest(tester);
      },
    );

    testWidgets(
      'a gallery pick with bytes opens the editor with a fresh draft id and the bytes as extra',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
        final bytes = Uint8List.fromList([4, 5, 6]);
        final imagePick = FakeImagePickService(bytesToReturn: bytes);

        await _pumpDetailWithRouter(tester, pack: pack, imagePick: imagePick);

        await tester.tap(find.byIcon(Icons.add));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('From photos'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(EditorScreen), findsOneWidget);
        final editor = tester.widget<EditorScreen>(find.byType(EditorScreen));
        expect(editor.packIdentifier, 'p1');
        expect(
          editor.stickerId,
          matches(
            RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
            ),
          ),
        );
        expect(editor.initialImageBytes, bytes);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets('a cancelled gallery pick stays put and pushes nothing', (
      tester,
    ) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
      final imagePick = FakeImagePickService();

      await _pumpDetailWithRouter(tester, pack: pack, imagePick: imagePick);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('From photos'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(imagePick.pickCount, 1);
      expect(find.byType(EditorScreen), findsNothing);
      expect(find.byType(PackDetailScreen), findsOneWidget);

      await _resetGlobalRouterToRoot(tester);
      await _endTest(tester);
    });

    testWidgets('a cancelled camera pick stays put and pushes nothing', (
      tester,
    ) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
      final imagePick = FakeImagePickService();

      await _pumpDetailWithRouter(tester, pack: pack, imagePick: imagePick);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Take a photo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(imagePick.pickCount, 1);
      expect(find.byType(EditorScreen), findsNothing);
      expect(find.byType(PackDetailScreen), findsOneWidget);

      await _resetGlobalRouterToRoot(tester);
      await _endTest(tester);
    });
  });

  group('add sticker for an animated pack', () {
    testWidgets(
      "'Add sticker' skips the source sheet and picks straight from the "
      'gallery, then imports through the animated pipeline',
      (tester) async {
        final pack = buildPack(
          identifier: 'p1',
          name: 'Gifs',
          isAnimated: true,
          stickerCount: 0,
        );
        final newSticker = buildSticker(id: 'new-sticker', sortOrder: 0);
        // Same real-delay rationale as FakeStickerImportService.importDelay:
        // without it every step is microtask-only and the dialog would
        // never be observed as shown.
        final animatedImportService = FakeAnimatedStickerImportService(
          importResult: newSticker,
          importDelay: const Duration(milliseconds: 50),
        );
        final imagePick = FakeImagePickService(
          bytesToReturn: Uint8List.fromList([9, 9, 9]),
        );

        await _pumpDetail(
          tester,
          pack: pack,
          imagePick: imagePick,
          animatedImportService: animatedImportService,
        );

        await tester.tap(find.byIcon(Icons.add));
        await tester.pump();
        expect(find.text('Add a sticker'), findsNothing);
        expect(find.text('Making your sticker'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Making your sticker'), findsNothing);
        expect(find.textContaining('did not become a sticker'), findsNothing);
        expect(imagePick.pickCount, 1);
        expect(animatedImportService.importCalls, hasLength(1));

        await _endTest(tester);
      },
    );

    testWidgets('a cancelled gallery pick does nothing', (tester) async {
      final pack = buildPack(
        identifier: 'p1',
        name: 'Gifs',
        isAnimated: true,
        stickerCount: 0,
      );
      final imagePick = FakeImagePickService();
      final animatedImportService = FakeAnimatedStickerImportService();

      await _pumpDetail(
        tester,
        pack: pack,
        imagePick: imagePick,
        animatedImportService: animatedImportService,
      );

      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(imagePick.pickCount, 1);
      expect(animatedImportService.importCalls, isEmpty);
      expect(find.text('Making your sticker'), findsNothing);

      await _endTest(tester);
    });

    testWidgets(
      'a failure shows the sheet with the exception message verbatim, and '
      'Try again re-picks',
      (tester) async {
        final pack = buildPack(
          identifier: 'p1',
          name: 'Gifs',
          isAnimated: true,
          stickerCount: 0,
        );
        const failureMessage =
            "That image isn't animated — import it as a regular sticker";
        final animatedImportService = FakeAnimatedStickerImportService(
          importError: const AnimatedStickerImportException(
            'not_animated',
            failureMessage,
          ),
        );
        final imagePick = FakeImagePickService(
          bytesToReturn: Uint8List.fromList([1, 2, 3]),
        );

        await _pumpDetail(
          tester,
          pack: pack,
          imagePick: imagePick,
          animatedImportService: animatedImportService,
        );

        await tester.tap(find.byIcon(Icons.add));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(
          find.text('This image did not become a sticker'),
          findsOneWidget,
        );
        expect(find.text(failureMessage), findsOneWidget);
        expect(imagePick.pickCount, 1);

        await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(imagePick.pickCount, 2);
        expect(animatedImportService.importCalls, hasLength(2));

        await _endTest(tester);
      },
    );

    testWidgets(
      'an animated pack never offers Edit sticker, since animated stickers '
      'have no saved editor project to reopen',
      (tester) async {
        final sticker = buildSticker(id: 'a', sortOrder: 0);
        final pack = buildPack(
          identifier: 'p1',
          name: 'Gifs',
          isAnimated: true,
          stickers: [sticker],
        );
        await _pumpDetail(tester, pack: pack);

        await tester.tap(find.byKey(const ValueKey('a')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('This sticker'), findsOneWidget);
        expect(find.widgetWithText(TextButton, 'Edit sticker'), findsNothing);

        await _endTest(tester);
      },
    );
  });

  group('edit an existing sticker', () {
    testWidgets(
      'Edit only shows for a sticker with a saved editor project, and opens the editor with extra null',
      (tester) async {
        final withProject = buildSticker(
          id: 'has-project',
          sortOrder: 0,
        ).copyWith(projectJson: '{"layers":[]}');
        final withoutProject = buildSticker(id: 'no-project', sortOrder: 1);
        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          stickers: [withProject, withoutProject],
        );

        await _pumpDetailWithRouter(tester, pack: pack);

        // No projectJson: the sticker sheet has no edit affordance.
        await tester.tap(find.byKey(const ValueKey('no-project')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.widgetWithText(TextButton, 'Edit sticker'), findsNothing);

        // Dismiss via the scrim (top-left, well clear of the sheet itself)
        // rather than 'Remove sticker', which would open a confirm dialog.
        await tester.tapAt(const Offset(10, 10));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Has projectJson: Edit is offered and pushes the same route with
        // the sticker's own id and no picked bytes.
        await tester.tap(find.byKey(const ValueKey('has-project')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final editButton = find.widgetWithText(TextButton, 'Edit sticker');
        expect(editButton, findsOneWidget);
        await tester.tap(editButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(EditorScreen), findsOneWidget);
        final editor = tester.widget<EditorScreen>(find.byType(EditorScreen));
        expect(editor.packIdentifier, 'p1');
        expect(editor.stickerId, 'has-project');
        expect(editor.initialImageBytes, isNull);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );
  });

  group('add to WhatsApp', () {
    const installableReport = ValidationReport(<ValidationIssue>[]);

    testWidgets(
      'tapping add hands the pack to the target app, no error sheet on added',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
        final fakeWhatsApp = FakeWhatsAppService(
          result: const AddPackResult(AddPackStatus.added),
        );

        await _pumpDetail(
          tester,
          pack: pack,
          report: installableReport,
          whatsapp: PackInstallState.notInstalled,
          whatsAppService: fakeWhatsApp,
        );

        await tester.tap(find.widgetWithText(FilledButton, 'Add to WhatsApp'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeWhatsApp.addPackCalls, hasLength(1));
        expect(fakeWhatsApp.addPackCalls.single.identifier, 'p1');
        expect(
          fakeWhatsApp.addPackCalls.single.target,
          WhatsAppTarget.whatsapp,
        );
        expect(find.text('WhatsApp said no'), findsNothing);

        await _endTest(tester);
      },
    );

    testWidgets('a cancelled add with a validation message shows it verbatim', (
      tester,
    ) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
      const failureMessage = 'Sticker pack contains less than 3 stickers';
      final fakeWhatsApp = FakeWhatsAppService(
        result: const AddPackResult(AddPackStatus.cancelled, failureMessage),
      );

      await _pumpDetail(
        tester,
        pack: pack,
        report: installableReport,
        whatsapp: PackInstallState.notInstalled,
        whatsAppService: fakeWhatsApp,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Add to WhatsApp'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('WhatsApp said no'), findsOneWidget);
      expect(find.text(failureMessage), findsOneWidget);

      await _endTest(tester);
    });

    testWidgets(
      'a cancelled add with no message (the user backed out) shows nothing',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
        final fakeWhatsApp = FakeWhatsAppService(
          result: const AddPackResult(AddPackStatus.cancelled),
        );

        await _pumpDetail(
          tester,
          pack: pack,
          report: installableReport,
          whatsapp: PackInstallState.notInstalled,
          whatsAppService: fakeWhatsApp,
        );

        await tester.tap(find.widgetWithText(FilledButton, 'Add to WhatsApp'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeWhatsApp.addPackCalls, hasLength(1));
        expect(find.text('WhatsApp said no'), findsNothing);

        await _endTest(tester);
      },
    );

    testWidgets(
      'a WhatsAppException shows its message with a way to try again, which reruns the flow',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
        const failureMessage = "WhatsApp isn't available on this device";
        final fakeWhatsApp = FakeWhatsAppService(
          exception: const WhatsAppException(
            'activity_not_found',
            failureMessage,
          ),
        );

        await _pumpDetail(
          tester,
          pack: pack,
          report: installableReport,
          whatsapp: PackInstallState.notInstalled,
          whatsAppService: fakeWhatsApp,
        );

        await tester.tap(find.widgetWithText(FilledButton, 'Add to WhatsApp'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('WhatsApp said no'), findsOneWidget);
        expect(find.text(failureMessage), findsOneWidget);
        expect(fakeWhatsApp.addPackCalls, hasLength(1));

        await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeWhatsApp.addPackCalls, hasLength(2));

        await _endTest(tester);
      },
    );

    testWidgets('a second tap while a handoff is in flight is ignored', (
      tester,
    ) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
      final fakeWhatsApp = FakeWhatsAppService(
        result: const AddPackResult(AddPackStatus.added),
        addPackDelay: const Duration(milliseconds: 50),
      );

      await _pumpDetail(
        tester,
        pack: pack,
        report: installableReport,
        whatsapp: PackInstallState.notInstalled,
        whatsAppService: fakeWhatsApp,
      );

      final addButton = find.widgetWithText(FilledButton, 'Add to WhatsApp');
      await tester.tap(addButton);
      // The progress dialog's barrier now covers this button — the second
      // tap can't even hit it, which is corroborating evidence for the
      // guard this test targets, not something to warn about.
      await tester.tap(addButton, warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(fakeWhatsApp.addPackCalls, hasLength(1));

      await _endTest(tester);
    });
  });
}
