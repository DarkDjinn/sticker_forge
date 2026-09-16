// Widget tests for showAnimatedTrimSheet: confirm → range, cancel → null,
// clamping keeps start < end, and the sheet key while open.
//
// HARD RULES:
// - Bounded pumps only, never pumpAndSettle.
// - MaterialApp(theme: buildAppTheme(Brightness.light), home: …).
// - Every test ends by pumping a SizedBox to dispose the dialog.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/features/packs/widgets/animated_trim_sheet.dart';

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

class _SheetSession {
  _SheetSession(this.future) {
    future.whenComplete(() => completed = true);
  }

  final Future<AnimatedTrimRange?> future;
  var completed = false;
}

Future<_SheetSession> _openSheet(
  WidgetTester tester,
  int totalDurationMs,
) async {
  late Future<AnimatedTrimRange?> sheetFuture;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Builder(
        builder: (context) {
          return Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  sheetFuture = showAnimatedTrimSheet(
                    context: context,
                    totalDurationMs: totalDurationMs,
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

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  for (final size in [const Size(320, 568), const Size(740, 360)]) {
    testWidgets('dialog actions remain reachable at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _openSheet(tester, 800);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      final action = find.byKey(animatedTrimConfirm);
      expect(action.hitTestable(), findsOneWidget);
      await _endTest(tester);
    });
  }

  group('showAnimatedTrimSheet', () {
    testWidgets('opening finds sheet, sliders, cancel, and confirm', (
      tester,
    ) async {
      await _openSheet(tester, 800);

      expect(find.byKey(animatedTrimSheet), findsOneWidget);
      expect(find.byKey(animatedTrimStartSlider), findsOneWidget);
      expect(find.byKey(animatedTrimEndSlider), findsOneWidget);
      expect(find.byKey(animatedTrimCancel), findsOneWidget);
      expect(find.byKey(animatedTrimConfirm), findsOneWidget);

      await _endTest(tester);
    });

    testWidgets('confirm without moving sliders returns full range', (
      tester,
    ) async {
      const totalMs = 800;
      final session = await _openSheet(tester, totalMs);

      expect(
        tester.widget<FilledButton>(find.byKey(animatedTrimConfirm)).onPressed,
        isNotNull,
      );

      await tester.tap(find.byKey(animatedTrimConfirm));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final result = await session.future;
      expect(result?.startMs, 0);
      expect(result?.endMs, totalMs);

      await _endTest(tester);
    });

    testWidgets('cancel returns null', (tester) async {
      final session = await _openSheet(tester, 800);

      await tester.tap(find.byKey(animatedTrimCancel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(await session.future, isNull);

      await _endTest(tester);
    });

    testWidgets('dragging start above end keeps start below end', (
      tester,
    ) async {
      const totalMs = 800;
      await _openSheet(tester, totalMs);

      final startSlider = tester.widget<Slider>(
        find.byKey(animatedTrimStartSlider),
      );
      startSlider.onChanged!(800);
      await tester.pump();

      expect(find.text('799 ms'), findsOneWidget);
      expect(find.text('800 ms'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(animatedTrimConfirm)).onPressed,
        isNotNull,
      );

      await _endTest(tester);
    });

    testWidgets('dragging end below start keeps end above start', (
      tester,
    ) async {
      const totalMs = 800;
      await _openSheet(tester, totalMs);

      final endSlider = tester.widget<Slider>(
        find.byKey(animatedTrimEndSlider),
      );
      endSlider.onChanged!(0);
      await tester.pump();

      expect(find.text('0 ms'), findsOneWidget);
      expect(find.text('1 ms'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(animatedTrimConfirm)).onPressed,
        isNotNull,
      );

      await _endTest(tester);
    });
  });
}
