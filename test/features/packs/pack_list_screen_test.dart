// Widget tests for PackListScreen: empty/non-empty/error states and
// navigation into a pack's detail screen.
//
// HARD RULES followed here (see .architect/m3-packs-0826/tasks/T5.md):
// - Never a real PackDao watch stream: packListProvider/packDetailProvider
//   are overridden with static streams, and packDaoProvider (when needed)
//   is a FakePackDao built on a never-queried in-memory database.
// - Bounded pumps only, never pumpAndSettle.
// - Every test ends by pumping a SizedBox to flush zero-duration cleanup
//   timers before the framework's pending-timer leak check.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/di.dart';
import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/app/theme_store.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/pack_validator.dart';
import 'package:sticker_forge/features/packs/pack_detail_screen.dart';
import 'package:sticker_forge/features/packs/pack_list_screen.dart';
import 'package:sticker_forge/features/packs/providers.dart';
import 'package:sticker_forge/features/packs/widgets/pack_card.dart';
import 'package:sticker_forge/main.dart';

import 'fakes.dart';

_tempThemeStoreOverride() {
  return themeStoreProvider.overrideWithValue(
    ThemeStore(rootProvider: Directory.systemTemp.createTemp),
  );
}

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

/// `StickerForgeApp` routes through the app's single global `appRouter`
/// singleton (see lib/app/router.dart), so a test that navigates it away
/// from '/' leaves that location for the next test in this same file/isolate
/// to inherit. Called before `_endTest` in every test that pumps
/// `StickerForgeApp` so later tests always start from a clean '/'.
Future<void> _resetGlobalRouterToRoot(WidgetTester tester) async {
  final context = tester.element(find.byType(Scaffold).first);
  GoRouter.of(context).go('/');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets(
    'shows the empty state with a single button and no FAB when there are no packs',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            _tempThemeStoreOverride(),
            packListProvider.overrideWith(
              (ref) => Stream.value(const <StickerPack>[]),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const PackListScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Headline text and the button's label share the same copy.
      expect(find.text('Make your first sticker'), findsNWidgets(2));
      expect(
        find.widgetWithText(FilledButton, 'Make your first sticker'),
        findsOneWidget,
      );
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byKey(packListThemeToggle), findsOneWidget);
      expect(find.byKey(packListPackLimitBanner), findsNothing);

      await _endTest(tester);
    },
  );

  testWidgets(
    'shows a grid of pack cards with correct names and count labels, and a FAB',
    (tester) async {
      final packs = [
        buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0),
        buildPack(identifier: 'p2', name: 'Dogs', stickerCount: 1),
        buildPack(identifier: 'p3', name: 'Birds', stickerCount: 4),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            _tempThemeStoreOverride(),
            packListProvider.overrideWith((ref) => Stream.value(packs)),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const PackListScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PackCard), findsNWidgets(3));
      expect(find.text('Cats'), findsOneWidget);
      expect(find.text('Empty'), findsOneWidget);
      expect(find.text('Dogs'), findsOneWidget);
      expect(find.text('1 sticker'), findsOneWidget);
      expect(find.text('Birds'), findsOneWidget);
      expect(find.text('4 stickers'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.byKey(packListThemeToggle), findsOneWidget);
      expect(find.byKey(packListPackLimitBanner), findsNothing);

      await _endTest(tester);
    },
  );

  testWidgets(
    'shows the error state with a retry action when the pack stream errors',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          // Riverpod 3 retries a failed provider by default (up to 10
          // times with backoff); disabled here so the stream error settles
          // into AsyncError within a single bounded pump instead of sitting
          // in a "loading, retrying" limbo.
          retry: (retryCount, error) => null,
          overrides: [
            _tempThemeStoreOverride(),
            packListProvider.overrideWith(
              (ref) => Stream<List<StickerPack>>.error('boom'),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const PackListScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Something broke loading your packs'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
      expect(find.byKey(packListThemeToggle), findsOneWidget);

      await _endTest(tester);
    },
  );

  testWidgets(
    'pack grid uses substantial single-column tiles at 320px and textScale 1.3',
    (tester) async {
      tester.view.physicalSize = const Size(320, 832);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final packs = [
        buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0),
        buildPack(identifier: 'p2', name: 'Dogs', stickerCount: 1),
        buildPack(identifier: 'p3', name: 'Birds', stickerCount: 4),
        buildPack(identifier: 'p4', name: 'Fish', stickerCount: 2),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            _tempThemeStoreOverride(),
            packListProvider.overrideWith((ref) => Stream.value(packs)),
          ],
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 832),
              textScaler: TextScaler.linear(1.3),
            ),
            child: MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: const PackListScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PackCard), findsWidgets);

      final cardFinder = find.byType(PackCard);
      final tops = List.generate(
        cardFinder.evaluate().length,
        (index) => tester.getTopLeft(cardFinder.at(index)).dy,
      );
      final hasSharedRow = tops.any(
        (top) => tops.where((other) => (other - top).abs() < 1.0).length >= 2,
      );
      expect(hasSharedRow, isFalse);

      await _endTest(tester);
    },
  );

  testWidgets(
    'shows the theme toggle on the loading state with no pack-limit banner',
    (tester) async {
      final controller = StreamController<List<StickerPack>>();
      addTearDown(controller.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            _tempThemeStoreOverride(),
            packListProvider.overrideWith((ref) => controller.stream),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const PackListScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byKey(packListThemeToggle), findsOneWidget);
      expect(find.byKey(packListPackLimitBanner), findsNothing);

      await _endTest(tester);
    },
  );

  testWidgets('theme toggle cycles system to light to dark', (tester) async {
    final container = ProviderContainer(
      overrides: [
        _tempThemeStoreOverride(),
        packListProvider.overrideWith(
          (ref) => Stream.value(const <StickerPack>[]),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const PackListScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(container.read(themeModeProvider), ThemeMode.system);
    expect(find.byIcon(Icons.brightness_auto), findsOneWidget);
    expect(find.byTooltip('Theme: system'), findsOneWidget);

    await tester.tap(find.byKey(packListThemeToggle));
    await tester.pump();

    expect(container.read(themeModeProvider), ThemeMode.light);
    expect(find.byIcon(Icons.light_mode), findsOneWidget);
    expect(find.byTooltip('Theme: light'), findsOneWidget);

    await tester.tap(find.byKey(packListThemeToggle));
    await tester.pump();

    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(find.byIcon(Icons.dark_mode), findsOneWidget);
    expect(find.byTooltip('Theme: dark'), findsOneWidget);

    await _endTest(tester);
  });

  testWidgets('shows the pack-limit banner and FAB when there are 10 packs', (
    tester,
  ) async {
    final packs = List.generate(10, (i) => buildPack(identifier: 'p$i'));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          _tempThemeStoreOverride(),
          packListProvider.overrideWith((ref) => Stream.value(packs)),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const PackListScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(packListPackLimitBanner), findsOneWidget);
    expect(
      find.text(
        'WhatsApp suggests at most 10 packs in one app — you can still add more.',
      ),
      findsOneWidget,
    );
    expect(find.byType(FloatingActionButton), findsOneWidget);
    expect(find.byKey(packListThemeToggle), findsOneWidget);

    await _endTest(tester);
  });

  testWidgets('tapping a pack card navigates to its detail screen', (
    tester,
  ) async {
    final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
    final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
    addTearDown(fakeDao.database.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          _tempThemeStoreOverride(),
          packDaoProvider.overrideWithValue(fakeDao),
          packListProvider.overrideWith((ref) => Stream.value([pack])),
          packDetailProvider.overrideWith((ref, id) => Stream.value(pack)),
          packValidationProvider.overrideWith(
            (ref, id) =>
                Future.value(const ValidationReport(<ValidationIssue>[])),
          ),
        ],
        child: const StickerForgeApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.byType(PackCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(PackDetailScreen), findsOneWidget);

    await _resetGlobalRouterToRoot(tester);
    await _endTest(tester);
  });

  testWidgets(
    'search matches names and publishers, clears, and keeps source packs',
    (tester) async {
      final packs = [
        buildPack(identifier: 'p1', name: 'Cats', publisher: 'Acme'),
        buildPack(identifier: 'p2', name: 'Dogs', publisher: 'Studio'),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            _tempThemeStoreOverride(),
            packListProvider.overrideWith((ref) => Stream.value(packs)),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const PackListScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField), 'cAt');
      await tester.pump();
      expect(find.text('Cats'), findsOneWidget);
      expect(find.text('Dogs'), findsNothing);
      await tester.enterText(find.byType(TextField), 'studio');
      await tester.pump();
      expect(find.text('Dogs'), findsOneWidget);
      expect(find.text('Cats'), findsNothing);
      await tester.enterText(find.byType(TextField), 'missing');
      await tester.pump();
      expect(find.textContaining('No packs found'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(find.byType(PackCard), findsNWidgets(2));
      expect(packs, hasLength(2));
      await _endTest(tester);
    },
  );

  testWidgets('visible overflow opens delete action without opening pack', (
    tester,
  ) async {
    final pack = buildPack(identifier: 'p1', name: 'Cats');
    final dao = FakePackDao(packsStream: Stream.value([pack]));
    addTearDown(dao.database.close);
    await _pumpList(tester, pack: pack, dao: dao);
    await tester.tap(find.byTooltip('More options for Cats'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Delete pack'), findsOneWidget);
    expect(dao.deletePackCalls, isEmpty);
    await _endTest(tester);
  });

  group('long-press delete', () {
    testWidgets(
      'long-pressing a pack card opens a menu and does not open the pack',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 0);
        final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
        addTearDown(fakeDao.database.close);

        await _pumpList(tester, pack: pack, dao: fakeDao);

        await tester.longPress(find.byType(PackCard));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Delete pack'), findsOneWidget);
        expect(find.byType(PackDetailScreen), findsNothing);
        expect(fakeDao.deletePackCalls, isEmpty);

        await _endTest(tester);
      },
    );

    testWidgets(
      'Delete pack asks first, then drops the row and the pack directory '
      'and stays on the list',
      (tester) async {
        final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
        final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
        addTearDown(fakeDao.database.close);
        final storage = _SpyFileStorage();

        await _pumpList(tester, pack: pack, dao: fakeDao, storage: storage);

        await _openDeleteDialog(tester);

        expect(find.text('Delete "Cats"?'), findsOneWidget);
        expect(find.textContaining('WhatsApp keeps its copy'), findsOneWidget);

        await tester.tap(find.widgetWithText(TextButton, 'Delete'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeDao.deletePackCalls, ['p1']);
        expect(storage.deletePackDirectoryCalls, ['p1']);
        expect(find.byType(PackDetailScreen), findsNothing);
        expect(find.byType(PackListScreen), findsOneWidget);

        await _endTest(tester);
      },
    );

    testWidgets('cancelling the confirm dialog deletes nothing', (
      tester,
    ) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
      final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
      addTearDown(fakeDao.database.close);
      final storage = _SpyFileStorage();

      await _pumpList(tester, pack: pack, dao: fakeDao, storage: storage);

      await _openDeleteDialog(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(fakeDao.deletePackCalls, isEmpty);
      expect(storage.deletePackDirectoryCalls, isEmpty);
      expect(find.byType(PackListScreen), findsOneWidget);

      await _endTest(tester);
    });

    testWidgets('dismissing the menu deletes nothing', (tester) async {
      final pack = buildPack(identifier: 'p1', name: 'Cats', stickerCount: 3);
      final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
      addTearDown(fakeDao.database.close);
      final storage = _SpyFileStorage();

      await _pumpList(tester, pack: pack, dao: fakeDao, storage: storage);

      await tester.longPress(find.byType(PackCard));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tapAt(const Offset(8, 8));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Delete pack'), findsNothing);
      expect(fakeDao.deletePackCalls, isEmpty);
      expect(storage.deletePackDirectoryCalls, isEmpty);

      await _endTest(tester);
    });
  });
}

Future<void> _pumpList(
  WidgetTester tester, {
  required StickerPack pack,
  required FakePackDao dao,
  _SpyFileStorage? storage,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        _tempThemeStoreOverride(),
        packDaoProvider.overrideWithValue(dao),
        packListProvider.overrideWith((ref) => Stream.value([pack])),
        if (storage != null)
          fileStorageServiceProvider.overrideWithValue(storage),
      ],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: const PackListScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Long-presses the first pack card, picks 'Delete pack', and lands on the
/// confirmation dialog.
Future<void> _openDeleteDialog(WidgetTester tester) async {
  await tester.longPress(find.byType(PackCard));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));

  await tester.tap(find.text('Delete pack'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Records pack-directory deletes and never touches disk.
class _SpyFileStorage extends FileStorageService {
  _SpyFileStorage() : super(rootProvider: () async => Directory.systemTemp);

  final List<String> deletePackDirectoryCalls = [];

  @override
  Future<void> deletePackDirectory(String packIdentifier) async {
    deletePackDirectoryCalls.add(packIdentifier);
  }
}
