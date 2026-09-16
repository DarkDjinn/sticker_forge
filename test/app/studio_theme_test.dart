import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/app/theme/tokens.dart';
import 'package:sticker_forge/common/widgets/die_cut_thumbnail.dart';

double contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return (first > second ? first + 0.05 : second + 0.05) /
      (first > second ? second + 0.05 : first + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    test('$brightness text roles maintain readable contrast', () {
      final theme = buildAppTheme(brightness);
      final scheme = theme.colorScheme;
      final colors = theme.extension<AppColors>()!;
      for (final pair in [
        [scheme.primary, scheme.onPrimary],
        [scheme.secondary, scheme.onSecondary],
        [scheme.tertiary, scheme.onTertiary],
        [scheme.error, scheme.onError],
        [colors.surface, colors.ink],
        [colors.surfaceRaised, colors.inkMuted],
        [scheme.inverseSurface, scheme.inversePrimary],
      ]) {
        expect(contrast(pair[0], pair[1]), greaterThanOrEqualTo(4.5));
      }
      expect(theme.textTheme.bodyMedium!.fontFamily, isNot(contains('Google')));
      expect(theme.textTheme.headlineSmall!.fontSize, 24);
    });

    testWidgets('$brightness controls fit narrow layouts with large text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      FilledButton(
                        onPressed: () {},
                        child: const Text('Create pack'),
                      ),
                      const FilledButton(
                        onPressed: null,
                        child: Text('Unavailable'),
                      ),
                      const TextField(
                        decoration: InputDecoration(labelText: 'Pack name'),
                      ),
                      const SizedBox(
                        width: 80,
                        height: 80,
                        child: DieCutThumbnail(
                          seedId: 'stable',
                          child: Icon(Icons.image),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(FilledButton).first).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        find.descendant(
          of: find.byType(DieCutThumbnail),
          matching: find.byType(Transform),
        ),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test('editor canvas and dark checkerboard retain verified colors', () {
    expect(editorCanvasColor, const Color(0xFF17181C));
    expect(AppColors.dark.checkerboardA, const Color(0xFF26272C));
    expect(AppColors.dark.checkerboardB, const Color(0xFF1C1D21));
  });
}
