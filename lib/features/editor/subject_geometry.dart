/// Single source of truth for the frozen subject-layer render chain
/// (PLAN.md "Render semantics"): crop subrect → contain-fit into the 512
/// canvas → transform about the canvas centre. Painters (export renderer,
/// editor canvas) apply it forward; the controller inverts it to map
/// 512-space brush strokes onto the source-space mask. Never reimplement
/// either direction at a call site — round-2 review found the forward and
/// inverse copies agreeing only by luck of careful review.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../domain/sticker_specs.dart';
import 'editor_project.dart';

class SubjectGeometry {
  SubjectGeometry({
    required this.sourceWidth,
    required this.sourceHeight,
    required CropRect? cropRect,
    required this.transform,
  })  : cropLeft = cropRect?.left ?? 0.0,
        cropTop = cropRect?.top ?? 0.0,
        cropWidth = cropRect?.width ?? sourceWidth.toDouble(),
        cropHeight = cropRect?.height ?? sourceHeight.toDouble();

  SubjectGeometry.of(EditorProject project, ui.Image source)
      : this(
          sourceWidth: source.width,
          sourceHeight: source.height,
          cropRect: project.cropRect,
          transform: project.subjectTransform,
        );

  static const double canvasSide = StickerSpecs.stickerSidePx * 1.0;
  static const double canvasCentre = canvasSide / 2;

  final int sourceWidth;
  final int sourceHeight;
  final LayerTransform transform;
  final double cropLeft;
  final double cropTop;
  final double cropWidth;
  final double cropHeight;

  /// Contain-fit scale (the plan's s0): 512 / longest cropped side.
  /// Infinite/NaN when the crop is degenerate — check [isValid] first.
  double get baseScale => canvasSide / math.max(cropWidth, cropHeight);

  /// s0 * user scale — the plan's effectiveScale (outline width conversion,
  /// brush radius conversion).
  double get effectiveScale => baseScale * transform.scale;

  /// False when the crop is degenerate. Painters must not draw and the
  /// inverse does not exist.
  bool get isValid => cropWidth > 0 && cropHeight > 0;

  /// True when [canvasToSource] exists (non-degenerate crop AND transform).
  bool get isInvertible =>
      isValid && effectiveScale.isFinite && effectiveScale.abs() >= 1e-9;

  /// The source-space subrect painters crop to.
  ui.Rect get sourceRect =>
      ui.Rect.fromLTWH(cropLeft, cropTop, cropWidth, cropHeight);

  /// The centered contain-fit destination rect in 512-space (pre-transform).
  ui.Rect get destRect {
    final destWidth = cropWidth * baseScale;
    final destHeight = cropHeight * baseScale;
    return ui.Rect.fromLTWH(
      (canvasSide - destWidth) / 2,
      (canvasSide - destHeight) / 2,
      destWidth,
      destHeight,
    );
  }

  /// Applies the subject transform to [canvas] (forward direction): translate
  /// by offset about the canvas centre, rotate, scale with flips as
  /// pre-rotation negative axis scale. Caller pairs with save/restore and
  /// draws [sourceRect] → [destRect] inside.
  void applyCanvasTransform(ui.Canvas canvas) {
    canvas.translate(
      canvasCentre + transform.offset.dx,
      canvasCentre + transform.offset.dy,
    );
    canvas.rotate(transform.rotationRad);
    canvas.scale(
      transform.scale * (transform.flipH ? -1.0 : 1.0),
      transform.scale * (transform.flipV ? -1.0 : 1.0),
    );
    canvas.translate(-canvasCentre, -canvasCentre);
  }

  /// Maps a 512-space canvas point to source pixel coordinates (the exact
  /// inverse of the forward chain). Only valid when [isInvertible].
  ui.Offset canvasToSource(ui.Offset point) {
    final cosine = math.cos(-transform.rotationRad);
    final sine = math.sin(-transform.rotationRad);
    final canvasX = point.dx - canvasCentre - transform.offset.dx;
    final canvasY = point.dy - canvasCentre - transform.offset.dy;
    var x = (canvasX * cosine - canvasY * sine) / transform.scale;
    var y = (canvasX * sine + canvasY * cosine) / transform.scale;
    if (transform.flipH) x = -x;
    if (transform.flipV) y = -y;
    return ui.Offset(
      x / baseScale + cropLeft + cropWidth / 2,
      y / baseScale + cropTop + cropHeight / 2,
    );
  }

  /// Converts a 512-space length (brush radius, outline width as seen by the
  /// user) to source pixels. Only valid when [isInvertible].
  double canvasLengthToSource(double length) => length / effectiveScale.abs();
}
