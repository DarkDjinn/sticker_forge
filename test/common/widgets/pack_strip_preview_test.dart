import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/common/widgets/pack_strip_preview.dart';

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Future<void> _pumpStrip(
  WidgetTester tester, {
  required Widget strip,
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(brightness),
      home: Scaffold(body: strip),
    ),
  );
  await tester.pump();
}

List<Widget> _stripChildren(WidgetTester tester) {
  final listView = tester.widget<ListView>(
    find.descendant(
      of: find.byKey(packStripPreview),
      matching: find.byType(ListView),
    ),
  );
  return (listView.childrenDelegate as SliverChildListDelegate).children;
}

Widget _tile(String id) {
  return SizedBox(
    key: Key(id),
    width: 64,
    height: 64,
    child: ColoredBox(color: Color(0xFF00AA00 + id.hashCode % 0x55)),
  );
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('tray plus three tiles lay out in pack order', (tester) async {
    final tray = _tile('tray');
    final tiles = [_tile('tile-0'), _tile('tile-1'), _tile('tile-2')];

    await _pumpStrip(
      tester,
      strip: PackStripPreview(tray: tray, tiles: tiles),
    );

    expect(find.byKey(packStripPreview), findsOneWidget);

    final children = _stripChildren(tester);
    expect(children, hasLength(4));
    expect(children[0].key, const Key('tray'));
    expect(children[1].key, const Key('tile-0'));
    expect(children[2].key, const Key('tile-1'));
    expect(children[3].key, const Key('tile-2'));

    final trayX = tester.getTopLeft(find.byKey(const Key('tray'))).dx;
    final x0 = tester.getTopLeft(find.byKey(const Key('tile-0'))).dx;
    final x1 = tester.getTopLeft(find.byKey(const Key('tile-1'))).dx;
    final x2 = tester.getTopLeft(find.byKey(const Key('tile-2'))).dx;
    expect(trayX, lessThan(x0));
    expect(x0, lessThan(x1));
    expect(x1, lessThan(x2));

    await _endTest(tester);
  });

  testWidgets('empty tiles still builds with a tray only', (tester) async {
    await _pumpStrip(
      tester,
      strip: PackStripPreview(tray: _tile('tray'), tiles: const []),
    );

    expect(find.byKey(packStripPreview), findsOneWidget);
    expect(find.byKey(const Key('tray')), findsOneWidget);
    expect(_stripChildren(tester), hasLength(1));

    await _endTest(tester);
  });

  testWidgets('empty tiles and no tray still builds', (tester) async {
    await _pumpStrip(tester, strip: const PackStripPreview(tiles: []));

    expect(find.byKey(packStripPreview), findsOneWidget);
    expect(_stripChildren(tester), isEmpty);

    await _endTest(tester);
  });
}
