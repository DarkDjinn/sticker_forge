// On-device integration tests for WebPEncoder — requires a real Android/iOS
// device or emulator with native encode support wired up.

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sticker_forge/domain/asset_inspector.dart';
import 'package:sticker_forge/domain/pack_validator.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';

const _discSeed = 42;
const _iconSeed = 7;
const _noiseSeed = 12345;

/// Soft-edged colored disc on a fully transparent background.
Uint8List _softEdgedDiscRgba(int size, {int seed = _discSeed}) {
  final rgba = Uint8List(size * size * 4);
  final center = size / 2.0;
  final radius = size * 0.35;
  const edgeWidth = 24.0;

  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final dx = x - center;
      final dy = y - center;
      final dist = sqrt(dx * dx + dy * dy);
      final idx = (y * size + x) * 4;
      final variation = (x * 3 + y * 7 + seed) % 256;

      if (dist <= radius - edgeWidth) {
        rgba[idx] = (180 + variation) % 256;
        rgba[idx + 1] = (90 + variation * 2) % 256;
        rgba[idx + 2] = (40 + variation * 3) % 256;
        rgba[idx + 3] = 255;
      } else if (dist <= radius) {
        final t = (radius - dist) / edgeWidth;
        rgba[idx] = (180 + variation) % 256;
        rgba[idx + 1] = (90 + variation * 2) % 256;
        rgba[idx + 2] = (40 + variation * 3) % 256;
        rgba[idx + 3] = (255 * t).round().clamp(0, 255);
      } else {
        rgba[idx] = 0;
        rgba[idx + 1] = 0;
        rgba[idx + 2] = 0;
        rgba[idx + 3] = 0;
      }
    }
  }
  return rgba;
}

/// Opaque-ish tray icon with a simple gradient pattern.
Uint8List _opaqueIconRgba(int size, {int seed = _iconSeed}) {
  final rgba = Uint8List(size * size * 4);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final idx = (y * size + x) * 4;
      final t = (x + y + seed) % 256;
      rgba[idx] = 200 - (t ~/ 4);
      rgba[idx + 1] = 100 + (t ~/ 8);
      rgba[idx + 2] = 50 + (t ~/ 2);
      rgba[idx + 3] = 255;
    }
  }
  return rgba;
}

/// Deterministic pseudo-random noise — nearly incompressible.
Uint8List _noiseRgba(int size, {int seed = _noiseSeed}) {
  final random = Random(seed);
  final rgba = Uint8List(size * size * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = random.nextInt(256);
    rgba[i + 1] = random.nextInt(256);
    rgba[i + 2] = random.nextInt(256);
    rgba[i + 3] = random.nextInt(256);
  }
  return rgba;
}

/// Left half fully transparent; right half opaque color.
Uint8List _halfTransparentRgba(int size) {
  final rgba = Uint8List(size * size * 4);
  final mid = size ~/ 2;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final idx = (y * size + x) * 4;
      rgba[idx] = 100 + (y % 50);
      rgba[idx + 1] = 150 + (x % 50);
      rgba[idx + 2] = 200;
      rgba[idx + 3] = x < mid ? 0 : 255;
    }
  }
  return rgba;
}

void _assertWebpSpec(
  Uint8List bytes, {
  required int sidePx,
  required int maxBytes,
  required bool requireAlpha,
}) {
  const inspector = AssetInspector();
  final info = inspector.inspect(bytes);
  expect(info.format, ImageFormat.webp);
  expect(info.width, sidePx);
  expect(info.height, sidePx);
  expect(info.hasAlpha, requireAlpha);
  expect(info.isAnimated, isFalse);
  expect(bytes.length, lessThanOrEqualTo(maxBytes));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final encoder = WebPEncoder();

  group('WebPEncoder on-device integration', () {
    test('sticker with transparency passes every spec check', () async {
      final rgba = _softEdgedDiscRgba(StickerSpecs.stickerSidePx);
      final result = await encoder.encode(
        rgba,
        width: StickerSpecs.stickerSidePx,
        height: StickerSpecs.stickerSidePx,
        maxBytes: StickerSpecs.maxStaticStickerBytes,
      );

      _assertWebpSpec(
        result.bytes,
        sidePx: StickerSpecs.stickerSidePx,
        maxBytes: StickerSpecs.maxStaticStickerBytes,
        requireAlpha: true,
      );
      expect(WebPEncoder.defaultQualityLadder, contains(result.quality));
    });

    test('tray icon passes tray checks', () async {
      final rgba = _opaqueIconRgba(StickerSpecs.traySidePx);
      final result = await encoder.encode(
        rgba,
        width: StickerSpecs.traySidePx,
        height: StickerSpecs.traySidePx,
        maxBytes: StickerSpecs.maxTrayBytes,
        requireAlpha: false,
      );

      _assertWebpSpec(
        result.bytes,
        sidePx: StickerSpecs.traySidePx,
        maxBytes: StickerSpecs.maxTrayBytes,
        requireAlpha: false,
      );
      expect(WebPEncoder.defaultQualityLadder, contains(result.quality));
    });

    test('noisy image walks the ladder or fails cleanly', () async {
      final rgba = _noiseRgba(StickerSpecs.stickerSidePx);
      try {
        final result = await encoder.encode(
          rgba,
          width: StickerSpecs.stickerSidePx,
          height: StickerSpecs.stickerSidePx,
          maxBytes: StickerSpecs.maxStaticStickerBytes,
        );
        // ignore: avoid_print
        print(
          'noise encode succeeded: ${result.bytes.length} bytes '
          'at quality ${result.quality}',
        );
        _assertWebpSpec(
          result.bytes,
          sidePx: StickerSpecs.stickerSidePx,
          maxBytes: StickerSpecs.maxStaticStickerBytes,
          requireAlpha: true,
        );
        expect(result.quality, lessThan(95));
      } on WebpEncodeException catch (e) {
        // ignore: avoid_print
        print('noise encode failed: code=${e.code} message=${e.message}');
        expect(e.code, 'too_large');
      }
    });

    test('alpha survives round trip', () async {
      final rgba = _halfTransparentRgba(StickerSpecs.stickerSidePx);
      final result = await encoder.encode(
        rgba,
        width: StickerSpecs.stickerSidePx,
        height: StickerSpecs.stickerSidePx,
        maxBytes: StickerSpecs.maxStaticStickerBytes,
      );

      _assertWebpSpec(
        result.bytes,
        sidePx: StickerSpecs.stickerSidePx,
        maxBytes: StickerSpecs.maxStaticStickerBytes,
        requireAlpha: true,
      );
    });

    test('semi-transparent pixels decode with straight (uninflated) RGB',
        () async {
      // Regression for the encoder channel's straight-alpha contract
      // (webp_encoder.dart): a flat mid-gray at alpha 128. If the Android
      // bitmap were treated as premultiplied (the pre-fix behaviour),
      // compress would un-premultiply on encode and the decoded RGB would
      // inflate toward 255. Flat color survives lossy WebP almost exactly,
      // so a wide tolerance still separates 128 (fixed) from ~255 (bug).
      const side = StickerSpecs.stickerSidePx;
      final rgba = Uint8List(side * side * 4);
      for (var i = 0; i < rgba.length; i += 4) {
        rgba[i] = 128;
        rgba[i + 1] = 128;
        rgba[i + 2] = 128;
        rgba[i + 3] = 128;
      }
      final result = await encoder.encode(
        rgba,
        width: side,
        height: side,
        maxBytes: StickerSpecs.maxStaticStickerBytes,
      );

      final codec = await ui.instantiateImageCodec(result.bytes);
      final frame = await codec.getNextFrame();
      final decoded = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      codec.dispose();
      expect(decoded, isNotNull);
      final pixels = decoded!.buffer.asUint8List();
      // Probe the image centre, well away from any edge artifacts.
      final probe = ((side ~/ 2) * side + side ~/ 2) * 4;
      for (var channel = 0; channel < 3; channel++) {
        expect(
          pixels[probe + channel],
          inInclusiveRange(98, 158),
          reason: 'channel $channel inflated — premultiply regression',
        );
      }
      expect(pixels[probe + 3], inInclusiveRange(98, 158));
    });

    test('bad quality ladder input fails fast', () async {
      final rgba = _softEdgedDiscRgba(StickerSpecs.stickerSidePx);
      await expectLater(
        encoder.encode(
          rgba,
          width: StickerSpecs.stickerSidePx,
          height: StickerSpecs.stickerSidePx,
          maxBytes: StickerSpecs.maxStaticStickerBytes,
          qualityLadder: [],
        ),
        throwsA(
          isA<WebpEncodeException>().having((e) => e.code, 'code', 'bad_input'),
        ),
      );
    });
  });
}
