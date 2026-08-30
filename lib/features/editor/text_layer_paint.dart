/// Shared text-layer layout and paint. Canvas preview and export both call
/// [paintTextLayer] so a stretched box and a background look the same in
/// the editor and on the saved sticker.
library;

import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:google_fonts/google_fonts.dart';

import 'editor_project.dart';

/// Padding around the glyphs for the resolved text background.
const double textBackgroundPadding = 8.0;

/// Corner radius of the background pill.
const double textBackgroundRadius = 8.0;

/// Smallest [TextLayer.boxWidth] / [TextLayer.boxHeight] a handle may leave.
const double minTextBoxSide = 16.0;

/// WhatsApp-style dark fill used by [TextBackgroundKind.dark].
const int textBackgroundDarkArgb = 0xE6161616;

/// Resolved backdrop ARGB, or null when nothing should be painted.
int? resolvedTextBackgroundArgb(TextLayer layer) {
  switch (layer.backgroundKind) {
    case TextBackgroundKind.none:
      return null;
    case TextBackgroundKind.white:
      return 0xFFFFFFFF;
    case TextBackgroundKind.dark:
      return textBackgroundDarkArgb;
    case TextBackgroundKind.textColor:
      return layer.colorArgb;
    case TextBackgroundKind.custom:
      return layer.backgroundArgb;
  }
}

/// Resolves [fontFamily] (one of [EditorFonts.families]) to the loaded
/// google_fonts family, falling back to the platform default when it cannot
/// be resolved — offline test hosts in particular.
String? resolveTextLayerFontFamily(String fontFamily) {
  try {
    return GoogleFonts.getFont(fontFamily).fontFamily;
  } catch (_) {
    return null;
  }
}

/// Unstretched glyph layout at [TextLayer.fontSize]. Callers dispose it.
TextPainter buildTextLayerPainter(
  TextLayer layer, {
  Paint? foreground,
  Color? color,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: layer.text,
      style: TextStyle(
        fontFamily: resolveTextLayerFontFamily(layer.fontFamily),
        fontSize: layer.fontSize,
        color: color,
        foreground: foreground,
      ),
    ),
    textDirection: TextDirection.ltr,
  );
  painter.layout();
  return painter;
}

/// Natural (unstretched) glyph size at [layer.fontSize].
Size textLayerNaturalSize(TextLayer layer) {
  final painter = buildTextLayerPainter(layer, color: Color(layer.colorArgb));
  final size = painter.size;
  painter.dispose();
  return size;
}

/// Local unrotated box the layer occupies before [LayerTransform.scale].
Size textLayerBoxSize(TextLayer layer) {
  final natural = textLayerNaturalSize(layer);
  return Size(
    layer.boxWidth ?? natural.width,
    layer.boxHeight ?? natural.height,
  );
}

/// Draws [layer] about [transform] (defaults to [TextLayer.transform]):
/// offset IS the centre; rotate then uniform scale/flip; then stretch the
/// natural glyphs into [TextLayer.boxWidth]/[TextLayer.boxHeight]. Stroke
/// under fill. Background, when opaque, is a rounded rect behind the glyphs.
void paintTextLayer(
  Canvas canvas,
  TextLayer layer, {
  LayerTransform? transform,
}) {
  final applied = transform ?? layer.transform;
  final fill = buildTextLayerPainter(layer, color: Color(layer.colorArgb));
  TextPainter? stroke;
  try {
    final natural = fill.size;
    final destW = layer.boxWidth ?? natural.width;
    final destH = layer.boxHeight ?? natural.height;
    final stretchX = natural.width <= 0 ? 1.0 : destW / natural.width;
    final stretchY = natural.height <= 0 ? 1.0 : destH / natural.height;

    canvas.save();
    canvas.translate(applied.offset.dx, applied.offset.dy);
    canvas.rotate(applied.rotationRad);
    canvas.scale(
      applied.scale * (applied.flipH ? -1.0 : 1.0),
      applied.scale * (applied.flipV ? -1.0 : 1.0),
    );
    canvas.scale(stretchX, stretchY);

    final origin = Offset(-natural.width / 2, -natural.height / 2);
    final background = resolvedTextBackgroundArgb(layer);
    if (background != null && ((background >> 24) & 0xFF) != 0) {
      final rect = Rect.fromLTWH(
        origin.dx,
        origin.dy,
        natural.width,
        natural.height,
      ).inflate(textBackgroundPadding);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(textBackgroundRadius)),
        Paint()..color = Color(background),
      );
    }

    final strokeColor = layer.strokeColorArgb;
    if (strokeColor != null && layer.strokeWidth > 0) {
      stroke = buildTextLayerPainter(
        layer,
        foreground: Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer.strokeWidth
          ..color = Color(strokeColor),
      );
      stroke.paint(canvas, origin);
    }
    fill.paint(canvas, origin);
    canvas.restore();
  } finally {
    fill.dispose();
    stroke?.dispose();
  }
}

/// Same as [paintTextLayer] for callers that import `dart:ui` only.
void paintTextLayerOnUiCanvas(
  ui.Canvas canvas,
  TextLayer layer, {
  LayerTransform? transform,
}) {
  paintTextLayer(canvas, layer, transform: transform);
}
