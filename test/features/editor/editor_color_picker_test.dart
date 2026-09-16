// Widget tests for showEditorColorPicker: RGB init, RGB edit → Done, Cancel,
// and visual SV pad / hue bar chrome.
//
// HARD RULES:
// - Bounded pumps only, never pumpAndSettle.
// - MaterialApp(theme: buildAppTheme(Brightness.light), home: …).
// - Every test ends by pumping a SizedBox to dispose the dialog.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/features/editor/widgets/editor_color_picker.dart';

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

class _PickerSession {
  _PickerSession(this.future);

  final Future<int?> future;
}

Future<_PickerSession> _openPicker(
  WidgetTester tester, {
  required int initialArgb,
}) async {
  late Future<int?> pickerFuture;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Builder(
        builder: (context) {
          return Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  pickerFuture = showEditorColorPicker(
                    context,
                    initialArgb: initialArgb,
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
  return _PickerSession(pickerFuture);
}

String _rgbFieldText(WidgetTester tester, Key key) {
  final field = tester.widget<TextField>(find.byKey(key));
  return field.controller?.text ?? '';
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
      await _openPicker(tester, initialArgb: 0xFFFF0000);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      final action = find.byKey(editorColorPickerConfirmKey);
      expect(action.hitTestable(), findsOneWidget);
      await _endTest(tester);
    });
  }

  group('showEditorColorPicker', () {
    testWidgets('opens with initial RGB values and visual chrome', (
      tester,
    ) async {
      await _openPicker(tester, initialArgb: 0xFFFF0000);

      expect(find.byKey(editorColorPickerDialogKey), findsOneWidget);
      expect(find.byKey(editorColorPickerSvPadKey), findsOneWidget);
      expect(find.byKey(editorColorPickerHueBarKey), findsOneWidget);
      expect(find.byKey(editorColorPickerRedFieldKey), findsOneWidget);
      expect(find.byKey(editorColorPickerGreenFieldKey), findsOneWidget);
      expect(find.byKey(editorColorPickerBlueFieldKey), findsOneWidget);

      expect(_rgbFieldText(tester, editorColorPickerRedFieldKey), '255');
      expect(_rgbFieldText(tester, editorColorPickerGreenFieldKey), '0');
      expect(_rgbFieldText(tester, editorColorPickerBlueFieldKey), '0');

      await _endTest(tester);
    });

    testWidgets('editing RGB and tapping Done returns the new color', (
      tester,
    ) async {
      final session = await _openPicker(tester, initialArgb: 0xFFFF0000);

      await tester.enterText(find.byKey(editorColorPickerRedFieldKey), '0');
      await tester.enterText(find.byKey(editorColorPickerGreenFieldKey), '255');
      await tester.enterText(find.byKey(editorColorPickerBlueFieldKey), '0');
      await tester.pump();

      await tester.tap(find.byKey(editorColorPickerConfirmKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(await session.future, 0xFF00FF00);

      await _endTest(tester);
    });

    testWidgets('tapping Cancel returns null', (tester) async {
      final session = await _openPicker(tester, initialArgb: 0xFFFF0000);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(await session.future, isNull);

      await _endTest(tester);
    });

    testWidgets('dragging the SV pad updates RGB fields', (tester) async {
      await _openPicker(tester, initialArgb: 0xFFFF0000);

      expect(_rgbFieldText(tester, editorColorPickerRedFieldKey), '255');
      expect(_rgbFieldText(tester, editorColorPickerGreenFieldKey), '0');
      expect(_rgbFieldText(tester, editorColorPickerBlueFieldKey), '0');

      final pad = find.byKey(editorColorPickerSvPadKey);
      await tester.drag(pad, const Offset(40, -20));
      await tester.pump();

      final red = _rgbFieldText(tester, editorColorPickerRedFieldKey);
      final green = _rgbFieldText(tester, editorColorPickerGreenFieldKey);
      final blue = _rgbFieldText(tester, editorColorPickerBlueFieldKey);
      expect(
        red == '255' && green == '0' && blue == '0',
        isFalse,
        reason: 'SV pad drag should change at least one RGB field',
      );

      await _endTest(tester);
    });
  });
}
