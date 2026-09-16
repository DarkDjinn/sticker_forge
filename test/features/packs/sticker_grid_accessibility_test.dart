import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/features/packs/widgets/sticker_grid.dart';

void main() {
  testWidgets('keyboard can open a sticker and activate add', (tester) async {
    var opened = false;
    var added = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: StickerGrid(
            stickers: const [
              Sticker(
                id: 'one',
                filePath: '/missing.png',
                emojis: [],
                sortOrder: 0,
              ),
            ],
            onStickerTap: (_) => opened = true,
            onAddSticker: () => added = true,
            onReorder: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(added, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
