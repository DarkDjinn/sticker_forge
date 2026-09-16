// Widget tests for PackMetadataScreen: create-mode validation/submission and
// edit-mode prefill/save.
//
// HARD RULES followed here (see .architect/m3-packs-0826/tasks/T5.md):
// - packDaoProvider is always a FakePackDao built on a never-queried
//   in-memory database, closed in addTearDown — no real drift stream.
// - Bounded pumps only, never pumpAndSettle.
// - Tests that need go_router (create/edit submissions that navigate)
//   pump the full StickerForgeApp; the pure-validation test does not
//   navigate, so it pumps the screen directly.
// - Every test ends by pumping a SizedBox to flush zero-duration cleanup
//   timers before the framework's pending-timer leak check.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;

import 'package:sticker_forge/app/di.dart';
import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/domain/pack_validator.dart';
import 'package:sticker_forge/features/packs/pack_list_screen.dart';
import 'package:sticker_forge/features/packs/pack_metadata_screen.dart';
import 'package:sticker_forge/features/packs/providers.dart';
import 'package:sticker_forge/features/packs/widgets/tray_crop_sheet.dart';
import 'package:sticker_forge/main.dart';

import 'fakes.dart';

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

/// Real-event-loop turns interleaved with pumps until [ready] holds. The
/// engine finishes codec work during runAsync; widget `await` continuations
/// only run when a pump flushes microtasks (same pattern as tray_crop_sheet_test).
Future<void> _settle(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100 && !ready(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump();
  }
  if (!ready()) {
    fail('the tray crop sheet never reached the state this test waits for');
  }
}

Uint8List _solidPng64() {
  final image = img.Image(width: 64, height: 64);
  img.fill(image, color: img.ColorRgba8(200, 40, 40, 255));
  return Uint8List.fromList(img.encodePng(image));
}

Future<void> _confirmTrayCrop(WidgetTester tester) async {
  expect(find.byKey(packMetadataTrayCropSheet), findsOneWidget);
  await _settle(
    tester,
    () =>
        tester
            .widget<FilledButton>(find.byKey(packMetadataTrayCropConfirm))
            .onPressed !=
        null,
  );
  await tester.tap(find.byKey(packMetadataTrayCropConfirm));
  await _settle(
    tester,
    () => find.byKey(packMetadataTrayCropSheet).evaluate().isEmpty,
  );
}

Future<void> _cancelTrayCrop(WidgetTester tester) async {
  expect(find.byKey(packMetadataTrayCropSheet), findsOneWidget);
  await tester.tap(find.byKey(packMetadataTrayCropCancel));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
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

Future<void> _openLinks(WidgetTester tester) async {
  final tile = tester.widget<ExpansionTile>(find.byType(ExpansionTile));
  if (!tile.controller!.isExpanded) {
    await tester.ensureVisible(find.text('Publisher links'));
    await tester.pump();
    await tester.tap(find.text('Publisher links'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _enterText(
  WidgetTester tester,
  Finder finder,
  String value,
) async {
  if (finder.evaluate().isEmpty) await _openLinks(tester);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, value);
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets(
    'collapsed optional fields retain values and reveal errors on submit',
    (tester) async {
      final dao = FakePackDao();
      addTearDown(dao.database.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [packDaoProvider.overrideWithValue(dao)],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const PackMetadataScreen(),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(packMetadataEmailField), findsNothing);
      await _enterText(tester, find.byKey(packMetadataNameField), 'Cats');
      await _enterText(
        tester,
        find.byKey(packMetadataPublisherField),
        'Studio',
      );
      await _enterText(tester, find.byKey(packMetadataEmailField), 'invalid');
      await tester.ensureVisible(find.text('Publisher links'));
      await tester.pump();
      await tester.tap(find.text('Publisher links'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(packMetadataEmailField), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester
            .widget<ExpansionTile>(find.byType(ExpansionTile))
            .controller!
            .isExpanded,
        isTrue,
      );
      expect(
        find.text('Publisher email must look like name@example.com'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(packMetadataEmailField))
            .controller!
            .text,
        'invalid',
      );
      expect(dao.createPackCalls, isEmpty);
      await _endTest(tester);
    },
  );

  for (final width in [320.0, 768.0, 1440.0]) {
    testWidgets('metadata fits ${width}px with large text and keyboard', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.5),
                viewInsets: const EdgeInsets.only(bottom: 280),
              ),
              child: child!,
            ),
            home: const PackMetadataScreen(),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final button = find.widgetWithText(FilledButton, 'Create pack');
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.getBottomRight(button).dy, lessThanOrEqualTo(620));
      await _openLinks(tester);
      await tester.ensureVisible(find.byKey(packMetadataAppStoreField));
      await tester.pump();
      expect(
        find.byKey(packMetadataAppStoreField).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _endTest(tester);
    });
  }

  group('create mode', () {
    testWidgets(
      'an empty submit shows both inline errors, does not call createPack, and has no tray section',
      (tester) async {
        final fakeDao = FakePackDao();
        addTearDown(fakeDao.database.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [packDaoProvider.overrideWithValue(fakeDao)],
            child: MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: const PackMetadataScreen(),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Add icon'), findsOneWidget);
        expect(find.text('Change icon'), findsNothing);
        expect(find.byKey(packMetadataNameField), findsOneWidget);
        expect(find.byKey(packMetadataPublisherField), findsOneWidget);
        expect(find.text('Name *'), findsOneWidget);
        expect(find.text('Publisher *'), findsOneWidget);
        await _openLinks(tester);
        expect(find.text('Email'), findsOneWidget);
        expect(find.text('Website'), findsOneWidget);
        expect(find.text('Privacy policy'), findsOneWidget);
        expect(find.text('License agreement'), findsOneWidget);
        expect(find.text('Play Store'), findsOneWidget);
        expect(find.text('App Store'), findsOneWidget);
        expect(find.textContaining('Email *'), findsNothing);
        expect(find.textContaining('Website *'), findsNothing);
        expect(find.byKey(packMetadataEmailField), findsOneWidget);
        expect(find.byKey(packMetadataWebsiteField), findsOneWidget);
        expect(find.byKey(packMetadataPrivacyField), findsOneWidget);
        expect(find.byKey(packMetadataLicenseField), findsOneWidget);
        expect(find.byKey(packMetadataPlayStoreField), findsOneWidget);
        expect(find.byKey(packMetadataAppStoreField), findsOneWidget);

        EditableText editableUnder(Key key) {
          return tester.widget<EditableText>(
            find.descendant(
              of: find.byKey(key),
              matching: find.byType(EditableText),
            ),
          );
        }

        final emailField = editableUnder(packMetadataEmailField);
        expect(emailField.keyboardType, TextInputType.emailAddress);
        expect(emailField.textInputAction, TextInputAction.next);
        final websiteField = editableUnder(packMetadataWebsiteField);
        expect(websiteField.keyboardType, TextInputType.url);
        expect(websiteField.textInputAction, TextInputAction.next);
        final privacyField = editableUnder(packMetadataPrivacyField);
        expect(privacyField.keyboardType, TextInputType.url);
        expect(privacyField.textInputAction, TextInputAction.next);
        final licenseField = editableUnder(packMetadataLicenseField);
        expect(licenseField.keyboardType, TextInputType.url);
        expect(licenseField.textInputAction, TextInputAction.next);
        final playStoreField = editableUnder(packMetadataPlayStoreField);
        expect(playStoreField.keyboardType, TextInputType.url);
        expect(playStoreField.textInputAction, TextInputAction.next);
        final appStoreField = editableUnder(packMetadataAppStoreField);
        expect(appStoreField.keyboardType, TextInputType.url);
        expect(appStoreField.textInputAction, TextInputAction.done);
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: find.byType(TextFormField).at(1),
                  matching: find.byType(EditableText),
                ),
              )
              .textInputAction,
          TextInputAction.next,
        );

        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Give this pack a name'), findsOneWidget);
        expect(find.text('Add a publisher name'), findsOneWidget);
        expect(fakeDao.createPackCalls, isEmpty);

        await _endTest(tester);
      },
    );

    testWidgets(
      'a valid submit calls createPack exactly once with trimmed values and a non-empty identifier',
      (tester) async {
        final fakeDao = FakePackDao();
        addTearDown(fakeDao.database.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [packDaoProvider.overrideWithValue(fakeDao)],
            child: const StickerForgeApp(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Empty pack list (the fake DAO's default stream) puts the list
        // screen in its empty state, whose button also opens the create
        // screen — reaching it this way exercises the real 'packCreate'
        // route, which the screen needs for its post-submit navigation.
        await tester.tap(
          find.widgetWithText(FilledButton, 'Make your first sticker'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(PackMetadataScreen), findsOneWidget);

        await _enterText(tester, find.byType(TextFormField).at(0), '  Cats  ');
        await _enterText(tester, find.byType(TextFormField).at(1), '  Acme  ');
        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeDao.createPackCalls, hasLength(1));
        final created = fakeDao.createPackCalls.single;
        expect(created.name, 'Cats');
        expect(created.publisher, 'Acme');
        expect(created.identifier, isNotEmpty);
        expect(created.isAnimated, isFalse);
        expect(created.trayImagePath, isEmpty);
        expect(created.publisherEmail, isNull);
        expect(created.publisherWebsite, isNull);
        expect(created.privacyPolicyWebsite, isNull);
        expect(created.licenseAgreementWebsite, isNull);
        expect(created.playStoreLink, isNull);
        expect(created.iosAppStoreLink, isNull);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets(
      'picking an icon on create generates the tray after the pack exists',
      (tester) async {
        final fakeDao = FakePackDao();
        addTearDown(fakeDao.database.close);
        final trayBytes = _solidPng64();
        final imagePick = FakeImagePickService(bytesToReturn: trayBytes);
        final importService = FakeStickerImportService(
          trayPathResult: '/tmp/tray.webp',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              packDaoProvider.overrideWithValue(fakeDao),
              imagePickServiceProvider.overrideWithValue(imagePick),
              stickerImportServiceProvider.overrideWithValue(importService),
            ],
            child: const StickerForgeApp(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        await tester.tap(
          find.widgetWithText(FilledButton, 'Make your first sticker'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Add icon'), findsOneWidget);
        await tester.tap(find.text('Add icon'));
        await tester.pump();
        await tester.pump();

        expect(imagePick.pickCount, 1);
        await _confirmTrayCrop(tester);
        expect(find.text('Change icon'), findsOneWidget);

        await _enterText(tester, find.byType(TextFormField).at(0), 'Cats');
        await _enterText(tester, find.byType(TextFormField).at(1), 'Acme');
        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeDao.createPackCalls, hasLength(1));
        expect(importService.trayCalls, hasLength(1));
        expect(importService.trayCalls.single, isNotEmpty);
        expect(fakeDao.updatePackMetadataCalls, hasLength(1));
        final trayCall = fakeDao.updatePackMetadataCalls.single;
        expect(trayCall.trayImagePath, '/tmp/tray.webp');
        expect(trayCall.publisherEmail, isNull);
        expect(trayCall.publisherWebsite, isNull);
        expect(trayCall.privacyPolicyWebsite, isNull);
        expect(trayCall.licenseAgreementWebsite, isNull);
        expect(trayCall.playStoreLink, isNull);
        expect(trayCall.iosAppStoreLink, isNull);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets(
      'a valid submit with filled links calls createPack once with trimmed '
      'values and a non-empty identifier',
      (tester) async {
        final fakeDao = FakePackDao();
        addTearDown(fakeDao.database.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [packDaoProvider.overrideWithValue(fakeDao)],
            child: const StickerForgeApp(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        await tester.tap(
          find.widgetWithText(FilledButton, 'Make your first sticker'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(PackMetadataScreen), findsOneWidget);

        await _enterText(tester, find.byType(TextFormField).at(0), '  Cats  ');
        await _enterText(tester, find.byType(TextFormField).at(1), '  Acme  ');
        await _enterText(
          tester,
          find.byKey(packMetadataEmailField),
          '  me@example.com  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataWebsiteField),
          '  https://example.com  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataPrivacyField),
          '  https://example.com/privacy  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataLicenseField),
          '  https://example.com/license  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataPlayStoreField),
          '  https://play.google.com/store/apps/details?id=x  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataAppStoreField),
          '  https://apps.apple.com/app/id1  ',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeDao.createPackCalls, hasLength(1));
        final created = fakeDao.createPackCalls.single;
        expect(created.name, 'Cats');
        expect(created.publisher, 'Acme');
        expect(created.identifier, isNotEmpty);
        expect(created.publisherEmail, 'me@example.com');
        expect(created.publisherWebsite, 'https://example.com');
        expect(created.privacyPolicyWebsite, 'https://example.com/privacy');
        expect(created.licenseAgreementWebsite, 'https://example.com/license');
        expect(
          created.playStoreLink,
          'https://play.google.com/store/apps/details?id=x',
        );
        expect(created.iosAppStoreLink, 'https://apps.apple.com/app/id1');

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets(
      'an invalid email or non-http website blocks submit and does not '
      'call createPack',
      (tester) async {
        final fakeDao = FakePackDao();
        addTearDown(fakeDao.database.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [packDaoProvider.overrideWithValue(fakeDao)],
            child: MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: const PackMetadataScreen(),
            ),
          ),
        );
        await tester.pump();

        await _enterText(tester, find.byType(TextFormField).at(0), 'Cats');
        await _enterText(tester, find.byType(TextFormField).at(1), 'Acme');
        await _enterText(
          tester,
          find.byKey(packMetadataEmailField),
          'not-an-email',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.text('Publisher email must look like name@example.com'),
          findsOneWidget,
        );
        expect(fakeDao.createPackCalls, isEmpty);

        await _enterText(
          tester,
          find.byKey(packMetadataEmailField),
          'me@example.com',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataWebsiteField),
          'example.com',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.text('Website must start with http:// or https://'),
          findsOneWidget,
        );
        expect(fakeDao.createPackCalls, isEmpty);

        await _enterText(
          tester,
          find.byKey(packMetadataWebsiteField),
          'https://example.com',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataPrivacyField),
          'ftp://example.com/privacy',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.text('Website must start with http:// or https://'),
          findsOneWidget,
        );
        expect(fakeDao.createPackCalls, isEmpty);

        await _enterText(
          tester,
          find.byKey(packMetadataPrivacyField),
          'https://example.com/privacy',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataLicenseField),
          'ftp://example.com/license',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.text('Website must start with http:// or https://'),
          findsOneWidget,
        );
        expect(fakeDao.createPackCalls, isEmpty);

        await _enterText(
          tester,
          find.byKey(packMetadataLicenseField),
          'https://example.com/license',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataPlayStoreField),
          'ftp://play.example.com',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.text('Website must start with http:// or https://'),
          findsOneWidget,
        );
        expect(fakeDao.createPackCalls, isEmpty);

        await _enterText(
          tester,
          find.byKey(packMetadataPlayStoreField),
          'https://play.google.com/store/apps/details?id=x',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataAppStoreField),
          'ftp://apps.example.com',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.text('Website must start with http:// or https://'),
          findsOneWidget,
        );
        expect(fakeDao.createPackCalls, isEmpty);

        await _endTest(tester);
      },
    );

    testWidgets(
      'the animated pack switch defaults off, is labeled for sentence-case '
      'copy, and flipping it before submit creates the pack as animated',
      (tester) async {
        final fakeDao = FakePackDao();
        addTearDown(fakeDao.database.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [packDaoProvider.overrideWithValue(fakeDao)],
            child: const StickerForgeApp(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Reached the same way as the plain create-flow test above: the
        // list screen's empty-state button opens the real 'packCreate'
        // route, which _submit needs for its post-submit navigation.
        await tester.tap(
          find.widgetWithText(FilledButton, 'Make your first sticker'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(PackMetadataScreen), findsOneWidget);

        final switchTile = find.byType(SwitchListTile);
        expect(switchTile, findsOneWidget);
        expect(tester.widget<SwitchListTile>(switchTile).value, isFalse);
        expect(find.text('Animated pack'), findsOneWidget);
        expect(
          find.text(
            "WhatsApp packs are all-static or all-animated — this can't be "
            "changed after the pack is created.",
          ),
          findsOneWidget,
        );

        try {
          await tester.tap(find.text('Animated pack'));
          await tester.pump();

          expect(tester.widget<SwitchListTile>(switchTile).value, isTrue);

          await _enterText(tester, find.byType(TextFormField).at(0), 'Gifs');
          await _enterText(tester, find.byType(TextFormField).at(1), 'Acme');
          await tester.tap(find.widgetWithText(FilledButton, 'Create pack'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          expect(fakeDao.createPackCalls, hasLength(1));
          expect(fakeDao.createPackCalls.single.isAnimated, isTrue);
        } finally {
          await _resetGlobalRouterToRoot(tester);
        }
        await _endTest(tester);
      },
    );

    testWidgets(
      'the create form renders without exceptions on a narrow phone with '
      'large text',
      (tester) async {
        final fakeDao = FakePackDao();
        addTearDown(fakeDao.database.close);

        tester.view.physicalSize = const Size(384, 832);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [packDaoProvider.overrideWithValue(fakeDao)],
            child: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: MaterialApp(
                theme: buildAppTheme(Brightness.light),
                home: const PackMetadataScreen(),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Animated pack'), findsOneWidget);
        expect(
          find.text(
            "WhatsApp packs are all-static or all-animated — this can't be "
            "changed after the pack is created.",
          ),
          findsOneWidget,
        );

        await _endTest(tester);
      },
    );
  });

  group('edit mode', () {
    testWidgets(
      'fields are prefilled from the pack, the tray section is visible, and saving calls updatePackMetadata with trimmed values',
      (tester) async {
        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          publisher: 'Old Co',
          stickerCount: 3,
        );
        final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
        addTearDown(fakeDao.database.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              packDaoProvider.overrideWithValue(fakeDao),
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
        await _resetGlobalRouterToRoot(tester);

        final listContext = tester.element(find.byType(PackListScreen));
        GoRouter.of(listContext)
            .pushNamed('packEdit', pathParameters: {'id': pack.identifier});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(PackMetadataScreen), findsOneWidget);
        expect(find.text('Add icon'), findsOneWidget);
        expect(find.byType(SwitchListTile), findsNothing);
        expect(find.text('Animated pack'), findsNothing);
        expect(
          tester
              .widget<TextFormField>(find.byType(TextFormField).at(0))
              .controller!
              .text,
          'Cats',
        );
        expect(
          tester
              .widget<TextFormField>(find.byType(TextFormField).at(1))
              .controller!
              .text,
          'Old Co',
        );

        await _enterText(
          tester,
          find.byType(TextFormField).at(0),
          '  New Cats  ',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeDao.updatePackMetadataCalls, hasLength(1));
        final call = fakeDao.updatePackMetadataCalls.single;
        expect(call.packId, pack.identifier);
        expect(call.name, 'New Cats');
        expect(call.publisher, 'Old Co');
        expect(call.publisherEmail, '');
        expect(call.publisherWebsite, '');
        expect(call.privacyPolicyWebsite, '');
        expect(call.licenseAgreementWebsite, '');
        expect(call.playStoreLink, '');
        expect(call.iosAppStoreLink, '');

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets(
      'link fields are prefilled from the pack, and saving passes the '
      'three trimmed link args',
      (tester) async {
        final pack =
            buildPack(
              identifier: 'p1',
              name: 'Cats',
              publisher: 'Old Co',
              stickerCount: 3,
            ).copyWith(
              publisherEmail: 'old@example.com',
              publisherWebsite: 'https://old.example',
              privacyPolicyWebsite: 'https://old.example/privacy',
              licenseAgreementWebsite: 'https://old.example/license',
              playStoreLink: 'https://old.example/play',
              iosAppStoreLink: 'https://old.example/ios',
            );
        final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
        addTearDown(fakeDao.database.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              packDaoProvider.overrideWithValue(fakeDao),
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
        await _resetGlobalRouterToRoot(tester);

        final listContext = tester.element(find.byType(PackListScreen));
        GoRouter.of(listContext)
            .pushNamed('packEdit', pathParameters: {'id': pack.identifier});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(PackMetadataScreen), findsOneWidget);
        await _openLinks(tester);
        expect(find.text('Email'), findsOneWidget);
        expect(find.text('Website'), findsOneWidget);
        expect(find.text('Privacy policy'), findsOneWidget);
        expect(find.text('License agreement'), findsOneWidget);
        expect(find.text('Play Store'), findsOneWidget);
        expect(find.text('App Store'), findsOneWidget);
        expect(
          tester
              .widget<TextFormField>(find.byKey(packMetadataEmailField))
              .controller!
              .text,
          'old@example.com',
        );
        expect(
          tester
              .widget<TextFormField>(find.byKey(packMetadataWebsiteField))
              .controller!
              .text,
          'https://old.example',
        );
        expect(
          tester
              .widget<TextFormField>(find.byKey(packMetadataPrivacyField))
              .controller!
              .text,
          'https://old.example/privacy',
        );
        expect(
          tester
              .widget<TextFormField>(find.byKey(packMetadataLicenseField))
              .controller!
              .text,
          'https://old.example/license',
        );
        expect(
          tester
              .widget<TextFormField>(find.byKey(packMetadataPlayStoreField))
              .controller!
              .text,
          'https://old.example/play',
        );
        expect(
          tester
              .widget<TextFormField>(find.byKey(packMetadataAppStoreField))
              .controller!
              .text,
          'https://old.example/ios',
        );

        await _enterText(
          tester,
          find.byKey(packMetadataEmailField),
          '  me@example.com  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataWebsiteField),
          '  https://example.com  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataPrivacyField),
          '  https://example.com/privacy  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataLicenseField),
          '  https://example.com/license  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataPlayStoreField),
          '  https://play.google.com/store/apps/details?id=x  ',
        );
        await _enterText(
          tester,
          find.byKey(packMetadataAppStoreField),
          '  https://apps.apple.com/app/id1  ',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(fakeDao.updatePackMetadataCalls, hasLength(1));
        final call = fakeDao.updatePackMetadataCalls.single;
        expect(call.packId, pack.identifier);
        expect(call.name, 'Cats');
        expect(call.publisher, 'Old Co');
        expect(call.publisherEmail, 'me@example.com');
        expect(call.publisherWebsite, 'https://example.com');
        expect(call.privacyPolicyWebsite, 'https://example.com/privacy');
        expect(call.licenseAgreementWebsite, 'https://example.com/license');
        expect(
          call.playStoreLink,
          'https://play.google.com/store/apps/details?id=x',
        );
        expect(call.iosAppStoreLink, 'https://apps.apple.com/app/id1');

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets('an invalid email or non-http website blocks save and does not '
        'call updatePackMetadata', (tester) async {
      final pack = buildPack(
        identifier: 'p1',
        name: 'Cats',
        publisher: 'Old Co',
        stickerCount: 3,
      );
      final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
      addTearDown(fakeDao.database.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            packDaoProvider.overrideWithValue(fakeDao),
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
      await _resetGlobalRouterToRoot(tester);

      final listContext = tester.element(find.byType(PackListScreen));
      GoRouter.of(listContext)
          .pushNamed('packEdit', pathParameters: {'id': pack.identifier});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PackMetadataScreen), findsOneWidget);

      await _enterText(
        tester,
        find.byKey(packMetadataEmailField),
        'not-an-email',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Publisher email must look like name@example.com'),
        findsOneWidget,
      );
      expect(fakeDao.updatePackMetadataCalls, isEmpty);

      await _enterText(tester, find.byKey(packMetadataEmailField), '');
      await _enterText(
        tester,
        find.byKey(packMetadataWebsiteField),
        'example.com',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Website must start with http:// or https://'),
        findsOneWidget,
      );
      expect(fakeDao.updatePackMetadataCalls, isEmpty);

      await _enterText(tester, find.byKey(packMetadataWebsiteField), '');
      await _enterText(
        tester,
        find.byKey(packMetadataLicenseField),
        'ftp://example.com/license',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Website must start with http:// or https://'),
        findsOneWidget,
      );
      expect(fakeDao.updatePackMetadataCalls, isEmpty);

      await _enterText(tester, find.byKey(packMetadataLicenseField), '');
      await _enterText(
        tester,
        find.byKey(packMetadataPlayStoreField),
        'ftp://play.example.com',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Website must start with http:// or https://'),
        findsOneWidget,
      );
      expect(fakeDao.updatePackMetadataCalls, isEmpty);

      await _enterText(tester, find.byKey(packMetadataPlayStoreField), '');
      await _enterText(
        tester,
        find.byKey(packMetadataAppStoreField),
        'ftp://apps.example.com',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Website must start with http:// or https://'),
        findsOneWidget,
      );
      expect(fakeDao.updatePackMetadataCalls, isEmpty);

      await _resetGlobalRouterToRoot(tester);
      await _endTest(tester);
    });

    testWidgets(
      'changing the tray icon omits the link args on updatePackMetadata',
      (tester) async {
        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          publisher: 'Old Co',
          stickerCount: 3,
        );
        final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
        addTearDown(fakeDao.database.close);
        final trayBytes = _solidPng64();
        final imagePick = FakeImagePickService(bytesToReturn: trayBytes);
        final importService = FakeStickerImportService(
          trayPathResult: '/tmp/tray.webp',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              packDaoProvider.overrideWithValue(fakeDao),
              packDetailProvider.overrideWith((ref, id) => Stream.value(pack)),
              packValidationProvider.overrideWith(
                (ref, id) =>
                    Future.value(const ValidationReport(<ValidationIssue>[])),
              ),
              imagePickServiceProvider.overrideWithValue(imagePick),
              stickerImportServiceProvider.overrideWithValue(importService),
            ],
            child: const StickerForgeApp(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await _resetGlobalRouterToRoot(tester);

        final listContext = tester.element(find.byType(PackListScreen));
        GoRouter.of(listContext)
            .pushNamed('packEdit', pathParameters: {'id': pack.identifier});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Add icon'), findsOneWidget);
        await tester.tap(find.text('Add icon'));
        await tester.pump();
        await tester.pump();

        await _confirmTrayCrop(tester);
        expect(importService.trayCalls, hasLength(1));
        expect(importService.trayCalls.single, isNotEmpty);
        expect(fakeDao.updatePackMetadataCalls, hasLength(1));
        final call = fakeDao.updatePackMetadataCalls.single;
        expect(call.packId, pack.identifier);
        expect(call.trayImagePath, '/tmp/tray.webp');
        expect(call.name, isNull);
        expect(call.publisher, isNull);
        expect(call.publisherEmail, isNull);
        expect(call.publisherWebsite, isNull);
        expect(call.privacyPolicyWebsite, isNull);
        expect(call.licenseAgreementWebsite, isNull);
        expect(call.playStoreLink, isNull);
        expect(call.iosAppStoreLink, isNull);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets(
      'cancelling the tray crop does not call generateTrayFromImage',
      (tester) async {
        final pack = buildPack(
          identifier: 'p1',
          name: 'Cats',
          publisher: 'Old Co',
          stickerCount: 3,
        );
        final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
        addTearDown(fakeDao.database.close);
        final imagePick = FakeImagePickService(bytesToReturn: _solidPng64());
        final importService = FakeStickerImportService(
          trayPathResult: '/tmp/tray.webp',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              packDaoProvider.overrideWithValue(fakeDao),
              packDetailProvider.overrideWith((ref, id) => Stream.value(pack)),
              packValidationProvider.overrideWith(
                (ref, id) =>
                    Future.value(const ValidationReport(<ValidationIssue>[])),
              ),
              imagePickServiceProvider.overrideWithValue(imagePick),
              stickerImportServiceProvider.overrideWithValue(importService),
            ],
            child: const StickerForgeApp(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await _resetGlobalRouterToRoot(tester);

        final listContext = tester.element(find.byType(PackListScreen));
        GoRouter.of(listContext)
            .pushNamed('packEdit', pathParameters: {'id': pack.identifier});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Add icon'), findsOneWidget);
        await tester.tap(find.text('Add icon'));
        await tester.pump();
        await tester.pump();

        await _cancelTrayCrop(tester);
        expect(importService.trayCalls, isEmpty);
        expect(fakeDao.updatePackMetadataCalls, isEmpty);

        await _resetGlobalRouterToRoot(tester);
        await _endTest(tester);
      },
    );

    testWidgets('clearing the license and store links writes empty strings', (
      tester,
    ) async {
      final pack =
          buildPack(
            identifier: 'p1',
            name: 'Cats',
            publisher: 'Old Co',
            stickerCount: 3,
          ).copyWith(
            licenseAgreementWebsite: 'https://old.example/license',
            playStoreLink: 'https://old.example/play',
            iosAppStoreLink: 'https://old.example/ios',
          );
      final fakeDao = FakePackDao(packsStream: Stream.value([pack]));
      addTearDown(fakeDao.database.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            packDaoProvider.overrideWithValue(fakeDao),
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
      await _resetGlobalRouterToRoot(tester);

      final listContext = tester.element(find.byType(PackListScreen));
      GoRouter.of(listContext)
          .pushNamed('packEdit', pathParameters: {'id': pack.identifier});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PackMetadataScreen), findsOneWidget);

      await _enterText(tester, find.byKey(packMetadataLicenseField), '');
      await _enterText(tester, find.byKey(packMetadataPlayStoreField), '');
      await _enterText(tester, find.byKey(packMetadataAppStoreField), '');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(fakeDao.updatePackMetadataCalls, hasLength(1));
      final call = fakeDao.updatePackMetadataCalls.single;
      expect(call.packId, pack.identifier);
      expect(call.licenseAgreementWebsite, '');
      expect(call.playStoreLink, '');
      expect(call.iosAppStoreLink, '');

      await _resetGlobalRouterToRoot(tester);
      await _endTest(tester);
    });
  });
}
