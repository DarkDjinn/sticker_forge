import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sticker_forge/common/animated_image_bytes.dart';

// --- Fixtures ----------------------------------------------------------------

Uint8List _buildGif({
  required List<img.ColorRgba8> colors,
  required List<int> delaysCentiseconds,
  int width = 60,
  int height = 40,
}) {
  assert(colors.length == delaysCentiseconds.length);
  final encoder = img.GifEncoder();
  for (var i = 0; i < colors.length; i++) {
    final frame = img.Image(width: width, height: height, numChannels: 4);
    img.fill(frame, color: colors[i]);
    encoder.addFrame(frame, duration: delaysCentiseconds[i]);
  }
  return encoder.finish()!;
}

Future<Uint8List> _opaquePng({int width = 20, int height = 20}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
}

/// Hand-built RIFF container with a `WEBP` fourcc at offset 8.
Uint8List _buildWebpRiff({required bool animated}) {
  final payload = animated
      ? <int>[0x41, 0x4E, 0x49, 0x4D, 0x00, 0x00, 0x00, 0x00]
      : <int>[0x56, 0x50, 0x38, 0x20];
  final chunkSize = 4 + payload.length;
  return Uint8List.fromList([
    0x52, 0x49, 0x46, 0x46,
    chunkSize & 0xFF,
    (chunkSize >> 8) & 0xFF,
    (chunkSize >> 16) & 0xFF,
    (chunkSize >> 24) & 0xFF,
    0x57, 0x45, 0x42, 0x50,
    ...payload,
  ]);
}

Future<(int width, int height)> _decodePngDimensions(Uint8List bytes) async {
  ui.Codec? codec;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      return (image.width, image.height);
    } finally {
      image.dispose();
    }
  } finally {
    codec?.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('hasGifSignature', () {
    test('true for GIF87a header', () {
      expect(
        hasGifSignature(Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x37, 0x61])),
        isTrue,
      );
    });

    test('true for GIF89a header', () {
      expect(
        hasGifSignature(Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61])),
        isTrue,
      );
    });

    test('false for PNG', () async {
      final png = await _opaquePng();
      expect(hasGifSignature(png), isFalse);
    });

    test('false for fewer than 6 bytes', () {
      expect(hasGifSignature(Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x37])), isFalse);
    });
  });

  group('hasWebpSignature', () {
    test('true for RIFF....WEBP with 12+ bytes', () {
      expect(hasWebpSignature(_buildWebpRiff(animated: false)), isTrue);
    });

    test('false for too few bytes', () {
      expect(hasWebpSignature(Uint8List(11)), isFalse);
    });

    test('false for non-WebP payload', () async {
      final png = await _opaquePng();
      expect(hasWebpSignature(png), isFalse);
    });
  });

  group('hasAnimatedWebpSignature', () {
    test('true when WebP contains ASCII ANIM', () {
      expect(hasAnimatedWebpSignature(_buildWebpRiff(animated: true)), isTrue);
    });

    test('false for VP8-only WebP without ANIM', () {
      expect(hasAnimatedWebpSignature(_buildWebpRiff(animated: false)), isFalse);
    });
  });

  group('looksLikeAnimatedContainer', () {
    test('true for GIF headers', () {
      expect(
        looksLikeAnimatedContainer(
          Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]),
        ),
        isTrue,
      );
    });

    test('true for ANIM WebP', () {
      expect(
        looksLikeAnimatedContainer(_buildWebpRiff(animated: true)),
        isTrue,
      );
    });

    test('false for PNG', () async {
      final png = await _opaquePng();
      expect(looksLikeAnimatedContainer(png), isFalse);
    });
  });

  group('isMultiFrameImage', () {
    test('true for a 2-frame GIF', () async {
      final gif = _buildGif(
        colors: [
          img.ColorRgba8(255, 0, 0, 255),
          img.ColorRgba8(0, 255, 0, 255),
        ],
        delaysCentiseconds: [10, 10],
      );
      expect(await isMultiFrameImage(gif), isTrue);
    });

    test('false for a 1-frame PNG', () async {
      final png = await _opaquePng();
      expect(await isMultiFrameImage(png), isFalse);
    });
  });

  group('downscaleStillIfNeeded', () {
    test('returns same bytes when long side is already within maxDimension', () async {
      final png = await _opaquePng(width: 20, height: 20);
      final result = await downscaleStillIfNeeded(png, maxDimension: 512);
      expect(identical(result, png), isTrue);
    });

    test('downscales PNG when long side exceeds maxDimension', () async {
      const sourceWidth = 800;
      const sourceHeight = 600;
      const maxDimension = 512.0;
      final png = await _opaquePng(width: sourceWidth, height: sourceHeight);

      final result = await downscaleStillIfNeeded(png, maxDimension: maxDimension);
      final (width, height) = await _decodePngDimensions(result);

      final longSide = width > height ? width : height;
      expect(longSide, lessThanOrEqualTo(maxDimension.round()));
      expect(width, lessThanOrEqualTo(sourceWidth));
      expect(height, lessThanOrEqualTo(sourceHeight));
      expect(
        (width / height).toStringAsFixed(3),
        (sourceWidth / sourceHeight).toStringAsFixed(3),
      );
    });

    test('returns same bytes for a multi-frame GIF', () async {
      final gif = _buildGif(
        colors: [
          img.ColorRgba8(255, 0, 0, 255),
          img.ColorRgba8(0, 255, 0, 255),
        ],
        delaysCentiseconds: [10, 10],
      );
      final result = await downscaleStillIfNeeded(gif, maxDimension: 512);
      expect(identical(result, gif), isTrue);
    });

    test('throws ArgumentError when maxDimension is 0', () async {
      final png = await _opaquePng();
      expect(
        () => downscaleStillIfNeeded(png, maxDimension: 0),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws ArgumentError when maxDimension is negative', () async {
      final png = await _opaquePng();
      expect(
        () => downscaleStillIfNeeded(png, maxDimension: -1),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws ArgumentError when maxDimension is NaN', () async {
      final png = await _opaquePng();
      expect(
        () => downscaleStillIfNeeded(png, maxDimension: double.nan),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
