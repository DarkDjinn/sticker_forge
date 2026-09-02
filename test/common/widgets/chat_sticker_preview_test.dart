import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sticker_forge/common/widgets/chat_sticker_preview.dart';

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Future<void> _pumpPreview(
  WidgetTester tester, {
  required Widget preview,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(width: 400, height: 240, child: preview),
      ),
    ),
  );
  await tester.pump();
}

Color? _wallpaperColor(WidgetTester tester) {
  final container = tester.widget<Container>(find.byKey(chatStickerPreview));
  return container.color;
}

void main() {
  testWidgets('light preview uses wallpaper 0xFFEFE7DE', (tester) async {
    await _pumpPreview(
      tester,
      preview: const ChatStickerPreview(
        child: SizedBox(width: 64, height: 64),
      ),
    );

    expect(find.byKey(chatStickerPreview), findsOneWidget);
    expect(_wallpaperColor(tester), const Color(0xFFEFE7DE));

    await _endTest(tester);
  });

  testWidgets('dark preview uses wallpaper 0xFF0B141A', (tester) async {
    await _pumpPreview(
      tester,
      preview: const ChatStickerPreview(
        dark: true,
        child: SizedBox(width: 64, height: 64),
      ),
    );

    expect(_wallpaperColor(tester), const Color(0xFF0B141A));

    await _endTest(tester);
  });

  testWidgets('toggle reports the negated dark value', (tester) async {
    final received = <bool>[];
    await _pumpPreview(
      tester,
      preview: ChatStickerPreview(
        child: const SizedBox(width: 64, height: 64),
        onDarkChanged: received.add,
      ),
    );

    expect(find.byKey(chatStickerPreviewToggle), findsOneWidget);
    await tester.tap(find.byKey(chatStickerPreviewToggle));
    await tester.pump();
    expect(received, [true]);

    await _endTest(tester);
  });

  testWidgets('toggle with dark: true reports false', (tester) async {
    final received = <bool>[];
    await _pumpPreview(
      tester,
      preview: ChatStickerPreview(
        dark: true,
        child: const SizedBox(width: 64, height: 64),
        onDarkChanged: received.add,
      ),
    );

    await tester.tap(find.byKey(chatStickerPreviewToggle));
    await tester.pump();
    expect(received, [false]);

    await _endTest(tester);
  });

  testWidgets('hides toggle when onDarkChanged is null', (tester) async {
    await _pumpPreview(
      tester,
      preview: const ChatStickerPreview(
        child: SizedBox(width: 64, height: 64),
      ),
    );

    expect(find.byKey(chatStickerPreviewToggle), findsNothing);

    await _endTest(tester);
  });
}
