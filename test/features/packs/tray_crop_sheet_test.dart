// Widget tests for showTrayCropSheet: confirm → PNG bytes, cancel → null,
// undecodable → null, and the sheet key while open.
//
// HARD RULES:
// - Bounded pumps only, never pumpAndSettle.
// - MaterialApp(theme: buildAppTheme(Brightness.light), home: …).
// - dart:ui codec work (decode on open, PNG encode on confirm) is settled
//   with real-event-loop turns interleaved with pumps — the fake-async
//   clock inside testWidgets would otherwise hang (same pattern as
//   editor_canvas_test.dart).
// - Every test ends by pumping a SizedBox to dispose the dialog.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;

import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/features/packs/widgets/tray_crop_sheet.dart';

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

/// Real-event-loop turns interleaved with pumps until [ready] holds. The
/// engine finishes codec work during runAsync; widget `await` continuations
/// (created in the fake-async zone) only run when a pump flushes microtasks.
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

class _SheetSession {
  _SheetSession(this.future) {
    future.whenComplete(() => completed = true);
  }

  final Future<Uint8List?> future;
  var completed = false;
}

Future<_SheetSession> _openSheet(
  WidgetTester tester,
  Uint8List imageBytes,
) async {
  late Future<Uint8List?> sheetFuture;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Builder(
        builder: (context) {
          return Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  sheetFuture = showTrayCropSheet(
                    context: context,
                    imageBytes: imageBytes,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          );
        },
      ),
    ),
  );
  await tester.pump();
  await tester.tap(find.text('Open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return _SheetSession(sheetFuture);
}

Uint8List _solidPng64() {
  final image = img.Image(width: 64, height: 64);
  img.fill(image, color: img.ColorRgba8(200, 40, 40, 255));
  return Uint8List.fromList(img.encodePng(image));
}

bool _isPng(Uint8List bytes) {
  return bytes.length >= 4 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47;
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  for (final size in [const Size(320, 568), const Size(740, 360)]) {
    testWidgets('dialog actions remain reachable at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _openSheet(tester, _solidPng64());
      await _settle(
        tester,
        () =>
            tester
                .widget<FilledButton>(find.byKey(packMetadataTrayCropConfirm))
                .onPressed !=
            null,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      final action = find.byKey(packMetadataTrayCropConfirm);
      expect(action.hitTestable(), findsOneWidget);
      await _endTest(tester);
    });
  }

  group('showTrayCropSheet', () {
    testWidgets('confirm returns PNG bytes with the PNG signature', (
      tester,
    ) async {
      final session = await _openSheet(tester, _solidPng64());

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
      await _settle(tester, () => session.completed);

      final bytes = await session.future;
      expect(bytes, isNotNull);
      expect(_isPng(bytes!), isTrue);

      await _endTest(tester);
    });

    testWidgets('the sheet key is on screen while open', (tester) async {
      await _openSheet(tester, _solidPng64());

      expect(find.byKey(packMetadataTrayCropSheet), findsOneWidget);

      await _endTest(tester);
    });

    testWidgets('cancel returns null', (tester) async {
      final session = await _openSheet(tester, _solidPng64());

      expect(find.byKey(packMetadataTrayCropSheet), findsOneWidget);

      await tester.tap(find.byKey(packMetadataTrayCropCancel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(await session.future, isNull);

      await _endTest(tester);
    });

    testWidgets('undecodable bytes return null without throwing', (
      tester,
    ) async {
      final session = await _openSheet(
        tester,
        Uint8List.fromList([0x00, 0x01, 0x02, 0x03]),
      );

      await _settle(tester, () => session.completed);

      expect(await session.future, isNull);

      await _endTest(tester);
    });
  });
}
