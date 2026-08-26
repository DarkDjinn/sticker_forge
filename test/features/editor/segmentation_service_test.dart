// Tests for SegmentationService: platform dispatch (host = macOS, so
// neither Android nor iOS branches ever run), the visible-for-testing iOS
// channel helpers (mocked MethodChannel, following
// test/features/whatsapp_service_test.dart), and the pure dart:ui-backed
// RGBA<->PNG/mask conversion helpers.
//
// Plain test() bodies on purpose: dart:ui codec decoding awaits real native
// callbacks, which hangs under the fake-async clock inside testWidgets.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/features/editor/segmentation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.stickerforge/segmentation');
  final List<MethodCall> calls = [];

  void setHandler(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler(call);
    });
  }

  setUp(() {
    calls.clear();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  /// A [width]x[height] RGBA image, fully opaque, with distinct channel
  /// values per pixel so a round-trip can be checked byte-for-byte. Alpha is
  /// pinned to 255 everywhere: PNG's pixel format for raw-encode
  /// (rgba8888) is documented as premultiplied, and premultiplication is
  /// only lossless when alpha is 0 or 255, so opaque test pixels are the
  /// only way to assert an *exact* round trip without depending on the
  /// engine's premultiply/unpremultiply rounding behavior.
  Uint8List buildOpaqueRgba(int width, int height) {
    final rgba = Uint8List(width * height * 4);
    for (var i = 0; i < width * height; i++) {
      rgba[i * 4] = (i * 17) % 256;
      rgba[i * 4 + 1] = (i * 17 + 60) % 256;
      rgba[i * 4 + 2] = (i * 17 + 130) % 256;
      rgba[i * 4 + 3] = 255;
    }
    return rgba;
  }

  group('SegmentationService on an unsupported platform (host = macOS)', () {
    test('isAvailable is false and the Android backend is never invoked', () async {
      final service = SegmentationService(
        androidBackend: (_) => throw StateError('backend must not be invoked'),
      );

      final available = await service.isAvailable;

      expect(available, isFalse);
      expect(calls, isEmpty);
    });

    test('segmentSubject returns null without touching either backend', () async {
      final service = SegmentationService(
        androidBackend: (_) => throw StateError('backend must not be invoked'),
      );
      final rgba = buildOpaqueRgba(2, 2);

      final result = await service.segmentSubject(rgba, 2, 2);

      expect(result, isNull);
      expect(calls, isEmpty);
    });
  });

  group('checkIosSegmentationAvailability', () {
    test('true when the channel reports true', () async {
      setHandler((call) async => true);

      final result = await checkIosSegmentationAvailability(channel);

      expect(result, isTrue);
      expect(calls.single.method, 'isAvailable');
    });

    test('false when the channel reports false (below iOS 17)', () async {
      setHandler((call) async => false);

      final result = await checkIosSegmentationAvailability(channel);

      expect(result, isFalse);
    });

    test('false when the channel is missing (no plugin registered)', () async {
      final result = await checkIosSegmentationAvailability(channel);

      expect(result, isFalse);
    });

    test('false when the channel returns null', () async {
      setHandler((call) async => null);

      final result = await checkIosSegmentationAvailability(channel);

      expect(result, isFalse);
    });

    test('false on a generic PlatformException from the native side', () async {
      setHandler(
        (call) async => throw PlatformException(code: 'weird', message: 'huh'),
      );

      final result = await checkIosSegmentationAvailability(channel);

      expect(result, isFalse);
    });
  });

  group('segmentSubjectViaIosChannel', () {
    test('decodes an alpha-encoded mask at correct dimensions and 0..255 values', () async {
      const width = 4;
      const height = 4;
      final maskRgba = Uint8List(width * height * 4);
      final expectedAlpha = List<int>.generate(width * height, (i) => (i * 20) % 256);
      for (var i = 0; i < width * height; i++) {
        maskRgba[i * 4] = 0;
        maskRgba[i * 4 + 1] = 0;
        maskRgba[i * 4 + 2] = 0;
        maskRgba[i * 4 + 3] = expectedAlpha[i];
      }
      final maskPng = await encodeRgbaToPng(maskRgba, width, height);
      setHandler((call) async => maskPng);
      final sourceRgba = buildOpaqueRgba(3, 3);

      final result = await segmentSubjectViaIosChannel(channel, sourceRgba, 3, 3);

      expect(result, isNotNull);
      expect(result!.width, width);
      expect(result.height, height);
      expect(result.mask, expectedAlpha);
      expect(calls.single.method, 'segmentSubject');
      expect(
        (calls.single.arguments as Map)['pngBytes'],
        isA<Uint8List>(),
      );
    });

    test('decodes an opaque grayscale mask via the red channel', () async {
      const width = 3;
      const height = 3;
      final maskRgba = Uint8List(width * height * 4);
      final expectedRed = List<int>.generate(width * height, (i) => (i * 30) % 256);
      for (var i = 0; i < width * height; i++) {
        maskRgba[i * 4] = expectedRed[i];
        maskRgba[i * 4 + 1] = expectedRed[i];
        maskRgba[i * 4 + 2] = expectedRed[i];
        maskRgba[i * 4 + 3] = 255;
      }
      final maskPng = await encodeRgbaToPng(maskRgba, width, height);
      setHandler((call) async => maskPng);

      final result = await segmentSubjectViaIosChannel(
        channel,
        buildOpaqueRgba(2, 2),
        2,
        2,
      );

      expect(result, isNotNull);
      expect(result!.mask, expectedRed);
    });

    test('null channel result returns null', () async {
      setHandler((call) async => null);

      final result = await segmentSubjectViaIosChannel(
        channel,
        buildOpaqueRgba(2, 2),
        2,
        2,
      );

      expect(result, isNull);
    });

    test('PlatformException with a download-related code maps to model_download_failed', () async {
      setHandler(
        (call) async => throw PlatformException(
          code: 'model_download_failed',
          message: 'no network',
        ),
      );

      await expectLater(
        segmentSubjectViaIosChannel(channel, buildOpaqueRgba(2, 2), 2, 2),
        throwsA(
          isA<SegmentationException>()
              .having((e) => e.code, 'code', 'model_download_failed')
              .having(
                (e) => e.message,
                'message',
                "Couldn't download the cutout model — check your connection and try again.",
              ),
        ),
      );
    });

    test('PlatformException with an unrelated code maps to engine_failed', () async {
      setHandler(
        (call) async => throw PlatformException(code: 'vision_error', message: 'boom'),
      );

      await expectLater(
        segmentSubjectViaIosChannel(channel, buildOpaqueRgba(2, 2), 2, 2),
        throwsA(
          isA<SegmentationException>()
              .having((e) => e.code, 'code', 'engine_failed')
              .having(
                (e) => e.message,
                'message',
                'Auto cutout failed — you can still cut out manually.',
              ),
        ),
      );
    });
  });

  group('RGBA <-> PNG round trip', () {
    test('a 4x4 opaque image round-trips exactly through encode/decode', () async {
      const width = 4;
      const height = 4;
      final original = buildOpaqueRgba(width, height);

      final png = await encodeRgbaToPng(original, width, height);
      final decoded = await decodePngToRgba(png);

      expect(decoded.width, width);
      expect(decoded.height, height);
      expect(decoded.rgba, original);
    });
  });

  group('floatMaskToByteMask', () {
    test('scales 0..1 to 0..255 and clamps out-of-range inputs', () {
      final bytes = floatMaskToByteMask([-0.5, 0.0, 0.25, 0.5, 1.0, 1.5]);

      expect(bytes, [0, 0, 64, 128, 255, 255]);
    });
  });

  group('maskFromDecodedRgba', () {
    test('uses the alpha channel when alpha varies', () {
      const width = 2;
      const height = 2;
      final rgba = Uint8List.fromList([
        0, 0, 0, 10,
        0, 0, 0, 200,
        0, 0, 0, 255,
        0, 0, 0, 0,
      ]);

      final mask = maskFromDecodedRgba(rgba, width, height);

      expect(mask, [10, 200, 255, 0]);
    });

    test('falls back to the red channel when fully opaque', () {
      const width = 2;
      const height = 2;
      final rgba = Uint8List.fromList([
        5, 0, 0, 255,
        90, 0, 0, 255,
        150, 0, 0, 255,
        230, 0, 0, 255,
      ]);

      final mask = maskFromDecodedRgba(rgba, width, height);

      expect(mask, [5, 90, 150, 230]);
    });
  });
}
