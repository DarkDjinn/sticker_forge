// On-device integration tests for the animated WebP encoder platform channel
// — requires a real Android/iOS device or emulator with the native
// WebPAnimEncoder wrapper built in.
//
// These drive the RAW channel (not the Dart wrapper) so a failure points at
// the platform side rather than at the quality/fps ladder on top of it.

import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sticker_forge/domain/asset_inspector.dart';
import 'package:sticker_forge/domain/pack_validator.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';

const _channel = MethodChannel('com.stickerforge/animated_webp_encoder');
const _encodeMethod = 'encodeAnimated';

const _side = StickerSpecs.stickerSidePx;
const _frameCount = 8;
const _frameDurationMs = 100;
const _quality = 70.0;

/// A flat, semi-transparent square that every frame carries unchanged, well
/// away from the moving disc. Because it never changes, libwebp leaves it out
/// of the inter-frame rectangles, so probing it measures the encoder's alpha
/// handling rather than lossy edge noise or frame blending.
const _probeLeft = 32;
const _probeTop = 32;
const _probeSize = 64;
const _probeRgb = 128;
const _probeAlpha = 128;

/// Straight-alpha tolerance around [_probeRgb]. Wide enough for lossy WebP on
/// a flat colour, narrow enough to separate 128 from the ~255 an accidental
/// premultiply round trip would produce.
const _probeTolerance = 30;

const _discRadius = 60.0;
const _discEdgeWidth = 20.0;
const _discCenterY = 320.0;
const _discFirstCenterX = 96.0;
const _discStepX = 40.0;

final _isBadInput =
    isA<PlatformException>().having((e) => e.code, 'code', 'bad_input');

bool _isInProbePatch(int x, int y) =>
    x >= _probeLeft &&
    x < _probeLeft + _probeSize &&
    y >= _probeTop &&
    y < _probeTop + _probeSize;

/// Frame [index] of the fixture animation: a soft-edged disc travelling left
/// to right over a transparent background, plus the constant probe patch.
Uint8List _movingDiscFrame(int index) {
  final rgba = Uint8List(_side * _side * 4);
  final centerX = _discFirstCenterX + _discStepX * index;
  final red = 40 + index * 20;
  final green = 200 - index * 10;

  for (var y = 0; y < _side; y++) {
    for (var x = 0; x < _side; x++) {
      final idx = (y * _side + x) * 4;
      if (_isInProbePatch(x, y)) {
        rgba[idx] = _probeRgb;
        rgba[idx + 1] = _probeRgb;
        rgba[idx + 2] = _probeRgb;
        rgba[idx + 3] = _probeAlpha;
        continue;
      }
      final dx = x - centerX;
      final dy = y - _discCenterY;
      final dist = sqrt(dx * dx + dy * dy);
      if (dist > _discRadius) {
        continue; // Fully transparent background.
      }
      final coverage = dist <= _discRadius - _discEdgeWidth
          ? 1.0
          : (_discRadius - dist) / _discEdgeWidth;
      rgba[idx] = red;
      rgba[idx + 1] = green;
      rgba[idx + 2] = 90;
      rgba[idx + 3] = (255 * coverage).round().clamp(0, 255);
    }
  }
  return rgba;
}

Future<Uint8List> _encodeAnimated({
  required List<Uint8List> frames,
  required int width,
  required int height,
  required List<int> durationsMs,
  double quality = _quality,
}) async {
  final bytes = await _channel.invokeMethod<Uint8List>(_encodeMethod, {
    'frames': frames,
    'width': width,
    'height': height,
    'durationsMs': durationsMs,
    'quality': quality,
  });
  if (bytes == null) {
    fail('Channel returned null instead of animated WebP bytes');
  }
  return bytes;
}

class _DecodedFrame {
  final Duration duration;

  /// Straight (unpremultiplied) RGBA of the fully composited frame.
  final Uint8List straightRgba;

  const _DecodedFrame({required this.duration, required this.straightRgba});
}

Future<List<_DecodedFrame>> _decodeAllFrames(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frames = <_DecodedFrame>[];
    for (var index = 0; index < codec.frameCount; index++) {
      final frame = await codec.getNextFrame();
      final pixels = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      frame.image.dispose();
      if (pixels == null) {
        fail('Frame $index decoded to no pixel data');
      }
      frames.add(
        _DecodedFrame(
          duration: frame.duration,
          straightRgba: pixels.buffer.asUint8List(
            pixels.offsetInBytes,
            pixels.lengthInBytes,
          ),
        ),
      );
    }
    return frames;
  } finally {
    codec.dispose();
  }
}

int _pixelOffset(int x, int y) => (y * _side + x) * 4;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('animated WebP encoder channel on-device integration', () {
    late Uint8List encoded;

    setUpAll(() async {
      encoded = await _encodeAnimated(
        frames: List<Uint8List>.generate(_frameCount, _movingDiscFrame),
        width: _side,
        height: _side,
        durationsMs: List<int>.filled(_frameCount, _frameDurationMs),
      );
    });

    test('produces an animated ${_side}x$_side WebP with alpha', () {
      const inspector = AssetInspector();
      final info = inspector.inspect(encoded);
      expect(info.format, ImageFormat.webp);
      expect(info.width, _side);
      expect(info.height, _side);
      expect(info.isAnimated, isTrue);
      expect(info.hasAlpha, isTrue);
      expect(
        encoded.length,
        lessThanOrEqualTo(StickerSpecs.maxAnimatedStickerBytes),
      );
      // ignore: avoid_print
      print(
        'animated encode: ${encoded.length} bytes at quality $_quality '
        '($_frameCount frames)',
      );
    });

    test('round-trips frame count, per-frame durations and straight alpha',
        () async {
      final frames = await _decodeAllFrames(encoded);
      expect(frames, hasLength(_frameCount));
      for (var index = 0; index < frames.length; index++) {
        expect(
          frames[index].duration.inMilliseconds,
          _frameDurationMs,
          reason: 'frame $index duration',
        );
      }

      // Regression for the straight-alpha contract (animated_webp_encoder.dart).
      // If any step of the native path treated the input as premultiplied, the
      // decode would un-premultiply it and inflate the probe's RGB toward 255.
      final pixels = frames[1].straightRgba;
      final probe = _pixelOffset(
        _probeLeft + _probeSize ~/ 2,
        _probeTop + _probeSize ~/ 2,
      );
      final expectedRange = inInclusiveRange(
        _probeRgb - _probeTolerance,
        _probeRgb + _probeTolerance,
      );
      // ignore: avoid_print
      print(
        'decoded ${frames.length} frames, durations '
        '${frames.map((f) => f.duration.inMilliseconds).toList()}, '
        'frame 1 probe RGBA '
        '${pixels.sublist(probe, probe + 4)} (input was '
        '[$_probeRgb, $_probeRgb, $_probeRgb, $_probeAlpha])',
      );
      for (var channel = 0; channel < 3; channel++) {
        expect(
          pixels[probe + channel],
          expectedRange,
          reason: 'channel $channel inflated — premultiply regression',
        );
      }
      expect(pixels[probe + 3], expectedRange, reason: 'probe alpha');
    });
  });

  group('animated WebP encoder channel rejects malformed input', () {
    const side = 8;
    final frame = Uint8List(side * side * 4);

    test('empty frame list', () async {
      await expectLater(
        _encodeAnimated(
          frames: const <Uint8List>[],
          width: side,
          height: side,
          durationsMs: const <int>[],
        ),
        throwsA(_isBadInput),
      );
    });

    test('durations length does not match frame count', () async {
      await expectLater(
        _encodeAnimated(
          frames: <Uint8List>[frame, frame],
          width: side,
          height: side,
          durationsMs: const <int>[_frameDurationMs],
        ),
        throwsA(_isBadInput),
      );
    });

    test('frame byte length does not match dimensions', () async {
      await expectLater(
        _encodeAnimated(
          frames: <Uint8List>[Uint8List(side * side * 4 - 1)],
          width: side,
          height: side,
          durationsMs: const <int>[_frameDurationMs],
        ),
        throwsA(_isBadInput),
      );
    });
  });
}
