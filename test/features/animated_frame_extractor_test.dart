// Tests for AnimatedFrameExtractor: GIF decode -> contain-fit -> normalized
// durations, per the frozen rules in animated_frame_extractor.dart's library
// doc.
//
// GIF fixtures are synthesized with package:image (dev dependency): solid-
// color RGBA frames encoded via GifEncoder, with per-frame delays passed in
// whole centiseconds (GIF's native delay unit).
//
// Plain test() bodies on purpose: real dart:ui codec work hangs under the
// fake-async clock inside testWidgets (see the M5 hang postmortem,
// .architect/m5-editor-0826/reviews/round-3.md).

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/export/animated_frame_extractor.dart';

// --- GIF fixture builder ----------------------------------------------------

/// Builds a GIF with one solid-color frame per entry in [colors], each shown
/// for the matching [delaysCentiseconds] (GIF delays are natively 1/100 sec).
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

/// A GIF of [frameCount] identical solid-color frames, all with the same
/// [delayCentiseconds] — for tests that only care about counts/durations.
Uint8List _uniformGif({
  required int frameCount,
  required int delayCentiseconds,
  int width = 60,
  int height = 40,
}) {
  return _buildGif(
    colors: List.filled(frameCount, img.ColorRgba8(200, 40, 40, 255)),
    delaysCentiseconds: List.filled(frameCount, delayCentiseconds),
    width: width,
    height: height,
  );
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

// --- Pixel probes ------------------------------------------------------------

int _alphaAt(Uint8List rgba, {required int x, required int y, required int side}) {
  return rgba[(y * side + x) * 4 + 3];
}

List<int> _rgbAt(Uint8List rgba, {required int x, required int y, required int side}) {
  final i = (y * side + x) * 4;
  return [rgba[i], rgba[i + 1], rgba[i + 2]];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const extractor = AnimatedFrameExtractor();
  const side = StickerSpecs.stickerSidePx;

  group('happy path', () {
    test('3-frame GIF: distinct colors, 100ms each, contain-fit letterboxed', () async {
      final bytes = _buildGif(
        colors: [
          img.ColorRgba8(255, 0, 0, 255),
          img.ColorRgba8(0, 255, 0, 255),
          img.ColorRgba8(0, 0, 255, 255),
        ],
        delaysCentiseconds: [10, 10, 10],
        width: 60,
        height: 40,
      );

      final result = await extractor.extract(bytes);

      expect(result.sourceFrameCount, 3);
      expect(result.durationsMs, [100, 100, 100]);
      expect(result.wasTrimmed, isFalse);
      expect(result.frames, hasLength(3));
      for (final frame in result.frames) {
        expect(frame.length, side * side * 4);
      }

      // 60x40 scaled to fit 512 keeps the 60x40 aspect: width fills edge to
      // edge, height (~341px) is letterboxed top/bottom.
      const expectedRgb = [
        [255, 0, 0],
        [0, 255, 0],
        [0, 0, 255],
      ];
      for (var i = 0; i < 3; i++) {
        final frame = result.frames[i];
        expect(
          _alphaAt(frame, x: 4, y: 4, side: side),
          0,
          reason: 'top-left corner should be letterboxed transparent',
        );
        expect(
          _alphaAt(frame, x: side ~/ 2, y: side ~/ 2, side: side),
          255,
          reason: 'center should be opaque (straight alpha readback)',
        );
        final rgb = _rgbAt(frame, x: side ~/ 2, y: side ~/ 2, side: side);
        expect(rgb, expectedRgb[i], reason: 'frame $i center color');
      }
    });

    test('zero-delay frames normalize to 100ms (rule 1)', () async {
      final bytes = _buildGif(
        colors: [
          img.ColorRgba8(255, 0, 0, 255),
          img.ColorRgba8(0, 255, 0, 255),
        ],
        delaysCentiseconds: [0, 0],
      );

      final result = await extractor.extract(bytes);

      expect(result.durationsMs, [100, 100]);
      expect(result.sourceFrameCount, 2);
      expect(result.wasTrimmed, isFalse);
    });

    test('a 10ms raw delay normalizes to 100ms (rule 1 exact boundary)', () async {
      // delayCentiseconds 1 -> 10ms raw, exactly at the "<= 10ms" threshold.
      final bytes = _buildGif(
        colors: [
          img.ColorRgba8(255, 0, 0, 255),
          img.ColorRgba8(0, 255, 0, 255),
        ],
        delaysCentiseconds: [1, 10],
      );

      final result = await extractor.extract(bytes);

      expect(result.durationsMs, [100, 100]);
      expect(result.wasTrimmed, isFalse);
    });
  });

  group('rule 2 — 10 s total cap', () {
    test('150 frames x 100ms (15s) truncates at 10s total', () async {
      final bytes = _uniformGif(frameCount: 150, delayCentiseconds: 10);

      final result = await extractor.extract(bytes);

      expect(result.sourceFrameCount, 150);
      expect(result.wasTrimmed, isTrue);
      // Frame 101 (0-based index 100) would start at exactly 10 000ms, so it
      // has zero room left and is dropped instead of clamped; 100 frames
      // survive with their full, unclamped 100ms durations.
      expect(result.durationsMs, List.filled(100, 100));
      expect(result.frames, hasLength(100));
      expect(result.totalDurationMs, 10000);
      expect(result.totalDurationMs, lessThanOrEqualTo(StickerSpecs.maxAnimationTotalMs));
    });

    test('a frame with zero room left (clamp < 8ms) is dropped, not clamped-kept', () async {
      // 20 frames x 500ms = exactly 10 000ms; the 21st frame starts at
      // 10 000ms with zero room, so its clamp (0ms) is below the 8ms floor
      // and it is dropped outright rather than kept with a near-zero
      // duration. (GIF delays are whole centiseconds, so every normalized
      // duration here is a multiple of 10ms — the only reachable "clamp
      // under 8ms" case is a clamp of exactly 0ms landing on the boundary.)
      final bytes = _uniformGif(frameCount: 21, delayCentiseconds: 50);

      final result = await extractor.extract(bytes);

      expect(result.sourceFrameCount, 21);
      expect(result.wasTrimmed, isTrue);
      expect(result.durationsMs, List.filled(20, 500));
      expect(result.frames, hasLength(20));
      expect(result.totalDurationMs, 10000);
      expect(result.totalDurationMs, lessThanOrEqualTo(StickerSpecs.maxAnimationTotalMs));
    });

    test('the boundary frame is clamped-and-kept when the clamp is >= 8ms', () async {
      // 3 frames x 4000ms: frame 2 (0-based index 2) starts at 8000ms, would
      // end at 12000ms, so it's clamped to 2000ms (>= 8ms) and kept rather
      // than dropped.
      final bytes = _uniformGif(frameCount: 3, delayCentiseconds: 400);

      final result = await extractor.extract(bytes);

      expect(result.sourceFrameCount, 3);
      expect(result.wasTrimmed, isTrue);
      expect(result.durationsMs, [4000, 4000, 2000]);
      expect(result.frames, hasLength(3));
      expect(result.totalDurationMs, 10000);
    });
  });

  group('rule 3 — thin an oversized survivor list evenly', () {
    test('12 frames, maxFrames 5 -> k=3, keeps indices 0,3,6,9', () async {
      final colors = List.generate(12, (i) => img.ColorRgba8(i * 20, 0, 255 - i * 20, 255));
      final bytes = _buildGif(
        colors: colors,
        delaysCentiseconds: List.filled(12, 5), // 50ms each, 600ms total
      );

      final result = await extractor.extract(bytes, maxFrames: 5);

      expect(result.sourceFrameCount, 12);
      expect(result.wasTrimmed, isTrue);
      expect(result.frames, hasLength(4));
      // Each surviving frame absorbs its two thinned successors' durations:
      // 50ms x 3 = 150ms per kept frame.
      expect(result.durationsMs, [150, 150, 150, 150]);
      expect(
        result.totalDurationMs,
        600,
        reason: 'rule 3 must not change the total duration',
      );

      // Kept source indices are 0, 3, 6, 9 — verify by center color.
      const keptIndices = [0, 3, 6, 9];
      for (var i = 0; i < keptIndices.length; i++) {
        final expected = colors[keptIndices[i]];
        final rgb = _rgbAt(result.frames[i], x: side ~/ 2, y: side ~/ 2, side: side);
        expect(
          rgb,
          [expected.r.toInt(), expected.g.toInt(), expected.b.toInt()],
          reason: 'kept frame $i should be source frame ${keptIndices[i]}',
        );
      }
    });
  });

  group('failures', () {
    test(
      "fewer than 2 survivors after rule 2 throws 'not_animated'",
      () async {
        // First frame is 10 000ms (delayCentiseconds 1000) alone; the 100ms
        // second frame starts at 10 000ms with zero room and is dropped, so
        // only 1 frame survives rule 2 — not enough to animate.
        final bytes = _buildGif(
          colors: [
            img.ColorRgba8(255, 0, 0, 255),
            img.ColorRgba8(0, 255, 0, 255),
          ],
          delaysCentiseconds: [1000, 10],
        );

        await expectLater(
          extractor.extract(bytes),
          throwsA(
            isA<AnimatedExtractException>()
                .having((e) => e.code, 'code', 'not_animated')
                .having(
                  (e) => e.message,
                  'message',
                  'Only one frame fits in the 10-second limit — import it as a regular sticker',
                ),
          ),
        );
      },
    );

    test("a single-frame PNG throws 'not_animated'", () async {
      final png = await _opaquePng();

      await expectLater(
        extractor.extract(png),
        throwsA(
          isA<AnimatedExtractException>().having((e) => e.code, 'code', 'not_animated'),
        ),
      );
    });

    test("garbage bytes throw 'unreadable_image'", () async {
      await expectLater(
        extractor.extract(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8])),
        throwsA(
          isA<AnimatedExtractException>().having((e) => e.code, 'code', 'unreadable_image'),
        ),
      );
    });

    test("empty bytes throw 'unreadable_image'", () async {
      await expectLater(
        extractor.extract(Uint8List(0)),
        throwsA(
          isA<AnimatedExtractException>().having((e) => e.code, 'code', 'unreadable_image'),
        ),
      );
    });
  });
}
