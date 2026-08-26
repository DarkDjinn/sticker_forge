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
///   (grayscale PNG, white = keep).
/// - JSON keys are the snake_case of each field name; schemaVersion guards
///   forward migrations. Unknown keys are ignored on read.
library;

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

  Map<String, Object?> toJson() => throw UnimplementedError('T2');

  factory LayerTransform.fromJson(Map<String, Object?> json) =>
      throw UnimplementedError('T2');
}

/// Crop rect in SOURCE image pixel space; null = uncropped.
class CropRect {
  const CropRect(this.left, this.top, this.width, this.height);

  final double left;
  final double top;
  final double width;
  final double height;

  Map<String, Object?> toJson() => throw UnimplementedError('T2');

  factory CropRect.fromJson(Map<String, Object?> json) =>
      throw UnimplementedError('T2');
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

  Map<String, Object?> toJson() => throw UnimplementedError('T2');

  factory OutlineSettings.fromJson(Map<String, Object?> json) =>
      throw UnimplementedError('T2');
}

/// One text layer. [fontFamily] must be one of [EditorFonts.families].
class TextLayer {
  const TextLayer({
    required this.id,
    required this.text,
    required this.fontFamily,
    this.fontSize = 64.0,
    this.colorArgb = 0xFFFFFFFF,
    this.strokeColorArgb,
    this.strokeWidth = 0.0,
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
  final LayerTransform transform;

  TextLayer copyWith({
    String? text,
    String? fontFamily,
    double? fontSize,
    int? colorArgb,
    int? Function()? strokeColorArgb,
    double? strokeWidth,
    LayerTransform? transform,
  }) {
    return TextLayer(
      id: id,
      text: text ?? this.text,
      fontFamily: fontFamily ?? this.fontFamily,
      fontSize: fontSize ?? this.fontSize,
      colorArgb: colorArgb ?? this.colorArgb,
      strokeColorArgb:
          strokeColorArgb != null ? strokeColorArgb() : this.strokeColorArgb,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      transform: transform ?? this.transform,
    );
  }

  Map<String, Object?> toJson() => throw UnimplementedError('T2');

  factory TextLayer.fromJson(Map<String, Object?> json) =>
      throw UnimplementedError('T2');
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

  EditorProject copyWith({
    String? Function()? maskImageName,
    CropRect? Function()? cropRect,
    LayerTransform? subjectTransform,
    OutlineSettings? outline,
    List<TextLayer>? textLayers,
  }) {
    return EditorProject(
      schemaVersion: schemaVersion,
      sourceImageName: sourceImageName,
      maskImageName: maskImageName != null ? maskImageName() : this.maskImageName,
      cropRect: cropRect != null ? cropRect() : this.cropRect,
      subjectTransform: subjectTransform ?? this.subjectTransform,
      outline: outline ?? this.outline,
      textLayers: textLayers ?? this.textLayers,
    );
  }

  /// Round-trips through [encode]/[decode]. Throws [FormatException] with a
  /// clear message on malformed input; unknown keys are ignored.
  Map<String, Object?> toJson() => throw UnimplementedError('T2');

  factory EditorProject.fromJson(Map<String, Object?> json) =>
      throw UnimplementedError('T2');

  /// JSON string for Sticker.projectJson.
  String encode() => throw UnimplementedError('T2');

  static EditorProject decode(String projectJson) =>
      throw UnimplementedError('T2');
}

/// The five bundled OFL font families (loaded via google_fonts).
abstract final class EditorFonts {
  static const families = [
    'Bricolage Grotesque',
    'Inter',
    'Caveat',
    'Bangers',
    'Lobster',
  ];
}
