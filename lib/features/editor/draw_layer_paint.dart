/// Shared draw-stroke paint. Canvas preview and export both call
/// [paintDrawStrokes] so a finished stroke looks the same on screen and
/// on the saved sticker.
library;

import 'dart:ui';

import 'editor_project.dart';

/// Marker alpha relative to [DrawStroke.colorArgb].
const double drawMarkerOpacity = 0.65;

/// Sticker frame the draw saveLayer is clipped to.
const double drawCanvasSide = 512.0;

double drawBrushOpacity(DrawBrushKind kind) {
  switch (kind) {
    case DrawBrushKind.pen:
      return 1.0;
    case DrawBrushKind.marker:
      return drawMarkerOpacity;
    case DrawBrushKind.eraser:
      return 1.0;
  }
}

Color drawStrokeColor(DrawStroke stroke) {
  final base = Color(stroke.colorArgb);
  if (stroke.kind == DrawBrushKind.eraser) {
    return const Color(0xFFFFFFFF);
  }
  final opacity = drawBrushOpacity(stroke.kind);
  return base.withValues(alpha: (base.a * opacity).clamp(0.0, 1.0));
}

Paint drawStrokePaint(DrawStroke stroke) {
  return Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = stroke.width
    ..color = drawStrokeColor(stroke)
    ..blendMode = stroke.kind == DrawBrushKind.eraser
        ? BlendMode.clear
        : BlendMode.srcOver
    ..isAntiAlias = true;
}

/// Paints [strokes] then optional [live] into a saveLayer so eraser strokes
/// punch only earlier draw pixels, never the subject underneath.
void paintDrawStrokes(
  Canvas canvas,
  List<DrawStroke> strokes, {
  DrawStroke? live,
}) {
  canvas.saveLayer(
    const Rect.fromLTWH(0, 0, drawCanvasSide, drawCanvasSide),
    Paint(),
  );
  for (final stroke in strokes) {
    paintDrawStroke(canvas, stroke);
  }
  if (live != null) {
    paintDrawStroke(canvas, live);
  }
  canvas.restore();
}

void paintDrawStroke(Canvas canvas, DrawStroke stroke) {
  if (stroke.points.length < 2 || stroke.points.length.isOdd) return;
  final paint = drawStrokePaint(stroke);
  if (stroke.points.length == 2) {
    canvas.drawPoints(PointMode.points, [
      Offset(stroke.points[0], stroke.points[1]),
    ], paint);
    return;
  }
  final path = Path()..moveTo(stroke.points[0], stroke.points[1]);
  for (var i = 2; i < stroke.points.length; i += 2) {
    path.lineTo(stroke.points[i], stroke.points[i + 1]);
  }
  canvas.drawPath(path, paint);
}
