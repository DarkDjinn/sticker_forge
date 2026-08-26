/// FROZEN INTERFACE — pure-Dart alpha-mask raster operations for the editor.
/// Implemented in M5 T1. No dart:ui dependency: masks and images are plain
/// byte buffers so everything unit-tests without a binding and can run in an
/// isolate (all functions here must stay pure and allocation-conscious).
///
/// Mask representation: `Uint8List` of length width*height, one byte per
/// pixel, 255 = fully kept, 0 = fully removed, row-major.
/// RGBA representation: `Uint8List` of length width*height*4, row-major.
library;

import 'dart:typed_data';

/// Brush mode for [bakeStroke].
enum BrushMode { erase, restore }

/// Multiplies the image's alpha channel by the mask, in place, and returns
/// [rgba]. Lengths must match (rgba = 4 * mask); throws ArgumentError
/// otherwise.
Uint8List applyMaskInPlace(Uint8List rgba, Uint8List mask) {
  throw UnimplementedError('T1');
}

/// Bakes a brush stroke into [mask] in place and returns it.
///
/// The stroke is the polyline through [points] (x,y pairs in mask pixel
/// space, length even and >= 2 — a single dab is the same point twice) with a
/// round brush of [radius] px and a hard edge softened over [softness] px
/// (0 = hard). [BrushMode.erase] pushes mask values toward 0,
/// [BrushMode.restore] toward 255; painting is max/min-composited so
/// overlapping stroke segments don't double-apply.
Uint8List bakeStroke(
  Uint8List mask,
  int width,
  int height, {
  required List<double> points,
  required double radius,
  required BrushMode mode,
  double softness = 2.0,
}) {
  throw UnimplementedError('T1');
}

/// Returns a NEW mask where every pixel within [radius] px (Euclidean) of a
/// kept pixel (value >= [threshold]) becomes 255, else 0. This is the
/// outline silhouette: outline raster = dilated mask minus original subject.
/// Must run in O(width*height) time independent of radius (two-pass distance
/// transform), because export calls it at 512x512 on the UI-adjacent path.
Uint8List dilateMask(
  Uint8List mask,
  int width,
  int height, {
  required double radius,
  int threshold = 128,
}) {
  throw UnimplementedError('T1');
}

/// True when no pixel of [mask] is >= [threshold] — an all-erased mask, used
/// by the UI to warn before exporting an empty sticker.
bool maskIsEmpty(Uint8List mask, {int threshold = 128}) {
  throw UnimplementedError('T1');
}

// NOTE: PNG encode/decode of masks is deliberately NOT here — it needs
// dart:ui (a binding), so it lives in the controller/export layer
// (editor_state.dart / editor_export_service.dart). This library stays pure:
// masks enter and leave as raw Uint8List + dimensions.
