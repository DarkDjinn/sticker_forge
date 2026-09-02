/// FROZEN INTERFACE — the editor's serializable document model, stored in
/// Sticker.projectJson so stickers reopen fully editable. Implemented in M5
/// T2 (JSON round-trip only; the shapes here are the contract).
///
/// Conventions:
/// - All coordinates live in the fixed 512x512 export space
///   (StickerSpecs.stickerSidePx), independent of screen zoom.
/// - Colors are 0xAARRGGBB ints.
/// - Asset file names (not paths) refer to editor assets saved via
///   FileStorageService.saveEditorAssetBytes(pack, sticker, fileName, bytes);
///   'source.png' is the imported original, 'mask.png' the cutout mask
///   (grayscale PNG, white = keep). Extra subjects use
///   `subject_{id}.png` and `subject_{id}_mask.png`.
/// - JSON keys are the snake_case of each field name; schemaVersion guards
///   forward migrations. Unknown keys are ignored on read.
library;

import 'dart:convert';
import 'dart:ui' show Offset;

/// Position/scale/rotation/mirroring of a layer in 512-space.
class LayerTransform {
  const LayerTransform({
    this.offset = Offset.zero,
    this.scale = 1.0,
    this.rotationRad = 0.0,
    this.flipH = false,
    this.flipV = false,
  });

  final Offset offset;
  final double scale;
  final double rotationRad;
  final bool flipH;
  final bool flipV;

  LayerTransform copyWith({
    Offset? offset,
    double? scale,
    double? rotationRad,
    bool? flipH,
    bool? flipV,
  }) {
    return LayerTransform(
      offset: offset ?? this.offset,
      scale: scale ?? this.scale,
      rotationRad: rotationRad ?? this.rotationRad,
      flipH: flipH ?? this.flipH,
      flipV: flipV ?? this.flipV,
    );
  }

  Map<String, Object?> toJson() => {
    'dx': offset.dx,
    'dy': offset.dy,
    'scale': scale,
    'rotation_rad': rotationRad,
    'flip_h': flipH,
    'flip_v': flipV,
  };

  factory LayerTransform.fromJson(Map<String, Object?> json) {
    return LayerTransform(
      offset: Offset(
        _readDouble(json, 'dx', defaultValue: 0.0),
        _readDouble(json, 'dy', defaultValue: 0.0),
      ),
      scale: _readDouble(json, 'scale', defaultValue: 1.0),
      rotationRad: _readDouble(json, 'rotation_rad', defaultValue: 0.0),
      flipH: _readBool(json, 'flip_h', defaultValue: false),
      flipV: _readBool(json, 'flip_v', defaultValue: false),
    );
  }
}

/// Crop rect in SOURCE image pixel space; null = uncropped.
class CropRect {
  const CropRect(this.left, this.top, this.width, this.height);

  final double left;
  final double top;
  final double width;
  final double height;

  Map<String, Object?> toJson() => {
    'left': left,
    'top': top,
    'width': width,
    'height': height,
  };

  factory CropRect.fromJson(Map<String, Object?> json) {
    return CropRect(
      _requireDouble(json, 'left'),
      _requireDouble(json, 'top'),
      _requireDouble(json, 'width'),
      _requireDouble(json, 'height'),
    );
  }
}

/// Sticker outline: the mask silhouette dilated by [width] px (512-space)
/// filled with [colorArgb], drawn behind the subject. WhatsApp guideline
/// default: 8 px white.
class OutlineSettings {
  const OutlineSettings({
    this.enabled = true,
    this.width = 8.0,
    this.colorArgb = 0xFFFFFFFF,
  });

  final bool enabled;
  final double width;
  final int colorArgb;

  OutlineSettings copyWith({bool? enabled, double? width, int? colorArgb}) {
    return OutlineSettings(
      enabled: enabled ?? this.enabled,
      width: width ?? this.width,
      colorArgb: colorArgb ?? this.colorArgb,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'width': width,
    'color_argb': colorArgb,
  };

  factory OutlineSettings.fromJson(Map<String, Object?> json) {
    return OutlineSettings(
      enabled: _readBool(json, 'enabled', defaultValue: true),
      width: _readDouble(json, 'width', defaultValue: 8.0),
      colorArgb: _readInt(json, 'color_argb', defaultValue: 0xFFFFFFFF),
    );
  }
}

/// Per-subject color grade, applied at paint and export. Identity is
/// brightness 0, contrast 1, saturation 1. Values are unitless; painters
/// pass them to [applyAdjustInPlace] in mask_ops.dart.
class SubjectAdjust {
  const SubjectAdjust({
    this.brightness = 0,
    this.contrast = 1,
    this.saturation = 1,
  });

  /// -1 = black, 0 = unchanged, 1 = white.
  final double brightness;

  /// 0 = flat grey, 1 = unchanged, 2 = double.
  final double contrast;

  /// 0 = grey, 1 = unchanged, 2 = double.
  final double saturation;

  bool get isIdentity =>
      brightness == 0 && contrast == 1 && saturation == 1;

  SubjectAdjust copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
  }) {
    return SubjectAdjust(
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      saturation: saturation ?? this.saturation,
    );
  }

  Map<String, Object?> toJson() => {
    'brightness': brightness,
    'contrast': contrast,
    'saturation': saturation,
  };

  factory SubjectAdjust.fromJson(Map<String, Object?> json) {
    return SubjectAdjust(
      brightness: _readDouble(json, 'brightness', defaultValue: 0),
      contrast: _readDouble(json, 'contrast', defaultValue: 1),
      saturation: _readDouble(json, 'saturation', defaultValue: 1),
    );
  }
}

/// WhatsApp-style text backdrop. [custom] uses [TextLayer.backgroundArgb].
enum TextBackgroundKind { none, white, dark, textColor, custom }

/// Brush used by a [DrawStroke]. UI shows pen / marker / eraser.
enum DrawBrushKind { pen, marker, eraser }

/// One freehand stroke in 512-space. [points] is a flat `x,y` list (even
/// length, at least one point). Eraser punches only earlier draw pixels.
class DrawStroke {
  const DrawStroke({
    required this.id,
    required this.kind,
    required this.colorArgb,
    required this.width,
    required this.points,
  });

  final String id;
  final DrawBrushKind kind;
  final int colorArgb;
  final double width;
  final List<double> points;

  DrawStroke copyWith({
    DrawBrushKind? kind,
    int? colorArgb,
    double? width,
    List<double>? points,
  }) {
    return DrawStroke(
      id: id,
      kind: kind ?? this.kind,
      colorArgb: colorArgb ?? this.colorArgb,
      width: width ?? this.width,
      points: points ?? this.points,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': _drawBrushKindToJson(kind),
    'color_argb': colorArgb,
    'width': width,
    'points': points,
  };

  factory DrawStroke.fromJson(Map<String, Object?> json) {
    final points = _readDrawPoints(json, 'points');
    return DrawStroke(
      id: _requireString(json, 'id'),
      kind: _parseDrawBrushKind(_requireString(json, 'kind')),
      colorArgb: _readInt(json, 'color_argb', defaultValue: 0xFFFFFFFF),
      width: _requireDouble(json, 'width'),
      points: points,
    );
  }
}

/// One text layer. [fontFamily] must be one of [EditorFonts.families].
///
/// [boxWidth] / [boxHeight] are the stretched destination size in 512-space
/// before [LayerTransform.scale]. Null = natural glyph size at [fontSize].
class TextLayer {
  const TextLayer({
    required this.id,
    required this.text,
    required this.fontFamily,
    this.fontSize = 64.0,
    this.colorArgb = 0xFFFFFFFF,
    this.strokeColorArgb,
    this.strokeWidth = 0.0,
    this.backgroundKind = TextBackgroundKind.none,
    this.backgroundArgb = 0xFFFFFFFF,
    this.boxWidth,
    this.boxHeight,
    this.transform = const LayerTransform(),
  });

  final String id;
  final String text;
  final String fontFamily;
  final double fontSize;
  final int colorArgb;

  /// Null = no stroke.
  final int? strokeColorArgb;
  final double strokeWidth;
  final TextBackgroundKind backgroundKind;

  /// Stored custom fill; used when [backgroundKind] is [TextBackgroundKind.custom].
  final int backgroundArgb;
  final double? boxWidth;
  final double? boxHeight;
  final LayerTransform transform;

  TextLayer copyWith({
    String? text,
    String? fontFamily,
    double? fontSize,
    int? colorArgb,
    int? Function()? strokeColorArgb,
    double? strokeWidth,
    TextBackgroundKind? backgroundKind,
    int? backgroundArgb,
    double? Function()? boxWidth,
    double? Function()? boxHeight,
    LayerTransform? transform,
  }) {
    return TextLayer(
      id: id,
      text: text ?? this.text,
      fontFamily: fontFamily ?? this.fontFamily,
      fontSize: fontSize ?? this.fontSize,
      colorArgb: colorArgb ?? this.colorArgb,
      strokeColorArgb: strokeColorArgb != null
          ? strokeColorArgb()
          : this.strokeColorArgb,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      backgroundKind: backgroundKind ?? this.backgroundKind,
      backgroundArgb: backgroundArgb ?? this.backgroundArgb,
      boxWidth: boxWidth != null ? boxWidth() : this.boxWidth,
      boxHeight: boxHeight != null ? boxHeight() : this.boxHeight,
      transform: transform ?? this.transform,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'font_family': fontFamily,
    'font_size': fontSize,
    'color_argb': colorArgb,
    'stroke_color_argb': strokeColorArgb,
    'stroke_width': strokeWidth,
    'background_kind': _textBackgroundKindToJson(backgroundKind),
    'background_argb': backgroundArgb,
    'box_width': boxWidth,
    'box_height': boxHeight,
    'transform': transform.toJson(),
  };

  factory TextLayer.fromJson(Map<String, Object?> json) {
    LayerTransform transform = const LayerTransform();
    if (json.containsKey('transform') && json['transform'] != null) {
      final raw = json['transform'];
      if (raw is! Map) {
        throw FormatException('invalid value for key: transform');
      }
      transform = LayerTransform.fromJson(Map<String, Object?>.from(raw));
    }

    return TextLayer(
      id: _requireString(json, 'id'),
      text: _requireString(json, 'text'),
      fontFamily: _requireString(json, 'font_family'),
      fontSize: _readDouble(json, 'font_size', defaultValue: 64.0),
      colorArgb: _readInt(json, 'color_argb', defaultValue: 0xFFFFFFFF),
      strokeColorArgb: _readNullableInt(json, 'stroke_color_argb'),
      strokeWidth: _readDouble(json, 'stroke_width', defaultValue: 0.0),
      backgroundKind: _parseTextBackgroundKind(
        json.containsKey('background_kind') && json['background_kind'] != null
            ? _requireString(json, 'background_kind')
            : 'none',
      ),
      backgroundArgb: _readInt(json, 'background_argb', defaultValue: 0xFFFFFFFF),
      boxWidth: _readNullableDouble(json, 'box_width'),
      boxHeight: _readNullableDouble(json, 'box_height'),
      transform: transform,
    );
  }
}

/// An extra full subject in the same 512 frame: own source, own mask, own
/// crop/transform, own outline. Rendered with [SubjectGeometry] (offset is
/// about the canvas centre — not the text-layer "offset is centre"
/// convention).
class ImageSubject {
  const ImageSubject({
    required this.id,
    required this.sourceImageName,
    this.maskImageName,
    this.cropRect,
    this.transform = const LayerTransform(),
    this.outline = const OutlineSettings(enabled: false),
    this.adjust = const SubjectAdjust(),
  });

  final String id;
  final String sourceImageName;
  final String? maskImageName;
  final CropRect? cropRect;
  final LayerTransform transform;

  /// Per-subject outline. New extras default off (same as a new primary).
  final OutlineSettings outline;

  /// Color grade for this extra. Identity by default.
  final SubjectAdjust adjust;

  ImageSubject copyWith({
    String? Function()? maskImageName,
    CropRect? Function()? cropRect,
    LayerTransform? transform,
    OutlineSettings? outline,
    SubjectAdjust? adjust,
  }) {
    return ImageSubject(
      id: id,
      sourceImageName: sourceImageName,
      maskImageName: maskImageName != null
          ? maskImageName()
          : this.maskImageName,
      cropRect: cropRect != null ? cropRect() : this.cropRect,
      transform: transform ?? this.transform,
      outline: outline ?? this.outline,
      adjust: adjust ?? this.adjust,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'source_image_name': sourceImageName,
    'mask_image_name': maskImageName,
    'crop_rect': cropRect?.toJson(),
    'transform': transform.toJson(),
    'outline': outline.toJson(),
    'adjust': adjust.toJson(),
  };

  /// [fallbackOutline] is used when the JSON has no `outline` key — old
  /// extras inherited the project's global outline.
  factory ImageSubject.fromJson(
    Map<String, Object?> json, {
    OutlineSettings? fallbackOutline,
  }) {
    CropRect? cropRect;
    if (json.containsKey('crop_rect') && json['crop_rect'] != null) {
      final raw = json['crop_rect'];
      if (raw is! Map) {
        throw FormatException('invalid value for key: crop_rect');
      }
      cropRect = CropRect.fromJson(Map<String, Object?>.from(raw));
    }

    LayerTransform transform = const LayerTransform();
    if (json.containsKey('transform') && json['transform'] != null) {
      final raw = json['transform'];
      if (raw is! Map) {
        throw FormatException('invalid value for key: transform');
      }
      transform = LayerTransform.fromJson(Map<String, Object?>.from(raw));
    }

    late final OutlineSettings outline;
    if (json.containsKey('outline') && json['outline'] != null) {
      final raw = json['outline'];
      if (raw is! Map) {
        throw FormatException('invalid value for key: outline');
      }
      outline = OutlineSettings.fromJson(Map<String, Object?>.from(raw));
    } else {
      outline = fallbackOutline ?? const OutlineSettings(enabled: false);
    }

    SubjectAdjust adjust = const SubjectAdjust();
    if (json.containsKey('adjust') && json['adjust'] != null) {
      final raw = json['adjust'];
      if (raw is! Map) {
        throw FormatException('invalid value for key: adjust');
      }
      adjust = SubjectAdjust.fromJson(Map<String, Object?>.from(raw));
    }

    return ImageSubject(
      id: _requireString(json, 'id'),
      sourceImageName: _requireString(json, 'source_image_name'),
      maskImageName: _readNullableString(json, 'mask_image_name'),
      cropRect: cropRect,
      transform: transform,
      outline: outline,
      adjust: adjust,
    );
  }
}

/// The whole editable document.
class EditorProject {
  const EditorProject({
    this.schemaVersion = 1,
    required this.sourceImageName,
    this.maskImageName,
    this.cropRect,
    this.subjectTransform = const LayerTransform(),
    this.outline = const OutlineSettings(),
    this.textLayers = const [],
    this.imageSubjects = const [],
    this.drawStrokes = const [],
    this.adjust = const SubjectAdjust(),
    this.layerOrder,
  });

  final int schemaVersion;

  /// Editor asset file name of the imported original (PNG).
  final String sourceImageName;

  /// Editor asset file name of the cutout mask (grayscale PNG, white = keep);
  /// null = no cutout (subject fully opaque).
  final String? maskImageName;

  final CropRect? cropRect;
  final LayerTransform subjectTransform;
  final OutlineSettings outline;
  final List<TextLayer> textLayers;
  final List<ImageSubject> imageSubjects;
  final List<DrawStroke> drawStrokes;

  /// Color grade for the primary photo. Identity by default.
  final SubjectAdjust adjust;

  /// Bottom-to-top layer ids: `primary`, extra ids, `drawings`, text ids.
  /// Null or empty means the default paint order (primary → extras → draw →
  /// text). Unknown ids are ignored; new layers append in default order.
  final List<String>? layerOrder;

  EditorProject copyWith({
    String? Function()? maskImageName,
    CropRect? Function()? cropRect,
    LayerTransform? subjectTransform,
    OutlineSettings? outline,
    List<TextLayer>? textLayers,
    List<ImageSubject>? imageSubjects,
    List<DrawStroke>? drawStrokes,
    SubjectAdjust? adjust,
    List<String>? Function()? layerOrder,
  }) {
    return EditorProject(
      schemaVersion: schemaVersion,
      sourceImageName: sourceImageName,
      maskImageName: maskImageName != null
          ? maskImageName()
          : this.maskImageName,
      cropRect: cropRect != null ? cropRect() : this.cropRect,
      subjectTransform: subjectTransform ?? this.subjectTransform,
      outline: outline ?? this.outline,
      textLayers: textLayers ?? this.textLayers,
      imageSubjects: imageSubjects ?? this.imageSubjects,
      drawStrokes: drawStrokes ?? this.drawStrokes,
      adjust: adjust ?? this.adjust,
      layerOrder: layerOrder != null ? layerOrder() : this.layerOrder,
    );
  }

  /// Round-trips through [encode]/[decode]. Throws [FormatException] with a
  /// clear message on malformed input; unknown keys are ignored.
  Map<String, Object?> toJson() => {
    'schema_version': schemaVersion,
    'source_image_name': sourceImageName,
    'mask_image_name': maskImageName,
    'crop_rect': cropRect?.toJson(),
    'subject_transform': subjectTransform.toJson(),
    'outline': outline.toJson(),
    'text_layers': textLayers.map((layer) => layer.toJson()).toList(),
    'image_subjects': imageSubjects.map((s) => s.toJson()).toList(),
    'draw_strokes': drawStrokes.map((stroke) => stroke.toJson()).toList(),
    'adjust': adjust.toJson(),
    'layer_order': layerOrder,
  };

  factory EditorProject.fromJson(Map<String, Object?> json) {
    CropRect? cropRect;
    if (json.containsKey('crop_rect') && json['crop_rect'] != null) {
      final raw = json['crop_rect'];
      if (raw is! Map) {
        throw FormatException('invalid value for key: crop_rect');
      }
      cropRect = CropRect.fromJson(Map<String, Object?>.from(raw));
    }

    LayerTransform subjectTransform = const LayerTransform();
    if (json.containsKey('subject_transform') &&
        json['subject_transform'] != null) {
      final raw = json['subject_transform'];
      if (raw is! Map) {
        throw FormatException('invalid value for key: subject_transform');
      }
      subjectTransform = LayerTransform.fromJson(
        Map<String, Object?>.from(raw),
      );
    }

    OutlineSettings outline = const OutlineSettings();
    if (json.containsKey('outline') && json['outline'] != null) {
      final raw = json['outline'];
      if (raw is! Map) {
        throw FormatException('invalid value for key: outline');
      }
      outline = OutlineSettings.fromJson(Map<String, Object?>.from(raw));
    }

    final List<TextLayer> textLayers = [];
    if (json.containsKey('text_layers') && json['text_layers'] != null) {
      final raw = json['text_layers'];
      if (raw is! List) {
        throw FormatException('invalid value for key: text_layers');
      }
      for (final entry in raw) {
        if (entry is! Map) {
          throw FormatException('invalid value for key: text_layers');
        }
        textLayers.add(TextLayer.fromJson(Map<String, Object?>.from(entry)));
      }
    }

    final List<ImageSubject> imageSubjects = [];
    if (json.containsKey('image_subjects') && json['image_subjects'] != null) {
      final raw = json['image_subjects'];
      if (raw is! List) {
        throw FormatException('invalid value for key: image_subjects');
      }
      for (final entry in raw) {
        if (entry is! Map) {
          throw FormatException('invalid value for key: image_subjects');
        }
        imageSubjects.add(
          ImageSubject.fromJson(
            Map<String, Object?>.from(entry),
            fallbackOutline: outline,
          ),
        );
      }
    }

    final List<DrawStroke> drawStrokes = [];
    if (json.containsKey('draw_strokes') && json['draw_strokes'] != null) {
      final raw = json['draw_strokes'];
      if (raw is! List) {
        throw FormatException('invalid value for key: draw_strokes');
      }
      for (final entry in raw) {
        if (entry is! Map) {
          throw FormatException('invalid value for key: draw_strokes');
        }
        drawStrokes.add(DrawStroke.fromJson(Map<String, Object?>.from(entry)));
      }
    }

    SubjectAdjust adjust = const SubjectAdjust();
    if (json.containsKey('adjust') && json['adjust'] != null) {
      final raw = json['adjust'];
      if (raw is! Map) {
        throw FormatException('invalid value for key: adjust');
      }
      adjust = SubjectAdjust.fromJson(Map<String, Object?>.from(raw));
    }

    List<String>? layerOrder;
    if (json.containsKey('layer_order') && json['layer_order'] != null) {
      final raw = json['layer_order'];
      if (raw is! List) {
        throw FormatException('invalid value for key: layer_order');
      }
      layerOrder = [
        for (final entry in raw)
          if (entry is String)
            entry
          else
            throw FormatException('invalid value for key: layer_order'),
      ];
    }

    return EditorProject(
      schemaVersion: _readInt(json, 'schema_version', defaultValue: 1),
      sourceImageName: _requireString(json, 'source_image_name'),
      maskImageName: _readNullableString(json, 'mask_image_name'),
      cropRect: cropRect,
      subjectTransform: subjectTransform,
      outline: outline,
      textLayers: textLayers,
      imageSubjects: imageSubjects,
      drawStrokes: drawStrokes,
      adjust: adjust,
      layerOrder: layerOrder,
    );
  }

  /// JSON string for Sticker.projectJson.
  String encode() => jsonEncode(toJson());

  static EditorProject decode(String projectJson) {
    final decoded = jsonDecode(projectJson);
    if (decoded is! Map) {
      throw FormatException('expected JSON object');
    }
    return EditorProject.fromJson(Map<String, Object?>.from(decoded));
  }
}

double _readDouble(
  Map<String, Object?> json,
  String key, {
  required double defaultValue,
}) {
  final value = json[key];
  if (value == null) return defaultValue;
  if (value is num) return value.toDouble();
  throw FormatException('invalid value for key: $key');
}

double _requireDouble(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) {
    throw FormatException('missing required key: $key');
  }
  if (value is num) return value.toDouble();
  throw FormatException('invalid value for key: $key');
}

int _readInt(
  Map<String, Object?> json,
  String key, {
  required int defaultValue,
}) {
  final value = json[key];
  if (value == null) return defaultValue;
  if (value is num) return value.toInt();
  throw FormatException('invalid value for key: $key');
}

bool _readBool(
  Map<String, Object?> json,
  String key, {
  required bool defaultValue,
}) {
  final value = json[key];
  if (value == null) return defaultValue;
  if (value is bool) return value;
  throw FormatException('invalid value for key: $key');
}

String _requireString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) {
    throw FormatException('missing required key: $key');
  }
  if (value is String) return value;
  throw FormatException('invalid value for key: $key');
}

int? _readNullableInt(Map<String, Object?> json, String key) {
  if (!json.containsKey(key) || json[key] == null) return null;
  final value = json[key];
  if (value is num) return value.toInt();
  throw FormatException('invalid value for key: $key');
}

double? _readNullableDouble(Map<String, Object?> json, String key) {
  if (!json.containsKey(key) || json[key] == null) return null;
  final value = json[key];
  if (value is num) return value.toDouble();
  throw FormatException('invalid value for key: $key');
}

String _textBackgroundKindToJson(TextBackgroundKind kind) {
  switch (kind) {
    case TextBackgroundKind.none:
      return 'none';
    case TextBackgroundKind.white:
      return 'white';
    case TextBackgroundKind.dark:
      return 'dark';
    case TextBackgroundKind.textColor:
      return 'text_color';
    case TextBackgroundKind.custom:
      return 'custom';
  }
}

TextBackgroundKind _parseTextBackgroundKind(String raw) {
  switch (raw) {
    case 'none':
      return TextBackgroundKind.none;
    case 'white':
      return TextBackgroundKind.white;
    case 'dark':
      return TextBackgroundKind.dark;
    case 'text_color':
      return TextBackgroundKind.textColor;
    case 'custom':
      return TextBackgroundKind.custom;
    default:
      throw FormatException('invalid value for key: background_kind');
  }
}

String _drawBrushKindToJson(DrawBrushKind kind) {
  switch (kind) {
    case DrawBrushKind.pen:
      return 'pen';
    case DrawBrushKind.marker:
      return 'marker';
    case DrawBrushKind.eraser:
      return 'eraser';
  }
}

DrawBrushKind _parseDrawBrushKind(String raw) {
  switch (raw) {
    case 'pen':
      return DrawBrushKind.pen;
    case 'marker':
      return DrawBrushKind.marker;
    case 'eraser':
      return DrawBrushKind.eraser;
    default:
      throw FormatException('invalid value for key: kind');
  }
}

List<double> _readDrawPoints(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) {
    throw FormatException('missing required key: $key');
  }
  if (value is! List) {
    throw FormatException('invalid value for key: $key');
  }
  if (value.isEmpty || value.length.isOdd) {
    throw FormatException('invalid value for key: $key');
  }
  final points = <double>[];
  for (final entry in value) {
    if (entry is! num) {
      throw FormatException('invalid value for key: $key');
    }
    points.add(entry.toDouble());
  }
  return points;
}

String? _readNullableString(Map<String, Object?> json, String key) {
  if (!json.containsKey(key) || json[key] == null) return null;
  final value = json[key];
  if (value is String) return value;
  throw FormatException('invalid value for key: $key');
}

/// Bundled OFL font families (loaded via google_fonts).
abstract final class EditorFonts {
  static const families = [
    'Bricolage Grotesque',
    'Inter',
    'Caveat',
    'Bangers',
    'Lobster',
    'Anton',
    'Permanent Marker',
    'Pacifico',
  ];
}
