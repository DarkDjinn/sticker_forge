import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/common/widgets/stored_image.dart';

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Future<void> _settle(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100 && !ready(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump();
  }
  if (!ready()) {
    fail('image never reached the state this test waits for');
  }
}

ui.Image? _rawImage(WidgetTester tester) {
  final finder = find.byType(RawImage);
  if (finder.evaluate().isEmpty) {
    return null;
  }
  return tester.widget<RawImage>(finder).image;
}

Future<Uint8List> _solidPngBytes({
  required ui.Color color,
  int width = 2,
  int height = 2,
}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
}

Future<void> _expectTopLeftPixel(
  ui.Image image,
  int r,
  int g,
  int b,
) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  expect(data, isNotNull);
  expect(data!.getUint8(0), r);
  expect(data.getUint8(1), g);
  expect(data.getUint8(2), b);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VersionedFileImage', () {
    test('equality and hashCode by path, version, and scale', () {
      const a = VersionedFileImage('/a', version: 1);
      const b = VersionedFileImage('/a', version: 1);
      expect(a, equals(b));
      expect(a.hashCode, b.hashCode);

      expect(
        a,
        isNot(equals(const VersionedFileImage('/a', version: 2))),
      );
      expect(
        a,
        isNot(equals(const VersionedFileImage('/b', version: 1))),
      );
      expect(
        a,
        isNot(
          equals(const VersionedFileImage('/a', version: 1, scale: 2.0)),
        ),
      );

      const nullA = VersionedFileImage('/a', version: null);
      const nullB = VersionedFileImage('/a', version: null);
      expect(nullA, equals(nullB));
      expect(nullA.hashCode, nullB.hashCode);
    });

    test('obtainKey completes synchronously with the provider itself', () async {
      const provider = VersionedFileImage('/a', version: 1);
      final key = await provider.obtainKey(ImageConfiguration.empty);
      expect(key, provider);
    });
  });

  group('StoredImage', () {
    late Directory tempDir;
    late String pngPath;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('stored_image_test_');
      pngPath = '${tempDir.path}/s.png';
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
      PaintingBinding.instance.imageCache.clear();
    });

    testWidgets('rebuild with new version shows new file bytes', (tester) async {
      ui.Image? imageV1First;
      ui.Image? imageV2;
      ui.Image? imageV1Cached;

      await tester.runAsync(() async {
        await File(
          pngPath,
        ).writeAsBytes(await _solidPngBytes(color: const ui.Color(0xFFFF0000)));
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Center(child: StoredImage(path: pngPath, version: 1)),
        ),
      );
      await tester.pump();
      await _settle(tester, () => _rawImage(tester) != null);
      imageV1First = _rawImage(tester);
      expect(imageV1First, isNotNull);

      await tester.runAsync(() async {
        await _expectTopLeftPixel(imageV1First!, 255, 0, 0);
      });

      await tester.runAsync(() async {
        await File(
          pngPath,
        ).writeAsBytes(await _solidPngBytes(color: const ui.Color(0xFF0000FF)));
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Center(child: StoredImage(path: pngPath, version: 2)),
        ),
      );
      await tester.pump();
      await _settle(tester, () {
        final image = _rawImage(tester);
        return image != null && !identical(image, imageV1First);
      });
      imageV2 = _rawImage(tester);
      expect(imageV2, isNotNull);
      expect(imageV2, isNot(same(imageV1First)));

      await tester.runAsync(() async {
        await _expectTopLeftPixel(imageV2!, 0, 0, 255);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Center(child: StoredImage(path: pngPath, version: 1)),
        ),
      );
      await tester.pump();
      await _settle(tester, () => _rawImage(tester) != null);
      imageV1Cached = _rawImage(tester);
      expect(imageV1Cached, isNotNull);

      // Version 1 must still show the cached red decode, not the blue bytes on disk.
      await tester.runAsync(() async {
        await _expectTopLeftPixel(imageV1Cached!, 255, 0, 0);
      });

      await _endTest(tester);
    });

    testWidgets('missing path with errorBuilder shows error widget', (
      tester,
    ) async {
      const missingPath = '/nonexistent/stored_image_test_missing.png';

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: StoredImage(
              path: missingPath,
              version: 1,
              errorBuilder: (context, error, stackTrace) {
                return const Text('load failed');
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await _settle(tester, () => find.text('load failed').evaluate().isNotEmpty);

      expect(find.text('load failed'), findsOneWidget);

      await _endTest(tester);
    });

    testWidgets('builds Image with gaplessPlayback and VersionedFileImage', (
      tester,
    ) async {
      const path = '/tmp/example.png';
      const version = 42;

      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: StoredImage(path: path, version: version),
          ),
        ),
      );
      await tester.pump();

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.gaplessPlayback, isTrue);
      expect(image.image, const VersionedFileImage(path, version: version));

      await _endTest(tester);
    });
  });
}
