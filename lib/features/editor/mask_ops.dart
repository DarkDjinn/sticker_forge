/// FROZEN INTERFACE — pure-Dart alpha-mask raster operations for the editor.
/// Implemented in M5 T1. No dart:ui dependency: masks and images are plain
/// byte buffers so everything unit-tests without a binding and can run in an
/// isolate (all functions here must stay pure and allocation-conscious).
///
/// Mask representation: `Uint8List` of length width*height, one byte per
/// pixel, 255 = fully kept, 0 = fully removed, row-major.
/// RGBA representation: `Uint8List` of length width*height*4, row-major.
///
/// Coordinate convention: pixel (x, y) sits at the continuous coordinate
/// (x, y) — integer coordinates are pixel centres, not corners — so a dab at
/// an integer position paints a disc symmetric about that pixel.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// Brush mode for [bakeStroke].
enum BrushMode { erase, restore }

/// Stand-in for "no kept pixel in reach" in the distance transform.
///
/// 2^40 dwarfs any squared distance a real mask can produce, yet `_far + q*q`
/// is still an exactly representable integer-valued double. That exactness is
/// what keeps [_squaredDistanceTransform1d] honest: against a sentinel like
/// 1e20 the `q*q` term would vanish into rounding error.
const double _far = 1099511627776.0;

/// Multiplies the image's alpha channel by the mask, in place, and returns
/// [rgba]. Lengths must match (rgba = 4 * mask); throws ArgumentError
/// otherwise.
Uint8List applyMaskInPlace(Uint8List rgba, Uint8List mask) {
  if (rgba.length != mask.length * 4) {
    throw ArgumentError(
      'rgba length ${rgba.length} must be 4x the mask length '
      '${mask.length} (expected ${mask.length * 4})',
    );
  }
  for (var i = 0; i < mask.length; i++) {
    final coverage = mask[i];
    if (coverage == 255) {
      continue;
    }
    final alphaIndex = i * 4 + 3;
    rgba[alphaIndex] = coverage == 0 ? 0 : rgba[alphaIndex] * coverage ~/ 255;
  }
  return rgba;
}

/// Bakes a brush stroke into [mask] in place and returns it.
///
/// The stroke is the polyline through [points] (x,y pairs in mask pixel
/// space, length even and >= 2 — a single dab is the same point twice) with a
/// round brush of [radius] px and a hard edge softened over [softness] px
/// (0 = hard). [BrushMode.erase] pushes mask values toward 0,
/// [BrushMode.restore] toward 255; painting is max/min-composited so
/// overlapping stroke segments don't double-apply.
///
/// Coverage at distance `d` from the polyline is 1 for
/// `d <= radius - softness`, falls off linearly to 0 at `radius`, and is 0
/// beyond; [softness] is clamped to >= 0 but not to <= [radius], so a
/// softness wider than the brush yields a stroke that never reaches full
/// coverage. Points outside the mask are legal and simply clipped; [radius]
/// must be finite and >= 0 (0 paints nothing but the exact pixels the
/// polyline lands on, and only with a hard edge).
Uint8List bakeStroke(
  Uint8List mask,
  int width,
  int height, {
  required List<double> points,
  required double radius,
  required BrushMode mode,
  double softness = 2.0,
}) {
  _checkMaskShape(mask, width, height);
  if (points.isEmpty || points.length.isOdd) {
    throw ArgumentError.value(
      points.length,
      'points.length',
      'must be even and >= 2 (flat x,y pairs)',
    );
  }
  for (final coordinate in points) {
    if (!coordinate.isFinite) {
      throw ArgumentError.value(coordinate, 'points', 'must all be finite');
    }
  }
  if (!radius.isFinite || radius < 0) {
    throw ArgumentError.value(radius, 'radius', 'must be finite and >= 0');
  }
  if (!softness.isFinite) {
    throw ArgumentError.value(softness, 'softness', 'must be finite');
  }

  // Coverage falls off monotonically with distance, and min/max compositing
  // of a monotone function of the per-segment distance is the same as
  // compositing once against the distance to the whole polyline. So segments
  // can be painted one after another straight into the mask: no scratch
  // distance buffer, no double-application, and the cost is the sum of the
  // per-segment bounding boxes rather than the whole stroke's box times the
  // segment count.
  final falloff = math.max(0.0, softness);
  final pointCount = points.length ~/ 2;
  final segmentCount = pointCount == 1 ? 1 : pointCount - 1;
  for (var segment = 0; segment < segmentCount; segment++) {
    final end = pointCount == 1 ? 0 : segment + 1;
    _bakeSegment(
      mask,
      width,
      height,
      ax: points[segment * 2],
      ay: points[segment * 2 + 1],
      bx: points[end * 2],
      by: points[end * 2 + 1],
      radius: radius,
      falloff: falloff,
      erase: mode == BrushMode.erase,
    );
  }
  return mask;
}

/// Composites the round-brush sweep of one polyline segment into [mask].
void _bakeSegment(
  Uint8List mask,
  int width,
  int height, {
  required double ax,
  required double ay,
  required double bx,
  required double by,
  required double radius,
  required double falloff,
  required bool erase,
}) {
  final left = math.max(0, (math.min(ax, bx) - radius).floor());
  final right = math.min(width - 1, (math.max(ax, bx) + radius).ceil());
  final top = math.max(0, (math.min(ay, by) - radius).floor());
  final bottom = math.min(height - 1, (math.max(ay, by) + radius).ceil());
  if (left > right || top > bottom) {
    return;
  }

  final abx = bx - ax;
  final aby = by - ay;
  final lengthSq = abx * abx + aby * aby;
  final radiusSq = radius * radius;
  final solidRadius = radius - falloff;

  for (var y = top; y <= bottom; y++) {
    final rowStart = y * width;
    for (var x = left; x <= right; x++) {
      final apx = x - ax;
      final apy = y - ay;
      var t = 0.0;
      if (lengthSq > 0) {
        t = (apx * abx + apy * aby) / lengthSq;
        if (t < 0.0) {
          t = 0.0;
        } else if (t > 1.0) {
          t = 1.0;
        }
      }
      final dx = apx - abx * t;
      final dy = apy - aby * t;
      final distanceSq = dx * dx + dy * dy;
      if (distanceSq > radiusSq) {
        continue;
      }

      double coverage;
      if (falloff <= 0.0) {
        coverage = 1.0;
      } else {
        final distance = math.sqrt(distanceSq);
        coverage = distance <= solidRadius
            ? 1.0
            : (radius - distance) / falloff;
      }

      final index = rowStart + x;
      if (erase) {
        final target = (255 * (1.0 - coverage)).round();
        if (target < mask[index]) {
          mask[index] = target;
        }
      } else {
        final target = (255 * coverage).round();
        if (target > mask[index]) {
          mask[index] = target;
        }
      }
    }
  }
}

/// Returns a NEW mask where every pixel within [radius] px (Euclidean) of a
/// kept pixel (value >= [threshold]) becomes 255, else 0. This is the
/// outline silhouette: outline raster = dilated mask minus original subject.
/// Must run in O(width*height) time independent of radius (two-pass distance
/// transform), because export calls it at 512x512 on the UI-adjacent path.
///
/// The boundary is inclusive (distance exactly [radius] is kept).
/// A [radius] <= 0 just binarizes at [threshold]; a mask with no kept pixel
/// dilates to all zeros.
Uint8List dilateMask(
  Uint8List mask,
  int width,
  int height, {
  required double radius,
  int threshold = 128,
}) {
  _checkMaskShape(mask, width, height);
  if (!radius.isFinite) {
    throw ArgumentError.value(radius, 'radius', 'must be finite');
  }

  final pixelCount = mask.length;
  final result = Uint8List(pixelCount);
  if (pixelCount == 0) {
    return result;
  }
  if (radius <= 0) {
    for (var i = 0; i < pixelCount; i++) {
      result[i] = mask[i] >= threshold ? 255 : 0;
    }
    return result;
  }

  // Exact Euclidean distance transform, Felzenszwalb & Huttenlocher: seed the
  // kept set with 0 and everything else with the unreachable `_far`, then run
  // the 1D lower envelope of parabolas down each column and across each row.
  // Two O(n) passes, so the cost is independent of `radius`.
  final distanceSq = Float64List(pixelCount);
  var anyKept = false;
  for (var i = 0; i < pixelCount; i++) {
    if (mask[i] >= threshold) {
      anyKept = true;
      distanceSq[i] = 0.0;
    } else {
      distanceSq[i] = _far;
    }
  }
  if (!anyKept) {
    return result;
  }

  final span = math.max(width, height);
  final source = Float64List(span);
  final transformed = Float64List(span);
  final vertices = Int32List(span);
  final boundaries = Float64List(span + 1);

  for (var x = 0; x < width; x++) {
    for (var y = 0; y < height; y++) {
      source[y] = distanceSq[y * width + x];
    }
    _squaredDistanceTransform1d(
      source,
      transformed,
      vertices,
      boundaries,
      height,
    );
    for (var y = 0; y < height; y++) {
      distanceSq[y * width + x] = transformed[y];
    }
  }

  for (var y = 0; y < height; y++) {
    final rowStart = y * width;
    for (var x = 0; x < width; x++) {
      source[x] = distanceSq[rowStart + x];
    }
    _squaredDistanceTransform1d(
      source,
      transformed,
      vertices,
      boundaries,
      width,
    );
    for (var x = 0; x < width; x++) {
      distanceSq[rowStart + x] = transformed[x];
    }
  }

  final radiusSq = radius * radius;
  for (var i = 0; i < pixelCount; i++) {
    result[i] = distanceSq[i] <= radiusSq ? 255 : 0;
  }
  return result;
}

/// Lower envelope of the parabolas `(q - i)^2 + source[i]` for i in [0, n),
/// written to [transformed]. [vertices] (length >= n) and [boundaries]
/// (length >= n + 1) are caller-owned scratch space so the 2D passes can
/// reuse one allocation per call.
void _squaredDistanceTransform1d(
  Float64List source,
  Float64List transformed,
  Int32List vertices,
  Float64List boundaries,
  int n,
) {
  var hullSize = 0;
  vertices[0] = 0;
  boundaries[0] = double.negativeInfinity;
  boundaries[1] = double.infinity;

  for (var q = 1; q < n; q++) {
    var intersection = _parabolaIntersection(source, vertices[hullSize], q);
    while (intersection <= boundaries[hullSize]) {
      hullSize--;
      intersection = _parabolaIntersection(source, vertices[hullSize], q);
    }
    hullSize++;
    vertices[hullSize] = q;
    boundaries[hullSize] = intersection;
    boundaries[hullSize + 1] = double.infinity;
  }

  var segment = 0;
  for (var q = 0; q < n; q++) {
    while (boundaries[segment + 1] < q) {
      segment++;
    }
    final offset = q - vertices[segment];
    transformed[q] = offset * offset + source[vertices[segment]];
  }
}

/// Where the parabolas rooted at [p] and [q] (p < q) cross.
double _parabolaIntersection(Float64List source, int p, int q) {
  return ((source[q] + q * q) - (source[p] + p * p)) / (2 * q - 2 * p);
}

/// Inverts [mask] in place (255 - v) and returns it.
Uint8List invertMask(Uint8List mask) {
  for (var i = 0; i < mask.length; i++) {
    mask[i] = 255 - mask[i];
  }
  return mask;
}

/// Softens the mask edge with a separable box blur of [radius] px (clamped
/// to 1..64 after rounding). Radius 0 is a no-op. Operates in place on a
/// copy: the input is replaced via setRange so callers can pass a view.
Uint8List featherMask(
  Uint8List mask,
  int width,
  int height, {
  required double radius,
}) {
  _checkMaskShape(mask, width, height);
  if (!radius.isFinite || radius < 0) {
    throw ArgumentError.value(radius, 'radius', 'must be finite and >= 0');
  }
  if (radius == 0 || width == 0 || height == 0) return mask;
  final r = radius.round().clamp(1, 64);
  final src = Uint8List.fromList(mask);
  final tmp = Uint8List(mask.length);
  _boxBlurAxis(src, tmp, width, height, r, horizontal: true);
  _boxBlurAxis(tmp, mask, width, height, r, horizontal: false);
  return mask;
}

void _boxBlurAxis(
  Uint8List source,
  Uint8List dest,
  int width,
  int height,
  int radius, {
  required bool horizontal,
}) {
  final span = horizontal ? width : height;
  final lines = horizontal ? height : width;
  final window = radius * 2 + 1;
  for (var line = 0; line < lines; line++) {
    var sum = 0;
    for (var i = -radius; i <= radius; i++) {
      sum += _sampleAxis(source, width, height, line, i, horizontal);
    }
    for (var pos = 0; pos < span; pos++) {
      final destIndex = horizontal
          ? line * width + pos
          : pos * width + line;
      dest[destIndex] = (sum / window).round().clamp(0, 255);
      sum -= _sampleAxis(
        source,
        width,
        height,
        line,
        pos - radius,
        horizontal,
      );
      sum += _sampleAxis(
        source,
        width,
        height,
        line,
        pos + radius + 1,
        horizontal,
      );
    }
  }
}

int _sampleAxis(
  Uint8List source,
  int width,
  int height,
  int line,
  int pos,
  bool horizontal,
) {
  if (horizontal) {
    final x = pos.clamp(0, width - 1);
    return source[line * width + x];
  }
  final y = pos.clamp(0, height - 1);
  return source[y * width + line];
}

/// Zeros every pixel that is not 4-connected to [seedX],[seedY] through
/// values >= [threshold]. Seed out of bounds or below threshold clears the
/// whole mask. In place.
Uint8List keepConnectedComponent(
  Uint8List mask,
  int width,
  int height,
  int seedX,
  int seedY, {
  int threshold = 128,
}) {
  _checkMaskShape(mask, width, height);
  if (width == 0 || height == 0) return mask;
  if (seedX < 0 ||
      seedY < 0 ||
      seedX >= width ||
      seedY >= height ||
      mask[seedY * width + seedX] < threshold) {
    mask.fillRange(0, mask.length, 0);
    return mask;
  }
  final keep = Uint8List(mask.length);
  final stackX = <int>[seedX];
  final stackY = <int>[seedY];
  keep[seedY * width + seedX] = 1;
  while (stackX.isNotEmpty) {
    final x = stackX.removeLast();
    final y = stackY.removeLast();
    const dirs = [-1, 0, 1, 0, 0, -1, 0, 1];
    for (var d = 0; d < 8; d += 2) {
      final nx = x + dirs[d];
      final ny = y + dirs[d + 1];
      if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
      final i = ny * width + nx;
      if (keep[i] != 0 || mask[i] < threshold) continue;
      keep[i] = 1;
      stackX.add(nx);
      stackY.add(ny);
    }
  }
  for (var i = 0; i < mask.length; i++) {
    if (keep[i] == 0) mask[i] = 0;
  }
  return mask;
}

/// Applies a brightness/contrast/saturation grade to RGB, leaving alpha.
/// Identity (0, 1, 1) is a no-op. [rgba] length must be a multiple of 4.
Uint8List applyAdjustInPlace(
  Uint8List rgba, {
  double brightness = 0,
  double contrast = 1,
  double saturation = 1,
}) {
  if (rgba.length % 4 != 0) {
    throw ArgumentError.value(
      rgba.length,
      'rgba.length',
      'must be a multiple of 4',
    );
  }
  if (brightness == 0 && contrast == 1 && saturation == 1) return rgba;
  for (var i = 0; i < rgba.length; i += 4) {
    var r = rgba[i].toDouble();
    var g = rgba[i + 1].toDouble();
    var b = rgba[i + 2].toDouble();
    r += brightness * 255;
    g += brightness * 255;
    b += brightness * 255;
    r = (r - 128) * contrast + 128;
    g = (g - 128) * contrast + 128;
    b = (b - 128) * contrast + 128;
    final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    r = luma + (r - luma) * saturation;
    g = luma + (g - luma) * saturation;
    b = luma + (b - luma) * saturation;
    rgba[i] = r.round().clamp(0, 255);
    rgba[i + 1] = g.round().clamp(0, 255);
    rgba[i + 2] = b.round().clamp(0, 255);
  }
  return rgba;
}

/// True when no pixel of [mask] is >= [threshold] — an all-erased mask, used
/// by the UI to warn before exporting an empty sticker.
bool maskIsEmpty(Uint8List mask, {int threshold = 128}) {
  for (var i = 0; i < mask.length; i++) {
    if (mask[i] >= threshold) {
      return false;
    }
  }
  return true;
}

/// Throws ArgumentError unless [mask] holds exactly width*height bytes.
void _checkMaskShape(Uint8List mask, int width, int height) {
  if (width < 0 || height < 0) {
    throw ArgumentError('width ($width) and height ($height) must be >= 0');
  }
  if (mask.length != width * height) {
    throw ArgumentError(
      'mask length ${mask.length} must equal width * height '
      '($width * $height = ${width * height})',
    );
  }
}

// NOTE: PNG encode/decode of masks is deliberately NOT here — it needs
// dart:ui (a binding), so it lives in the controller/export layer
// (editor_state.dart / editor_export_service.dart). This library stays pure:
// masks enter and leave as raw Uint8List + dimensions.
