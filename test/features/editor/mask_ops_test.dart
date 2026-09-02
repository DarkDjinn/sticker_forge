// Tests for mask_ops: alpha application, brush-stroke baking, exact Euclidean
// dilation and the emptiness scan. Pure logic, so plain test() with no binding
// and no widgets.
//
// Two independent reference implementations live here and are deliberately
// written in the naive, obviously-correct way (min-distance-to-polyline for
// strokes, O(w*h*r^2) neighbourhood scan for dilation) so they check the fast
// algorithms in mask_ops.dart rather than restating them.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/features/editor/mask_ops.dart';

// --- Helpers ---

Uint8List filledMask(int width, int height, int value) =>
    Uint8List(width * height)..fillRange(0, width * height, value);

int at(Uint8List mask, int width, int x, int y) => mask[y * width + x];

/// Distance from (px, py) to the segment (ax, ay)-(bx, by).
double distanceToSegment(
  double px,
  double py,
  double ax,
  double ay,
  double bx,
  double by,
) {
  final abx = bx - ax;
  final aby = by - ay;
  final lengthSq = abx * abx + aby * aby;
  var t = 0.0;
  if (lengthSq > 0) {
    t = ((px - ax) * abx + (py - ay) * aby) / lengthSq;
    t = math.max(0.0, math.min(1.0, t));
  }
  final dx = px - (ax + abx * t);
  final dy = py - (ay + aby * t);
  return math.sqrt(dx * dx + dy * dy);
}

/// Reference stroke bake: for every pixel take the distance to the *whole*
/// polyline first, then composite once. mask_ops paints segment by segment, so
/// agreeing with this proves overlapping segments never double-apply.
Uint8List referenceStroke(
  Uint8List mask,
  int width,
  int height, {
  required List<double> points,
  required double radius,
  required BrushMode mode,
  double softness = 2.0,
}) {
  final result = Uint8List.fromList(mask);
  final falloff = math.max(0.0, softness);
  final pointCount = points.length ~/ 2;
  final segments = <List<double>>[];
  if (pointCount == 1) {
    segments.add([points[0], points[1], points[0], points[1]]);
  } else {
    for (var i = 0; i < pointCount - 1; i++) {
      segments.add([
        points[i * 2],
        points[i * 2 + 1],
        points[i * 2 + 2],
        points[i * 2 + 3],
      ]);
    }
  }

  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      var distance = double.infinity;
      for (final segment in segments) {
        distance = math.min(
          distance,
          distanceToSegment(
            x.toDouble(),
            y.toDouble(),
            segment[0],
            segment[1],
            segment[2],
            segment[3],
          ),
        );
      }

      double coverage;
      if (distance > radius) {
        coverage = 0.0;
      } else if (falloff <= 0.0 || distance <= radius - falloff) {
        coverage = 1.0;
      } else {
        coverage = (radius - distance) / falloff;
      }

      final index = y * width + x;
      if (mode == BrushMode.erase) {
        final target = (255 * (1.0 - coverage)).round();
        if (target < result[index]) {
          result[index] = target;
        }
      } else {
        final target = (255 * coverage).round();
        if (target > result[index]) {
          result[index] = target;
        }
      }
    }
  }
  return result;
}

/// Reference dilation: brute-force O(w*h*r^2) neighbourhood scan.
Uint8List referenceDilate(
  Uint8List mask,
  int width,
  int height, {
  required double radius,
  int threshold = 128,
}) {
  final result = Uint8List(width * height);
  final radiusSq = radius * radius;
  final span = radius <= 0 ? 0 : radius.ceil();
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      var kept = false;
      for (var dy = -span; dy <= span && !kept; dy++) {
        final sy = y + dy;
        if (sy < 0 || sy >= height) {
          continue;
        }
        for (var dx = -span; dx <= span; dx++) {
          final sx = x + dx;
          if (sx < 0 || sx >= width) {
            continue;
          }
          if (dx * dx + dy * dy > radiusSq) {
            continue;
          }
          if (mask[sy * width + sx] >= threshold) {
            kept = true;
            break;
          }
        }
      }
      result[y * width + x] = kept ? 255 : 0;
    }
  }
  return result;
}

Uint8List randomMask(int width, int height, int seed, {double keep = 0.3}) {
  final random = math.Random(seed);
  final mask = Uint8List(width * height);
  for (var i = 0; i < mask.length; i++) {
    mask[i] = random.nextDouble() < keep ? 255 : 0;
  }
  return mask;
}

void main() {
  group('applyMaskInPlace', () {
    test('multiplies alpha by the mask and leaves colour alone', () {
      final rgba = Uint8List.fromList([
        10, 20, 30, 255, // fully kept
        40, 50, 60, 200, // fully removed
        70, 80, 90, 128, // half kept
        100, 110, 120, 10, // mostly kept
      ]);
      final mask = Uint8List.fromList([255, 0, 128, 200]);

      final result = applyMaskInPlace(rgba, mask);

      expect(result, same(rgba));
      expect(result, [
        10, 20, 30, 255, // 255 * 255 ~/ 255
        40, 50, 60, 0, // 200 * 0 ~/ 255
        70, 80, 90, 64, // 128 * 128 ~/ 255 == 64
        100, 110, 120, 7, // 10 * 200 ~/ 255 == 7
      ]);
    });

    test('a fully erased mask zeroes every alpha byte', () {
      final rgba = Uint8List(4 * 4)..fillRange(0, 16, 255);
      final result = applyMaskInPlace(rgba, Uint8List(4));

      for (var i = 0; i < 4; i++) {
        expect(result[i * 4 + 3], 0);
        expect(result[i * 4], 255);
      }
    });

    test('empty buffers are a no-op', () {
      expect(applyMaskInPlace(Uint8List(0), Uint8List(0)), isEmpty);
    });

    test('length mismatch throws ArgumentError', () {
      expect(
        () => applyMaskInPlace(Uint8List(15), Uint8List(4)),
        throwsArgumentError,
      );
      expect(
        () => applyMaskInPlace(Uint8List(17), Uint8List(4)),
        throwsArgumentError,
      );
      expect(
        () => applyMaskInPlace(Uint8List(4), Uint8List(0)),
        throwsArgumentError,
      );
    });
  });

  group('bakeStroke — single dab', () {
    const width = 41;
    const height = 41;
    const centre = 20;

    test('hard edge paints exactly the disc of the requested radius', () {
      final mask = filledMask(width, height, 255);
      const radius = 8.0;

      final result = bakeStroke(
        mask,
        width,
        height,
        points: const [20.0, 20.0, 20.0, 20.0],
        radius: radius,
        mode: BrushMode.erase,
        softness: 0,
      );

      expect(result, same(mask));
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final dx = x - centre;
          final dy = y - centre;
          final inside = dx * dx + dy * dy <= radius * radius;
          expect(
            at(result, width, x, y),
            inside ? 0 : 255,
            reason: 'pixel ($x, $y)',
          );
        }
      }
      // Spot-check the boundary the doc promises: inclusive at `radius`.
      expect(at(result, width, centre + 8, centre), 0);
      expect(at(result, width, centre + 9, centre), 255);
      expect(at(result, width, centre, centre - 8), 0);
    });

    test('soft edge falls off linearly and monotonically (erase)', () {
      final mask = filledMask(width, height, 255);
      bakeStroke(
        mask,
        width,
        height,
        points: const [20.0, 20.0, 20.0, 20.0],
        radius: 10,
        mode: BrushMode.erase,
        softness: 4,
      );

      final ray = [
        for (var d = 0; d <= 11; d++) at(mask, width, centre + d, centre),
      ];
      expect(ray, [0, 0, 0, 0, 0, 0, 0, 64, 128, 191, 255, 255]);
      for (var i = 1; i < ray.length; i++) {
        expect(ray[i], greaterThanOrEqualTo(ray[i - 1]));
      }
      // Radially symmetric.
      expect(at(mask, width, centre - 8, centre), 128);
      expect(at(mask, width, centre, centre + 8), 128);
      expect(at(mask, width, centre, centre - 8), 128);
    });

    test('soft edge falls off linearly and monotonically (restore)', () {
      final mask = filledMask(width, height, 0);
      bakeStroke(
        mask,
        width,
        height,
        points: const [20.0, 20.0, 20.0, 20.0],
        radius: 10,
        mode: BrushMode.restore,
        softness: 4,
      );

      final ray = [
        for (var d = 0; d <= 11; d++) at(mask, width, centre + d, centre),
      ];
      expect(ray, [255, 255, 255, 255, 255, 255, 255, 191, 128, 64, 0, 0]);
      for (var i = 1; i < ray.length; i++) {
        expect(ray[i], lessThanOrEqualTo(ray[i - 1]));
      }
    });

    test('a single point behaves like the same point repeated', () {
      final one = filledMask(width, height, 255);
      final two = filledMask(width, height, 255);

      bakeStroke(
        one,
        width,
        height,
        points: const [20.0, 20.0],
        radius: 6,
        mode: BrushMode.erase,
        softness: 3,
      );
      bakeStroke(
        two,
        width,
        height,
        points: const [20.0, 20.0, 20.0, 20.0],
        radius: 6,
        mode: BrushMode.erase,
        softness: 3,
      );

      expect(one, two);
      expect(at(one, width, centre, centre), 0);
    });

    test('erase then restore round-trips a hard-edged region', () {
      final mask = filledMask(width, height, 255);
      const dab = [14.0, 26.0, 27.0, 13.0];

      bakeStroke(
        mask,
        width,
        height,
        points: dab,
        radius: 5,
        mode: BrushMode.erase,
        softness: 0,
      );
      expect(at(mask, width, 14, 26), 0);
      expect(maskIsEmpty(mask), isFalse);

      bakeStroke(
        mask,
        width,
        height,
        points: dab,
        radius: 5,
        mode: BrushMode.restore,
        softness: 0,
      );
      expect(mask, filledMask(width, height, 255));
    });

    test('radius 0 paints nothing with a soft edge', () {
      final mask = filledMask(width, height, 255);
      bakeStroke(
        mask,
        width,
        height,
        points: const [20.0, 20.0, 20.0, 20.0],
        radius: 0,
        mode: BrushMode.erase,
      );
      expect(mask, filledMask(width, height, 255));
    });
  });

  group('bakeStroke — polylines', () {
    const width = 41;
    const height = 41;

    test('a two-segment corner is covered without a gap', () {
      const points = [10.0, 30.0, 30.0, 30.0, 30.0, 10.0];
      const radius = 3.0;
      final mask = filledMask(width, height, 255);

      bakeStroke(
        mask,
        width,
        height,
        points: points,
        radius: radius,
        mode: BrushMode.erase,
        softness: 0,
      );

      // The corner itself and the whole elbow neighbourhood are erased.
      expect(at(mask, width, 30, 30), 0);
      for (var y = 28; y <= 32; y++) {
        for (var x = 28; x <= 32; x++) {
          expect(at(mask, width, x, y), 0, reason: 'elbow pixel ($x, $y)');
        }
      }
      // And nothing beyond the brush is touched.
      expect(at(mask, width, 34, 30), 255);
      expect(at(mask, width, 10, 10), 255);
      expect(
        mask,
        referenceStroke(
          filledMask(width, height, 255),
          width,
          height,
          points: points,
          radius: radius,
          mode: BrushMode.erase,
          softness: 0,
        ),
      );
    });

    test('overlapping segments in one call do not double-apply', () {
      const points = [12.0, 20.0, 24.0, 20.0, 16.0, 20.0, 16.0, 28.0];
      const radius = 7.0;
      const softness = 5.0;

      for (final mode in BrushMode.values) {
        final start = filledMask(
          width,
          height,
          mode == BrushMode.erase ? 255 : 0,
        );
        final mask = Uint8List.fromList(start);
        bakeStroke(
          mask,
          width,
          height,
          points: points,
          radius: radius,
          mode: mode,
          softness: softness,
        );

        expect(
          mask,
          referenceStroke(
            start,
            width,
            height,
            points: points,
            radius: radius,
            mode: mode,
            softness: softness,
          ),
          reason: 'mode $mode',
        );
      }
    });

    test('repeating a dab within one call matches a single dab', () {
      const radius = 9.0;
      const softness = 6.0;
      final once = filledMask(width, height, 255);
      final thrice = filledMask(width, height, 255);

      bakeStroke(
        once,
        width,
        height,
        points: const [20.0, 20.0, 20.0, 20.0],
        radius: radius,
        mode: BrushMode.erase,
        softness: softness,
      );
      bakeStroke(
        thrice,
        width,
        height,
        points: const [20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 20.0],
        radius: radius,
        mode: BrushMode.erase,
        softness: softness,
      );

      expect(thrice, once);
      // Partial coverage stayed partial instead of compounding.
      expect(at(once, width, 20 + 6, 20), inExclusiveRange(0, 255));
    });

    test('mid-stroke values stay clamped to the byte range', () {
      const points = [5.0, 5.0, 35.0, 35.0, 5.0, 35.0];
      final erased = filledMask(width, height, 130);
      bakeStroke(
        erased,
        width,
        height,
        points: points,
        radius: 6,
        mode: BrushMode.erase,
        softness: 4,
      );
      final restored = filledMask(width, height, 130);
      bakeStroke(
        restored,
        width,
        height,
        points: points,
        radius: 6,
        mode: BrushMode.restore,
        softness: 4,
      );

      for (var i = 0; i < erased.length; i++) {
        // Erase never brightens, restore never darkens, both stay in range.
        expect(erased[i], inInclusiveRange(0, 130));
        expect(restored[i], inInclusiveRange(130, 255));
      }
      expect(at(erased, width, 20, 20), 0);
      expect(at(restored, width, 5, 35), 255);
    });

    test('out-of-bounds points are clipped, not rejected', () {
      const points = [-6.0, -6.0, 3.0, 3.0, 60.0, 60.0];
      const radius = 4.0;
      final mask = filledMask(width, height, 255);

      bakeStroke(
        mask,
        width,
        height,
        points: points,
        radius: radius,
        mode: BrushMode.erase,
        softness: 0,
      );

      expect(at(mask, width, 0, 0), 0);
      expect(at(mask, width, width - 1, height - 1), 0);
      expect(
        mask,
        referenceStroke(
          filledMask(width, height, 255),
          width,
          height,
          points: points,
          radius: radius,
          mode: BrushMode.erase,
          softness: 0,
        ),
      );
    });

    test('a fully off-canvas stroke changes nothing', () {
      final mask = filledMask(width, height, 255);
      bakeStroke(
        mask,
        width,
        height,
        points: const [-50.0, -50.0, -40.0, -50.0],
        radius: 5,
        mode: BrushMode.erase,
      );
      expect(mask, filledMask(width, height, 255));
    });
  });

  group('bakeStroke — input validation', () {
    final mask = filledMask(4, 4, 255);

    test('empty or odd-length points throw ArgumentError', () {
      expect(
        () => bakeStroke(
          mask,
          4,
          4,
          points: const [],
          radius: 2,
          mode: BrushMode.erase,
        ),
        throwsArgumentError,
      );
      expect(
        () => bakeStroke(
          mask,
          4,
          4,
          points: const [1.0, 2.0, 3.0],
          radius: 2,
          mode: BrushMode.erase,
        ),
        throwsArgumentError,
      );
    });

    test('non-finite geometry throws ArgumentError', () {
      expect(
        () => bakeStroke(
          mask,
          4,
          4,
          points: [1.0, double.nan],
          radius: 2,
          mode: BrushMode.erase,
        ),
        throwsArgumentError,
      );
      expect(
        () => bakeStroke(
          mask,
          4,
          4,
          points: const [1.0, 1.0],
          radius: double.infinity,
          mode: BrushMode.erase,
        ),
        throwsArgumentError,
      );
      expect(
        () => bakeStroke(
          mask,
          4,
          4,
          points: const [1.0, 1.0],
          radius: -1,
          mode: BrushMode.erase,
        ),
        throwsArgumentError,
      );
      expect(
        () => bakeStroke(
          mask,
          4,
          4,
          points: const [1.0, 1.0],
          radius: 2,
          mode: BrushMode.erase,
          softness: double.nan,
        ),
        throwsArgumentError,
      );
    });

    test('mask length must match the dimensions', () {
      expect(
        () => bakeStroke(
          Uint8List(15),
          4,
          4,
          points: const [1.0, 1.0],
          radius: 2,
          mode: BrushMode.erase,
        ),
        throwsArgumentError,
      );
    });
  });

  group('dilateMask', () {
    test('radius <= 0 just binarizes at the threshold', () {
      final mask = Uint8List.fromList([0, 127, 128, 255]);

      expect(dilateMask(mask, 4, 1, radius: 0), [0, 0, 255, 255]);
      expect(dilateMask(mask, 4, 1, radius: -3), [0, 0, 255, 255]);
      expect(dilateMask(mask, 4, 1, radius: 0, threshold: 127), [
        0,
        255,
        255,
        255,
      ]);
    });

    test('one pixel grows into a disc of the requested radius', () {
      const width = 31;
      const height = 31;
      const centre = 15;
      const radius = 4.0;
      final mask = Uint8List(width * height);
      mask[centre * width + centre] = 255;

      final result = dilateMask(mask, width, height, radius: radius);

      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final dx = x - centre;
          final dy = y - centre;
          final inside = dx * dx + dy * dy <= radius * radius;
          expect(
            at(result, width, x, y),
            inside ? 255 : 0,
            reason: 'pixel ($x, $y)',
          );
        }
      }
      // Exact Euclidean boundary checks: 4 in, 5 out, (2,3)=13 in, (3,3)=18 out.
      expect(at(result, width, centre + 4, centre), 255);
      expect(at(result, width, centre + 5, centre), 0);
      expect(at(result, width, centre - 4, centre), 255);
      expect(at(result, width, centre + 2, centre + 3), 255);
      expect(at(result, width, centre + 3, centre + 3), 0);
      // The source mask is untouched (dilateMask returns a new buffer).
      expect(mask[centre * width + centre], 255);
      expect(mask[centre * width + centre + 4], 0);
    });

    test('matches the brute-force reference on random masks', () {
      const cases = [
        [32, 32, 1],
        [32, 32, 2],
        [17, 9, 3],
        [9, 17, 4],
        [1, 40, 5], // single column: the row pass has nothing to spread
        [40, 1, 6], // single row: likewise for the column pass
      ];
      const radii = [0.5, 1.5, 4.0, 10.0];

      for (final dims in cases) {
        final width = dims[0];
        final height = dims[1];
        // A sparse mask (few seeds, long distances) stresses the parabola
        // hull much harder than a dense one.
        for (final keep in [0.02, 0.12, 0.6]) {
          final mask = randomMask(width, height, dims[2], keep: keep);
          for (final radius in radii) {
            expect(
              dilateMask(mask, width, height, radius: radius),
              referenceDilate(mask, width, height, radius: radius),
              reason:
                  '${width}x$height seed ${dims[2]} keep $keep radius $radius',
            );
          }
        }
      }
    });

    test('matches the reference on masks with grey values and a threshold', () {
      const width = 24;
      const height = 24;
      final random = math.Random(7);
      final mask = Uint8List(width * height);
      for (var i = 0; i < mask.length; i++) {
        mask[i] = random.nextInt(256);
      }

      for (final threshold in [1, 100, 128, 200, 255]) {
        expect(
          dilateMask(mask, width, height, radius: 3, threshold: threshold),
          referenceDilate(mask, width, height, radius: 3, threshold: threshold),
          reason: 'threshold $threshold',
        );
      }
    });

    test('a mask with nothing kept dilates to all zeros', () {
      final blank = Uint8List(16 * 9);
      expect(dilateMask(blank, 16, 9, radius: 6), Uint8List(16 * 9));

      // Below-threshold greys count as nothing kept.
      final grey = filledMask(16, 9, 127);
      expect(dilateMask(grey, 16, 9, radius: 6), Uint8List(16 * 9));
      expect(
        dilateMask(grey, 16, 9, radius: 6, threshold: 127),
        filledMask(16, 9, 255),
      );
    });

    test('a threshold above every value keeps nothing', () {
      final mask = filledMask(8, 8, 200);
      expect(dilateMask(mask, 8, 8, radius: 2, threshold: 201), Uint8List(64));
      expect(
        dilateMask(mask, 8, 8, radius: 2, threshold: 200),
        filledMask(8, 8, 255),
      );
    });

    test('a radius larger than the image fills it', () {
      const width = 12;
      const height = 7;
      final mask = Uint8List(width * height);
      mask[0] = 255;

      expect(
        dilateMask(mask, width, height, radius: 1000),
        filledMask(width, height, 255),
      );
    });

    test('stays exact at export size with a large radius', () {
      // 512x512 with radius 200: an O(w*h*r^2) implementation would never
      // finish this, and every pixel is checked against the analytic disc.
      const size = 512;
      const centre = 256;
      const radius = 200.0;
      final mask = Uint8List(size * size);
      mask[centre * size + centre] = 255;

      final result = dilateMask(mask, size, size, radius: radius);

      var mismatches = 0;
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          final dx = x - centre;
          final dy = y - centre;
          final expected = dx * dx + dy * dy <= radius * radius ? 255 : 0;
          if (result[y * size + x] != expected) {
            mismatches++;
          }
        }
      }
      expect(mismatches, 0);
    });

    test('an empty mask returns an empty mask', () {
      expect(dilateMask(Uint8List(0), 0, 0, radius: 5), isEmpty);
    });

    test('mask length must match the dimensions', () {
      expect(
        () => dilateMask(Uint8List(10), 4, 4, radius: 2),
        throwsArgumentError,
      );
      expect(
        () => dilateMask(Uint8List(16), 4, 4, radius: double.nan),
        throwsArgumentError,
      );
    });
  });

  group('maskIsEmpty', () {
    test('an all-zero mask is empty', () {
      expect(maskIsEmpty(Uint8List(64)), isTrue);
    });

    test('a zero-length mask is empty', () {
      expect(maskIsEmpty(Uint8List(0)), isTrue);
    });

    test('a single pixel at or above the threshold is enough', () {
      final mask = Uint8List(64);
      mask[63] = 128;
      expect(maskIsEmpty(mask), isFalse);

      mask[63] = 127;
      expect(maskIsEmpty(mask), isTrue);
    });

    test('the threshold comparison is inclusive', () {
      final mask = filledMask(4, 4, 100);
      expect(maskIsEmpty(mask, threshold: 100), isFalse);
      expect(maskIsEmpty(mask, threshold: 101), isTrue);
    });

    test('a fully erased stroke over a full mask reads as empty', () {
      final mask = filledMask(9, 9, 255);
      bakeStroke(
        mask,
        9,
        9,
        points: const [4.0, 4.0, 4.0, 4.0],
        radius: 20,
        mode: BrushMode.erase,
        softness: 0,
      );
      expect(maskIsEmpty(mask), isTrue);
    });
  });

  group('invert / feather / keep / adjust', () {
    test('invertMask flips 0 and 255 in place', () {
      final mask = Uint8List.fromList([0, 128, 255]);
      invertMask(mask);
      expect(mask, [255, 127, 0]);
    });

    test('featherMask radius 0 is a no-op', () {
      final mask = filledMask(3, 3, 255);
      featherMask(mask, 3, 3, radius: 0);
      expect(mask, filledMask(3, 3, 255));
    });

    test('featherMask blurs a hard edge', () {
      final mask = filledMask(3, 3, 0);
      mask[4] = 255; // centre
      featherMask(mask, 3, 3, radius: 1);
      expect(mask[4], lessThan(255));
      expect(mask[1], greaterThan(0));
      expect(mask[3], greaterThan(0));
    });

    test('keepConnectedComponent drops a disconnected blob', () {
      final mask = filledMask(5, 1, 0);
      mask[0] = 255;
      mask[4] = 255;
      keepConnectedComponent(mask, 5, 1, 0, 0);
      expect(mask[0], 255);
      expect(mask[4], 0);
    });

    test('keepConnectedComponent on a miss clears the mask', () {
      final mask = filledMask(2, 2, 255);
      keepConnectedComponent(mask, 2, 2, 9, 9);
      expect(maskIsEmpty(mask), isTrue);
    });

    test('applyAdjustInPlace identity is a no-op', () {
      final rgba = Uint8List.fromList([10, 20, 30, 40]);
      applyAdjustInPlace(rgba);
      expect(rgba, [10, 20, 30, 40]);
    });

    test('applyAdjustInPlace brightness 1 pushes RGB to white', () {
      final rgba = Uint8List.fromList([10, 20, 30, 40]);
      applyAdjustInPlace(rgba, brightness: 1);
      expect(rgba[0], 255);
      expect(rgba[1], 255);
      expect(rgba[2], 255);
      expect(rgba[3], 40);
    });
  });
}
