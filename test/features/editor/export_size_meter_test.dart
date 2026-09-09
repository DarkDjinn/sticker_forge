// Widget tests for ExportSizeMeter: hidden when null, KB readout vs cap.
//
// HARD RULES:
// - Bounded pumps only, never pumpAndSettle.
// - MaterialApp(theme: buildAppTheme(Brightness.light), home: …).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/features/editor/widgets/export_size_meter.dart';

Future<void> _pumpMeter(
  WidgetTester tester, {
  required int? encodedBytes,
  required int maxBytes,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: ExportSizeMeter(
          encodedBytes: encodedBytes,
          maxBytes: maxBytes,
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('ExportSizeMeter', () {
    testWidgets('hides when encodedBytes is null', (tester) async {
      await _pumpMeter(
        tester,
        encodedBytes: null,
        maxBytes: ExportSizeMeter.animatedCap(),
      );

      expect(find.byKey(exportSizeMeterKey), findsNothing);
    });

    testWidgets('shows animated cap readout', (tester) async {
      await _pumpMeter(
        tester,
        encodedBytes: 142 * 1024,
        maxBytes: ExportSizeMeter.animatedCap(),
      );

      expect(find.byKey(exportSizeMeterKey), findsOneWidget);
      expect(find.text('142 / 500 KB'), findsOneWidget);
    });

    testWidgets('shows still cap readout', (tester) async {
      await _pumpMeter(
        tester,
        encodedBytes: 80 * 1024,
        maxBytes: ExportSizeMeter.stillCap(),
      );

      expect(find.byKey(exportSizeMeterKey), findsOneWidget);
      expect(find.text('80 / 100 KB'), findsOneWidget);
    });

    testWidgets('shows over-cap readout', (tester) async {
      await _pumpMeter(
        tester,
        encodedBytes: 600 * 1024,
        maxBytes: ExportSizeMeter.animatedCap(),
      );

      expect(find.byKey(exportSizeMeterKey), findsOneWidget);
      expect(find.text('600 / 500 KB'), findsOneWidget);
    });
  });
}
