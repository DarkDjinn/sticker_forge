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

import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/di.dart';
import 'package:sticker_forge/app/router.dart';
import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/app/theme_store.dart';
import 'package:sticker_forge/common/widgets/pack_strip_preview.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/pack_validator.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/editor/editor_screen.dart';
import 'package:sticker_forge/features/editor/frame_editor_screen.dart';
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
///
/// [packDao] replaces that default fake when a test needs a DAO it can
/// assert more about (see [_SpyPackDao]); [storage] plugs in a recording
/// [FileStorageService] for the file-cleanup paths. [textScaler] applies a
/// platform text scale on top of the geometry `tester.view` already
/// provides.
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
  PackDao? packDao,
  FileStorageService? storage,
  TextScaler? textScaler,
  List<StickerPack>? allPacks,
}) async {
  final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
  addTearDown(fakeDao.database.close);

  final app = MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: PackDetailScreen(packIdentifier: pack.identifier),
  );

  await tester.pumpWidget(
    ProviderScope(
      // A fresh key on every call: pumpWidget() diffs against the previous
      // tree by widget type/position, so without a distinct key a second
      // call within the same test would update the existing ProviderScope
      // element in place, reusing its container and any already-resolved
      // (autoDispose) family providers instead of honoring the new overrides.
      key: UniqueKey(),
      overrides: [
        packDaoProvider.overrideWithValue(packDao ?? fakeDao),
        if (storage != null)
          fileStorageServiceProvider.overrideWithValue(storage),
        packListProvider.overrideWith(
          (ref) => Stream.value(allPacks ?? [pack]),
        ),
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
      child: textScaler == null
          ? app
          : Builder(
              // Copies the MediaQueryData the enclosing View built from
              // `tester.view` and only swaps the text scale in: a bare
              // MediaQueryData(textScaler: ...) here would replace it, and
              // its zero size would then reach every `MediaQuery.sizeOf`.
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                child: app,
              ),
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
  FakeAnimatedStickerImportService? animatedImportService,
  PackDao? packDao,
  FileStorageService? storage,
}) async {
  final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
  addTearDown(fakeDao.database.close);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        themeStoreProvider.overrideWithValue(
          ThemeStore(rootProvider: Directory.systemTemp.createTemp),
        ),
        packDaoProvider.overrideWithValue(packDao ?? fakeDao),
        if (storage != null)
          fileStorageServiceProvider.overrideWithValue(storage),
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
        if (animatedImportService != null)
          animatedStickerImportServiceProvider.overrideWithValue(
            animatedImportService,
          ),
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

  for (final animated in [false, true]) {
    testWidgets('import choices fit narrow large text (animated: $animated)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pumpDetail(
        tester,
        pack: buildPack(identifier: 'p1', isAnimated: animated),
        textScaler: const TextScaler.linear(2),
      );
      await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(
        find.text(animated ? 'Video from photos' : 'Import as-is'),
        findsOneWidget,
      );
      await _endTest(tester);
    });
  }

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
      expect(find.byKey(packStripPreview), findsNothing);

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

  testWidgets('a pack with stickers shows the pack strip', (tester) async {
    final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 2);
    await _pumpDetail(tester, pack: pack);

    expect(find.byKey(packStripPreview), findsOneWidget);

    await _endTest(tester);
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

        await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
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
      'button states: whatsappUnavailable hides the row, notInstalled enables it, installed offers an enabled "Update in WhatsApp"',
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

        // WhatsApp installed: an enabled "Update in WhatsApp" outline button,
        // because re-sending the add intent is how an installed pack picks
        // up edited stickers.
        await _pumpDetail(
          tester,
          pack: pack,
          report: installableReport,
          whatsapp: PackInstallState.installed,
          business: PackInstallState.whatsappUnavailable,
        );
        final updateButton = find.widgetWithText(
          OutlinedButton,
          'Update in WhatsApp',
        );
        expect(updateButton, findsOneWidget);
        expect(find.text('In WhatsApp'), findsNothing);
        expect(
          tester.widget<OutlinedButton>(updateButton).onPressed,
          isNotNull,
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

      await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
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
    await tester.ensureVisible(
      find.widgetWithText(TextButton, 'Remove sticker'),
    );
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

        await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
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
      'a GIF picked From photos on a still pack shows the refuse sheet '
      'and never opens the editor or imports',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
        final gifHeader = Uint8List.fromList([
          0x47,
          0x49,
          0x46,
          0x38,
          0x39,
          0x61,
          0,
          0,
        ]);
        final imagePick = FakeImagePickService(bytesToReturn: gifHeader);
        final importService = FakeStickerImportService();

        await _pumpDetailWithRouter(
          tester,
          pack: pack,
          imagePick: imagePick,
          importService: importService,
        );

        await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('From photos'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(packStillPackAnimatedImageSheet), findsOneWidget);
        expect(find.text('This is an animated image'), findsOneWidget);
        expect(
          find.text(
            'Still packs flatten GIFs to one frame. Create an animated '
            'pack to keep the motion.',
          ),
          findsOneWidget,
        );
        expect(find.widgetWithText(FilledButton, 'OK'), findsOneWidget);
        expect(find.byType(EditorScreen), findsNothing);
        expect(importService.importCalls, isEmpty);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets('a GIF via Import as-is on a still pack shows the refuse sheet '
        'and never imports', (tester) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
      final gifHeader = Uint8List.fromList([
        0x47,
        0x49,
        0x46,
        0x38,
        0x39,
        0x61,
        0,
        0,
      ]);
      final imagePick = FakeImagePickService(bytesToReturn: gifHeader);
      final importService = FakeStickerImportService();

      await _pumpDetail(
        tester,
        pack: pack,
        imagePick: imagePick,
        importService: importService,
      );

      await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Import as-is'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(packStillPackAnimatedImageSheet), findsOneWidget);
      expect(find.text('This is an animated image'), findsOneWidget);
      expect(
        find.text(
          'Still packs flatten GIFs to one frame. Create an animated '
          'pack to keep the motion.',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'OK'), findsOneWidget);
      expect(find.byType(EditorScreen), findsNothing);
      expect(importService.importCalls, isEmpty);

      await _endTest(tester);
    });

    testWidgets(
      'a gallery pick with bytes opens the editor with a fresh draft id and the bytes as extra',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
        final bytes = Uint8List.fromList([4, 5, 6]);
        final imagePick = FakeImagePickService(bytesToReturn: bytes);

        await _pumpDetailWithRouter(tester, pack: pack, imagePick: imagePick);

        await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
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

      await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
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

      await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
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
      "'Add sticker' opens a sheet offering photos, video from photos, and record",
      (tester) async {
        final pack = buildPack(
          identifier: 'p1',
          name: 'Gifs',
          isAnimated: true,
          stickerCount: 0,
        );
        await _pumpDetail(tester, pack: pack);

        await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Add a sticker'), findsOneWidget);
        expect(find.byKey(packAddAnimatedGifButton), findsOneWidget);
        expect(find.byKey(packAddAnimatedVideoButton), findsOneWidget);
        expect(find.byKey(packAddAnimatedVideoCameraButton), findsOneWidget);
        expect(find.text('From photos'), findsOneWidget);
        expect(find.text('GIF from files'), findsNothing);
        expect(find.text('GIF or animated image'), findsNothing);
        expect(find.text('Video from photos'), findsOneWidget);
        expect(find.text('Record a video'), findsOneWidget);

        await _endTest(tester);
      },
    );

    testWidgets(
      'GIF from the sheet imports through the animated pipeline and opens '
      'the frame editor',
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

        await _pumpDetailWithRouter(
          tester,
          pack: pack,
          imagePick: imagePick,
          animatedImportService: animatedImportService,
        );

        await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(packAddAnimatedGifButton));
        await tester.pump();
        expect(find.text('Making your sticker'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Making your sticker'), findsNothing);
        expect(find.textContaining('did not become a sticker'), findsNothing);
        expect(imagePick.pickCount, 1);
        expect(animatedImportService.importCalls, hasLength(1));

        expect(find.byType(FrameEditorScreen), findsOneWidget);
        final editor = tester.widget<FrameEditorScreen>(
          find.byType(FrameEditorScreen),
        );
        expect(editor.packIdentifier, pack.identifier);
        expect(editor.stickerId, newSticker.id);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets(
      'video from photos with a path imports and opens the frame editor',
      (tester) async {
        final pack = buildPack(
          identifier: 'p1',
          name: 'Gifs',
          isAnimated: true,
          stickerCount: 0,
        );
        final newSticker = buildSticker(id: 'new-sticker', sortOrder: 0);
        final animatedImportService = FakeAnimatedStickerImportService(
          importResult: newSticker,
          importDelay: const Duration(milliseconds: 50),
        );
        final imagePick = FakeImagePickService(
          videoPathToReturn: '/tmp/clip.mp4',
        );

        await _pumpDetailWithRouter(
          tester,
          pack: pack,
          imagePick: imagePick,
          animatedImportService: animatedImportService,
        );

        await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(packAddAnimatedVideoButton));
        await tester.pump();
        expect(find.text('Making your sticker'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Making your sticker'), findsNothing);
        expect(find.textContaining('did not become a sticker'), findsNothing);
        expect(imagePick.videoPickCount, 1);
        expect(animatedImportService.videoImportCalls, ['/tmp/clip.mp4']);
        expect(animatedImportService.importCalls, isEmpty);

        expect(find.byType(FrameEditorScreen), findsOneWidget);
        final editor = tester.widget<FrameEditorScreen>(
          find.byType(FrameEditorScreen),
        );
        expect(editor.packIdentifier, pack.identifier);
        expect(editor.stickerId, newSticker.id);

        await _resetGlobalRouterToRoot(tester);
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

      await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(packAddAnimatedGifButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(imagePick.pickCount, 1);
      expect(animatedImportService.importCalls, isEmpty);
      expect(find.text('Making your sticker'), findsNothing);
      expect(find.byType(PackDetailScreen), findsOneWidget);
      expect(find.byType(FrameEditorScreen), findsNothing);

      await _endTest(tester);
    });

    testWidgets('a cancelled video pick does nothing', (tester) async {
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

      await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(packAddAnimatedVideoButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(imagePick.videoPickCount, 1);
      expect(animatedImportService.videoImportCalls, isEmpty);
      expect(find.text('Making your sticker'), findsNothing);
      expect(find.byType(PackDetailScreen), findsOneWidget);
      expect(find.byType(FrameEditorScreen), findsNothing);

      await _endTest(tester);
    });

    testWidgets(
      'a not_animated failure tells the user to pick a GIF or video, and '
      'Try again re-picks',
      (tester) async {
        final pack = buildPack(
          identifier: 'p1',
          name: 'Gifs',
          isAnimated: true,
          stickerCount: 0,
        );
        const extractorMessage =
            "That image isn't animated — import it as a regular sticker";
        const remappedBody =
            'That pick was a still image. Choose a GIF or animated '
            'WebP from photos, or add a video.';
        final animatedImportService = FakeAnimatedStickerImportService(
          importError: const AnimatedStickerImportException(
            'not_animated',
            extractorMessage,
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

        await tester.tap(find.byKey(const ValueKey('add-sticker-tile')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(packAddAnimatedGifButton));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(
          find.text('This image did not become a sticker'),
          findsOneWidget,
        );
        expect(find.text(remappedBody), findsOneWidget);
        expect(find.text(extractorMessage), findsNothing);
        expect(imagePick.pickCount, 1);
        expect(find.byType(PackDetailScreen), findsOneWidget);
        expect(find.byType(FrameEditorScreen), findsNothing);

        await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(imagePick.pickCount, 2);
        expect(animatedImportService.importCalls, hasLength(2));
        expect(find.byType(PackDetailScreen), findsOneWidget);
        expect(find.byType(FrameEditorScreen), findsNothing);

        await _endTest(tester);
      },
    );

    testWidgets('an animated pack offers Edit sticker and never shows Trim', (
      tester,
    ) async {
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
      expect(find.widgetWithText(TextButton, 'Edit sticker'), findsOneWidget);
      expect(find.byKey(stickerSheetTrimButton), findsNothing);
      expect(find.text('Trim animation'), findsNothing);

      await _endTest(tester);
    });
  });

  group('trim an animated sticker', () {
    testWidgets(
      'an animated pack sticker sheet offers Edit and never shows Trim',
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

        expect(find.widgetWithText(TextButton, 'Edit sticker'), findsOneWidget);
        expect(find.byKey(stickerSheetTrimButton), findsNothing);
        expect(find.text('Trim animation'), findsNothing);

        await _endTest(tester);
      },
    );

    testWidgets(
      'a static pack sticker sheet offers Edit and never shows Trim',
      (tester) async {
        final sticker = buildSticker(id: 'a', sortOrder: 0);
        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          stickers: [sticker],
        );
        await _pumpDetail(tester, pack: pack);

        await tester.tap(find.byKey(const ValueKey('a')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(stickerSheetTrimButton), findsNothing);
        expect(find.text('Trim animation'), findsNothing);
        expect(find.widgetWithText(TextButton, 'Edit sticker'), findsOneWidget);

        await _endTest(tester);
      },
    );
  });

  group('edit an existing sticker', () {
    testWidgets(
      'Edit shows for static stickers and opens the editor with extra null',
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

        // Imported without projectJson: Edit is still offered on static packs.
        await tester.tap(find.byKey(const ValueKey('no-project')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final noProjectEdit = find.widgetWithText(TextButton, 'Edit sticker');
        expect(noProjectEdit, findsOneWidget);
        await tester.ensureVisible(noProjectEdit);
        await tester.tap(noProjectEdit);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(EditorScreen), findsOneWidget);
        var editor = tester.widget<EditorScreen>(find.byType(EditorScreen));
        expect(editor.packIdentifier, 'p1');
        expect(editor.stickerId, 'no-project');
        expect(editor.initialImageBytes, isNull);

        appRouter.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Saved with projectJson: same Edit path and route args.
        await tester.tap(find.byKey(const ValueKey('has-project')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final hasProjectEdit = find.widgetWithText(TextButton, 'Edit sticker');
        expect(hasProjectEdit, findsOneWidget);
        await tester.ensureVisible(hasProjectEdit);
        await tester.tap(hasProjectEdit);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(EditorScreen), findsOneWidget);
        editor = tester.widget<EditorScreen>(find.byType(EditorScreen));
        expect(editor.packIdentifier, 'p1');
        expect(editor.stickerId, 'has-project');
        expect(editor.initialImageBytes, isNull);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets(
      'Edit on an animated sticker opens the frame editor with the right ids',
      (tester) async {
        final sticker = buildSticker(id: 'a', sortOrder: 0);
        final pack = buildPack(
          identifier: 'p1',
          name: 'Gifs',
          isAnimated: true,
          stickers: [sticker],
        );

        await _pumpDetailWithRouter(tester, pack: pack);

        await tester.tap(find.byKey(const ValueKey('a')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final edit = find.widgetWithText(TextButton, 'Edit sticker');
        expect(edit, findsOneWidget);
        await tester.ensureVisible(edit);
        await tester.tap(edit);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(FrameEditorScreen), findsOneWidget);
        final editor = tester.widget<FrameEditorScreen>(
          find.byType(FrameEditorScreen),
        );
        expect(editor.packIdentifier, 'p1');
        expect(editor.stickerId, 'a');

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );
  });

  group('sticker sheet metadata', () {
    testWidgets(
      'a static sticker with projectJson shows emoji, a11y, Save details, '
      'Edit, and Remove',
      (tester) async {
        final sticker = buildSticker(
          id: 'a',
          sortOrder: 0,
        ).copyWith(projectJson: '{"layers":[]}');
        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          stickers: [sticker],
        );
        await _pumpDetail(tester, pack: pack);

        await tester.tap(find.byKey(const ValueKey('a')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(stickerSheetEmojisField), findsOneWidget);
        expect(find.byKey(stickerSheetAccessibilityField), findsOneWidget);
        expect(find.byKey(stickerSheetSaveMetadata), findsOneWidget);
        expect(find.text('Save details'), findsOneWidget);
        expect(find.widgetWithText(TextButton, 'Edit sticker'), findsOneWidget);
        expect(
          find.widgetWithText(TextButton, 'Remove sticker'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextField>(find.byKey(stickerSheetAccessibilityField))
              .maxLength,
          StickerSpecs.maxAccessibilityTextStatic,
        );

        await _endTest(tester);
      },
    );

    testWidgets('emoji and accessibility fields prefill from the sticker', (
      tester,
    ) async {
      final sticker = buildSticker(
        id: 'a',
        sortOrder: 0,
        emojis: const ['😀', '🎉'],
      ).copyWith(accessibilityText: 'A waving cat');
      final pack = buildPack(
        identifier: 'p1',
        name: 'Cats',
        stickers: [sticker],
      );
      await _pumpDetail(tester, pack: pack);

      await tester.tap(find.byKey(const ValueKey('a')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        tester
            .widget<TextField>(find.byKey(stickerSheetEmojisField))
            .controller!
            .text,
        '😀🎉',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(stickerSheetAccessibilityField))
            .controller!
            .text,
        'A waving cat',
      );

      await _endTest(tester);
    });

    testWidgets('Save details upserts the sticker once and closes the sheet', (
      tester,
    ) async {
      final sticker =
          buildSticker(
            id: 'a',
            sortOrder: 2,
            emojis: const ['😀', '🎉'],
          ).copyWith(
            projectJson: '{"layers":[]}',
            accessibilityText: 'A waving cat',
          );
      final pack = buildPack(
        identifier: 'p1',
        name: 'Cats',
        stickers: [sticker],
      );
      final fakeDao = await _pumpDetail(tester, pack: pack);

      await tester.tap(find.byKey(const ValueKey('a')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.enterText(find.byKey(stickerSheetEmojisField), '😎✨');
      await tester.enterText(
        find.byKey(stickerSheetAccessibilityField),
        'A smiling face',
      );
      await tester.ensureVisible(find.byKey(stickerSheetSaveMetadata));
      await tester.tap(find.byKey(stickerSheetSaveMetadata));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('This sticker'), findsNothing);
      expect(fakeDao.upsertStickerCalls, hasLength(1));
      expect(fakeDao.upsertStickerCalls.single.packId, 'p1');
      final saved = fakeDao.upsertStickerCalls.single.sticker;
      expect(saved.id, sticker.id);
      expect(saved.filePath, sticker.filePath);
      expect(saved.sortOrder, sticker.sortOrder);
      expect(saved.projectJson, sticker.projectJson);
      expect(saved.emojis, ['😎', '✨']);
      expect(saved.accessibilityText, 'A smiling face');

      await _endTest(tester);
    });

    testWidgets(
      'clearing emoji saves the default smile and clearing a11y writes null',
      (tester) async {
        final sticker = buildSticker(
          id: 'a',
          sortOrder: 0,
          emojis: const ['😀', '🎉'],
        ).copyWith(accessibilityText: 'A waving cat');
        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          stickers: [sticker],
        );
        final fakeDao = await _pumpDetail(tester, pack: pack);

        await tester.tap(find.byKey(const ValueKey('a')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        await tester.enterText(find.byKey(stickerSheetEmojisField), '');
        await tester.enterText(find.byKey(stickerSheetAccessibilityField), '');
        await tester.ensureVisible(find.byKey(stickerSheetSaveMetadata));
        await tester.tap(find.byKey(stickerSheetSaveMetadata));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeDao.upsertStickerCalls, hasLength(1));
        final saved = fakeDao.upsertStickerCalls.single.sticker;
        expect(saved.emojis, ['🙂']);
        expect(saved.accessibilityText, isNull);

        await _endTest(tester);
      },
    );

    testWidgets(
      'an animated pack still offers emoji, a11y, and Save, offers Edit, '
      'and uses the 255-char a11y limit',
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

        expect(find.widgetWithText(TextButton, 'Edit sticker'), findsOneWidget);
        expect(find.byKey(stickerSheetEmojisField), findsOneWidget);
        expect(find.byKey(stickerSheetAccessibilityField), findsOneWidget);
        expect(find.byKey(stickerSheetSaveMetadata), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(stickerSheetAccessibilityField))
              .maxLength,
          StickerSpecs.maxAccessibilityTextAnimated,
        );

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

  group('update in WhatsApp', () {
    const installableReport = ValidationReport(<ValidationIssue>[]);

    testWidgets(
      'an installed pack re-sends itself to the target app and says the '
      'refresh lands when WhatsApp reopens',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
        final fakeWhatsApp = FakeWhatsAppService(
          result: const AddPackResult(AddPackStatus.added),
        );

        await _pumpDetail(
          tester,
          pack: pack,
          report: installableReport,
          whatsapp: PackInstallState.installed,
          whatsAppService: fakeWhatsApp,
        );

        await tester.tap(
          find.widgetWithText(OutlinedButton, 'Update in WhatsApp'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeWhatsApp.addPackCalls, hasLength(1));
        expect(fakeWhatsApp.addPackCalls.single.identifier, 'p1');
        expect(
          fakeWhatsApp.addPackCalls.single.target,
          WhatsAppTarget.whatsapp,
        );
        expect(
          find.text('Sent to WhatsApp — stickers refresh when it reopens.'),
          findsOneWidget,
        );
        expect(find.text('WhatsApp said no'), findsNothing);

        await _endTest(tester);
      },
    );

    testWidgets('WhatsApp Business gets its own update label', (tester) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);

      await _pumpDetail(
        tester,
        pack: pack,
        report: installableReport,
        business: PackInstallState.installed,
      );

      final updateButton = find.widgetWithText(
        OutlinedButton,
        'Update in WA Business',
      );
      expect(updateButton, findsOneWidget);
      expect(tester.widget<OutlinedButton>(updateButton).onPressed, isNotNull);

      await _endTest(tester);
    });

    testWidgets(
      'an installed pack that no longer validates cannot be pushed again',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 1);
        const brokenReport = ValidationReport([
          ValidationIssue(
            code: ValidationCode.tooFewStickers,
            severity: ValidationSeverity.error,
            message: 'Add at least 3 stickers to install this pack',
          ),
        ]);
        final fakeWhatsApp = FakeWhatsAppService(
          result: const AddPackResult(AddPackStatus.added),
        );

        await _pumpDetail(
          tester,
          pack: pack,
          report: brokenReport,
          whatsapp: PackInstallState.installed,
          whatsAppService: fakeWhatsApp,
        );

        final updateButton = find.widgetWithText(
          OutlinedButton,
          'Update in WhatsApp',
        );
        expect(updateButton, findsOneWidget);
        expect(tester.widget<OutlinedButton>(updateButton).onPressed, isNull);

        await tester.tap(updateButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeWhatsApp.addPackCalls, isEmpty);

        await _endTest(tester);
      },
    );
  });

  group('duplicate pack', () {
    testWidgets('Duplicate pack records duplicatePack on the DAO', (
      tester,
    ) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 1);
      final fakeDao = await _pumpDetailWithRouter(tester, pack: pack);

      await tester.tap(find.byTooltip('More pack actions'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.byKey(packDetailDuplicatePack));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(fakeDao.duplicatePackCalls, ['p1']);

      await _resetGlobalRouterToRoot(tester);
      await _endTest(tester);
    });
  });

  group('copy sticker to pack', () {
    testWidgets(
      'Copy to pack is offered when another same-kind pack exists, and '
      'picking it records copyStickerToPack',
      (tester) async {
        final sticker = buildSticker(id: 'a', sortOrder: 0);
        final source = buildPack(
          identifier: 'p1',
          name: 'Cats',
          stickers: [sticker],
        );
        final dest = buildPack(identifier: 'p2', name: 'Dogs', stickerCount: 1);
        final fakeDao = FakePackDao(packsStream: Stream.value([source, dest]));
        addTearDown(fakeDao.database.close);

        await _pumpDetail(
          tester,
          pack: source,
          packDao: fakeDao,
          allPacks: [source, dest],
        );

        await tester.tap(find.byKey(const ValueKey('a')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(stickerSheetCopyToPack), findsOneWidget);
        await tester.ensureVisible(find.byKey(stickerSheetCopyToPack));
        await tester.tap(find.byKey(stickerSheetCopyToPack));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Dogs'), findsOneWidget);
        await tester.tap(find.text('Dogs'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeDao.copyStickerToPackCalls, hasLength(1));
        expect(fakeDao.copyStickerToPackCalls.single.fromPackId, 'p1');
        expect(fakeDao.copyStickerToPackCalls.single.stickerId, 'a');
        expect(fakeDao.copyStickerToPackCalls.single.toPackId, 'p2');

        await _endTest(tester);
      },
    );

    testWidgets('Copy to pack is hidden when no other same-kind pack exists', (
      tester,
    ) async {
      final sticker = buildSticker(id: 'a', sortOrder: 0);
      final source = buildPack(
        identifier: 'p1',
        name: 'Cats',
        stickers: [sticker],
      );
      final animated = buildPack(
        identifier: 'p2',
        name: 'Gifs',
        isAnimated: true,
        stickerCount: 1,
      );
      final fakeDao = FakePackDao(
        packsStream: Stream.value([source, animated]),
      );
      addTearDown(fakeDao.database.close);

      await _pumpDetail(
        tester,
        pack: source,
        packDao: fakeDao,
        allPacks: [source, animated],
      );

      await tester.tap(find.byKey(const ValueKey('a')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(stickerSheetCopyToPack), findsNothing);

      await _endTest(tester);
    });
  });

  group('delete pack', () {
    testWidgets(
      'the pack menu asks first, then drops the row and the pack directory '
      'and returns to the list',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
        final spyDao = _SpyPackDao();
        addTearDown(spyDao.database.close);
        final storage = _SpyFileStorage();

        await _pumpDetailWithRouter(
          tester,
          pack: pack,
          packDao: spyDao,
          storage: storage,
        );

        await _openDeleteDialog(tester);

        expect(find.text('Delete "Cats"?'), findsOneWidget);
        expect(find.textContaining('WhatsApp keeps its copy'), findsOneWidget);

        await tester.tap(find.widgetWithText(TextButton, 'Delete'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(spyDao.deletePackCalls, ['p1']);
        expect(storage.deletePackDirectoryCalls, ['p1']);
        expect(find.byType(PackDetailScreen), findsNothing);
        expect(find.byType(PackListScreen), findsOneWidget);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets('cancelling deletes nothing and stays on the pack', (
      tester,
    ) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
      final spyDao = _SpyPackDao();
      addTearDown(spyDao.database.close);
      final storage = _SpyFileStorage();

      await _pumpDetail(tester, pack: pack, packDao: spyDao, storage: storage);

      await _openDeleteDialog(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(spyDao.deletePackCalls, isEmpty);
      expect(storage.deletePackDirectoryCalls, isEmpty);
      expect(find.byType(PackDetailScreen), findsOneWidget);

      await _endTest(tester);
    });
  });

  group('removing a sticker cleans up after it', () {
    testWidgets('its file and its editor assets go with the row', (
      tester,
    ) async {
      final sticker = buildSticker(id: 'a', sortOrder: 0);
      final pack = buildPack(
        identifier: 'p1',
        name: 'Cats',
        stickers: [sticker],
      );
      final storage = _SpyFileStorage();
      final fakeDao = await _pumpDetail(tester, pack: pack, storage: storage);

      await _confirmRemoveSticker(tester, 'a');

      expect(fakeDao.deleteStickerCalls, [(packId: 'p1', stickerId: 'a')]);
      expect(storage.deleteFileCalls, [sticker.filePath]);
      expect(storage.deleteEditorAssetsCalls, [(packId: 'p1', stickerId: 'a')]);

      await _endTest(tester);
    });

    testWidgets(
      'a file that refuses to be deleted never reaches the user, and the '
      'editor assets are still cleaned up',
      (tester) async {
        final sticker = buildSticker(id: 'a', sortOrder: 0);
        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          stickers: [sticker],
        );
        final storage = _SpyFileStorage(
          deleteFileError: const FileSystemException('read-only file system'),
        );
        final fakeDao = await _pumpDetail(tester, pack: pack, storage: storage);

        await _confirmRemoveSticker(tester, 'a');

        expect(tester.takeException(), isNull);
        expect(fakeDao.deleteStickerCalls, [(packId: 'p1', stickerId: 'a')]);
        expect(storage.deleteFileCalls, [sticker.filePath]);
        expect(storage.deleteEditorAssetsCalls, [
          (packId: 'p1', stickerId: 'a'),
        ]);
        expect(find.byType(PackDetailScreen), findsOneWidget);

        await _endTest(tester);
      },
    );
  });

  group('responsive workspace', () {
    for (final size in [
      const Size(320, 640),
      const Size(390, 844),
      const Size(768, 1024),
      const Size(1440, 900),
    ]) {
      testWidgets('collection and publication fit $size', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _pumpDetail(
          tester,
          pack: buildPack(
            identifier: 'p1',
            name: 'Weekend reactions',
            stickerCount: 12,
          ),
          whatsapp: PackInstallState.notInstalled,
          business: PackInstallState.notInstalled,
          textScaler: const TextScaler.linear(1.3),
        );
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(
            Key(
              size.width >= 1000 ? 'packWorkspaceWide' : 'packWorkspaceCompact',
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('WhatsApp preview'), findsOneWidget);
        final grid = find.byType(SliverGrid);
        final delegate =
            tester.widget<SliverGrid>(grid).gridDelegate
                as SliverGridDelegateWithFixedCrossAxisCount;
        expect(
          delegate.crossAxisCount,
          size.width == 320 ? 2 : greaterThanOrEqualTo(3),
        );
        final workspace = tester.getRect(
          find.byKey(
            Key(
              size.width >= 1000 ? 'packWorkspaceWide' : 'packWorkspaceCompact',
            ),
          ),
        );
        expect(workspace.width, lessThanOrEqualTo(1200));
        final publication = tester.getRect(find.byKey(packStripPreview));
        final firstSticker = tester.getRect(
          find.byKey(const ValueKey('p1-sticker-0')),
        );
        if (size.width >= 1000) {
          expect(publication.width, 300);
          expect(publication.left, greaterThan(firstSticker.right));
        } else {
          expect(publication.top, greaterThan(firstSticker.bottom));
        }
        await _endTest(tester);
      });
    }
    testWidgets('empty animated pack offers animation sources', (tester) async {
      await _pumpDetail(
        tester,
        pack: buildPack(
          identifier: 'p1',
          name: 'Motion',
          isAnimated: true,
          stickerCount: 0,
        ),
      );
      expect(
        find.text('Add your first animated sticker — choose a GIF or video'),
        findsOneWidget,
      );
      expect(find.text('Add your first sticker — pick a photo'), findsNothing);
      await _endTest(tester);
    });
  });

  group('narrow phone layout', () {
    testWidgets(
      'the screen renders without exceptions at 384x832 with textScale 1.3',
      (tester) async {
        tester.view.physicalSize = const Size(384, 832);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final pack = buildPack(
          identifier: 'p1',
          name: 'Reaction faces from that very long weekend away',
          stickerCount: 3,
        );
        const report = ValidationReport([
          ValidationIssue(
            code: ValidationCode.noEmojis,
            severity: ValidationSeverity.warning,
            message:
                'Add an emoji so this sticker turns up in WhatsApp search '
                'instead of only inside its own pack',
            stickerId: 'p1-sticker-0',
          ),
          ValidationIssue(
            code: ValidationCode.noEmojis,
            severity: ValidationSeverity.warning,
            message: 'Add an emoji so this sticker turns up in search',
            stickerId: 'p1-sticker-1',
          ),
        ]);

        await _pumpDetail(
          tester,
          pack: pack,
          report: report,
          whatsapp: PackInstallState.notInstalled,
          business: PackInstallState.notInstalled,
          textScaler: const TextScaler.linear(1.3),
        );

        expect(tester.takeException(), isNull);
        expect(find.byType(PackDetailScreen), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Add to WhatsApp'), findsOne);

        await _endTest(tester);
      },
    );

    testWidgets(
      'the sticker sheet preview stays inside 40% of a narrow screen',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          stickers: [buildSticker(id: 'a', sortOrder: 0)],
        );
        await _pumpDetail(
          tester,
          pack: pack,
          textScaler: const TextScaler.linear(1.3),
        );

        await tester.tap(find.byKey(const ValueKey('a')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final preview = find.byKey(const Key('stickerSheetPreview'));
        expect(preview, findsOneWidget);
        final previewSize = tester.getSize(preview);
        expect(previewSize.width, moreOrLessEquals(min(144.0, 320 * 0.4)));
        expect(previewSize.height, moreOrLessEquals(previewSize.width));
        expect(tester.takeException(), isNull);

        await _endTest(tester);
      },
    );
  });
}

/// Opens the AppBar's pack menu and picks 'Delete pack', landing on the
/// confirmation dialog. Finds the menu by tooltip rather than by icon:
/// [PopupMenuButton]'s default icon is platform-dependent.
Future<void> _openDeleteDialog(WidgetTester tester) async {
  await tester.tap(find.byTooltip('More pack actions'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));

  await tester.tap(find.text('Delete pack'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Taps the sticker with [stickerId], asks to remove it, and confirms.
Future<void> _confirmRemoveSticker(
  WidgetTester tester,
  String stickerId,
) async {
  await tester.tap(find.byKey(ValueKey(stickerId)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));

  await tester.ensureVisible(find.widgetWithText(TextButton, 'Remove sticker'));
  await tester.tap(find.widgetWithText(TextButton, 'Remove sticker'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));

  await tester.tap(find.widgetWithText(TextButton, 'Remove'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// [FakePackDao] predates pack deletion and records no `deletePack`, so the
/// delete-pack tests use this local spy instead. Same shape and the same
/// hard rule: a never-queried in-memory database only to satisfy
/// [PackDao]'s constructor, and never a live drift watch stream.
class _SpyPackDao extends PackDao {
  factory _SpyPackDao() {
    final database = AppDatabase(NativeDatabase.memory());
    return _SpyPackDao._(database);
  }

  _SpyPackDao._(this.database) : super(database);

  /// Exposed so tests can `addTearDown(spyDao.database.close)`.
  final AppDatabase database;

  final List<String> deletePackCalls = [];
  final List<DeleteStickerCall> deleteStickerCalls = [];

  @override
  Stream<List<StickerPack>> watchAllPacks() =>
      Stream.value(const <StickerPack>[]);

  @override
  Future<void> deletePack(String identifier) async {
    deletePackCalls.add(identifier);
  }

  @override
  Future<void> deleteSticker(String packIdentifier, String stickerId) async {
    deleteStickerCalls.add((packId: packIdentifier, stickerId: stickerId));
  }
}

/// Records the delete calls the screen makes and never touches disk;
/// [deleteFileError] lets a test prove a failing file delete is swallowed.
class _SpyFileStorage extends FileStorageService {
  _SpyFileStorage({this.deleteFileError})
    : super(rootProvider: () async => Directory.systemTemp);

  final Object? deleteFileError;

  final List<String> deleteFileCalls = [];
  final List<String> deletePackDirectoryCalls = [];
  final List<DeleteStickerCall> deleteEditorAssetsCalls = [];

  @override
  Future<void> deleteFile(String filePath) async {
    deleteFileCalls.add(filePath);
    final error = deleteFileError;
    if (error != null) throw error;
  }

  @override
  Future<void> deletePackDirectory(String packIdentifier) async {
    deletePackDirectoryCalls.add(packIdentifier);
  }

  @override
  Future<void> deleteEditorAssets(
    String packIdentifier,
    String stickerId,
  ) async {
    deleteEditorAssetsCalls.add((packId: packIdentifier, stickerId: stickerId));
  }
}
