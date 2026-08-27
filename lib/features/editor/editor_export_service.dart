/// FROZEN INTERFACE — renders an EditorProject to a spec-compliant sticker
/// and persists it. Implemented in M5 T6.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show TextPainter, TextSpan, TextStyle;
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import '../../domain/sticker_specs.dart';
import '../export/webp_encoder.dart';
import 'editor_project.dart';
import 'mask_ops.dart';
import 'subject_geometry.dart';
import 'segmentation_service.dart' show maskFromDecodedRgba;

/// Thrown on export failures; [message] is user-facing (copy rules apply).
class EditorExportException implements Exception {
  const EditorExportException(this.code, this.message);

  /// 'render_failed' | 'empty_sticker' | 'pack_missing' | encoder codes
  /// passed through ('too_large', 'encode_failed', 'verify_failed', ...).
  final String code;
  final String message;

  @override
  String toString() => 'EditorExportException($code): $message';
}

class EditorExportService {
  EditorExportService({
    required this._encoder,
    required this._storage,
    required this._dao,
  });

  final WebPEncoder _encoder;
  final FileStorageService _storage;
  final PackDao _dao;

  /// Renders [project] at exactly 512x512 and saves it as [stickerId] in
  /// [packIdentifier], creating or replacing the sticker row (existing row:
  /// keep emojis/sortOrder/accessibilityText, replace filePath bytes and
  /// projectJson; new row: sortOrder = max+1, emojis empty).
  ///
  /// Render order (all in 512-space): transparent canvas → primary outline
  /// + primary subject → extra [EditorProject.imageSubjects] (each with the
  /// global outline when enabled and that extra has a mask) → text layers.
  /// Throws [EditorExportException] 'empty_sticker' ("This sticker is empty
  /// — restore some of the image first") when the final RGBA is fully
  /// transparent.
  ///
  /// Encoding: 100 KB cap, alpha required, tray untouched (only first import
  /// auto-generates trays). The DAO bump refreshes WhatsApp via the publisher
  /// automatically.
  Future<Sticker> renderAndSave({
    required String packIdentifier,
    required String stickerId,
    required EditorProject project,
  }) async {
    final rgba = await renderRgba(packIdentifier, stickerId, project);

    final EncodedWebp encoded;
    try {
      encoded = await _encoder.encode(
        rgba,
        width: StickerSpecs.stickerSidePx,
        height: StickerSpecs.stickerSidePx,
        maxBytes: StickerSpecs.maxStaticStickerBytes,
        requireAlpha: true,
      );
    } on WebpEncodeException catch (e) {
      throw EditorExportException(e.code, e.message);
    }

    final filePath = await _storage.saveStickerBytes(
      packIdentifier,
      stickerId,
      encoded.bytes,
    );

    // The render itself already succeeded by this point — a null pack here
    // means it was deleted concurrently, not a rendering problem, hence the
    // dedicated code rather than reusing 'render_failed'.
    final pack = await _dao.getPack(packIdentifier);
    if (pack == null) {
      throw const EditorExportException(
        'pack_missing',
        "That pack isn't there anymore — go back and pick another pack",
      );
    }

    final projectJson = project.encode();
    final existing = _findSticker(pack.stickers, stickerId);
    final sticker = existing != null
        ? existing.copyWith(filePath: filePath, projectJson: projectJson)
        : Sticker(
            id: stickerId,
            filePath: filePath,
            emojis: const [],
            accessibilityText: '',
            sortOrder: _nextSortOrder(pack.stickers),
            projectJson: projectJson,
          );

    await _dao.upsertSticker(packIdentifier, sticker);
    return sticker;
  }

  /// Pure render step exposed for tests and previews: 512x512 RGBA bytes.
  Future<Uint8List> renderRgba(
    String packIdentifier,
    String stickerId,
    EditorProject project,
  ) async {
    ui.Image? sourceImage;
    ui.Image? subjectImage;
    ui.Image? outlineImage;
    ui.Picture? picture;
    ui.Image? rendered;
    try {
      sourceImage = await _decodeEditorAsset(
        packIdentifier,
        stickerId,
        project.sourceImageName,
      );

      final mask = await _loadMask(
        packIdentifier,
        stickerId,
        project.maskImageName,
        sourceImage,
      );

      final sourceRgba = await _toStraightRgba(sourceImage);
      if (mask != null) {
        final maskedRgba = Uint8List.fromList(sourceRgba);
        applyMaskInPlace(maskedRgba, mask);
        subjectImage = await _imageFromRgba(
          maskedRgba,
          sourceImage.width,
          sourceImage.height,
        );
      } else {
        subjectImage = sourceImage;
      }

      final geometry = SubjectGeometry.of(project, sourceImage);
      if (!geometry.isValid) {
        throw const EditorExportException(
          'render_failed',
          'Rendering failed — try again',
        );
      }

      if (project.outline.enabled && mask != null) {
        final radius = geometry.canvasLengthToSource(project.outline.width);
        final dilated = dilateMask(
          mask,
          sourceImage.width,
          sourceImage.height,
          radius: radius,
        );
        final silhouette = _outlineSilhouetteRgba(
          dilated,
          mask,
          project.outline.colorArgb,
        );
        outlineImage = await _imageFromRgba(
          silhouette,
          sourceImage.width,
          sourceImage.height,
        );
      }

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);

      if (outlineImage != null) {
        _drawSubjectLayer(canvas, outlineImage, geometry);
      }
      _drawSubjectLayer(canvas, subjectImage, geometry);

      final extraDisposables = <ui.Image>[];
      try {
        for (final extra in project.imageSubjects) {
          await _drawImageSubject(
            canvas,
            packIdentifier,
            stickerId,
            project,
            extra,
            extraDisposables,
          );
        }

        for (final layer in project.textLayers) {
          _drawTextLayer(canvas, layer);
        }
      } finally {
        for (final image in extraDisposables) {
          image.dispose();
        }
      }

      picture = recorder.endRecording();
      rendered = await picture.toImage(
        StickerSpecs.stickerSidePx,
        StickerSpecs.stickerSidePx,
      );
      final byteData = await rendered.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (byteData == null) {
        throw const EditorExportException(
          'render_failed',
          'Rendering failed — try again',
        );
      }
      final rgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );

      if (_isFullyTransparent(rgba)) {
        throw const EditorExportException(
          'empty_sticker',
          'This sticker is empty — restore some of the image first',
        );
      }

      return rgba;
    } on EditorExportException {
      rethrow;
    } catch (_) {
      throw const EditorExportException(
        'render_failed',
        'Rendering failed — try again',
      );
    } finally {
      sourceImage?.dispose();
      if (subjectImage != null && !identical(subjectImage, sourceImage)) {
        subjectImage.dispose();
      }
      outlineImage?.dispose();
      rendered?.dispose();
      picture?.dispose();
    }
  }

  // --- Asset loading ----------------------------------------------------

  Future<ui.Image> _decodeEditorAsset(
    String packIdentifier,
    String stickerId,
    String fileName,
  ) async {
    final path = await _storage.editorAssetPath(
      packIdentifier,
      stickerId,
      fileName,
    );
    final bytes = await _storage.readBytes(path);
    return _decodeImage(bytes);
  }

  /// Loads the source-space alpha mask (255 = keep), or null when the
  /// project has no cutout. Validates the mask matches the source's
  /// dimensions, since the mask ops below assume identical geometry.
  Future<Uint8List?> _loadMask(
    String packIdentifier,
    String stickerId,
    String? maskImageName,
    ui.Image sourceImage,
  ) async {
    if (maskImageName == null) return null;
    final maskImage = await _decodeEditorAsset(
      packIdentifier,
      stickerId,
      maskImageName,
    );
    try {
      if (maskImage.width != sourceImage.width ||
          maskImage.height != sourceImage.height) {
        throw const EditorExportException(
          'render_failed',
          'The cutout mask no longer matches the source image — try '
              're-cutting the subject',
        );
      }
      final maskRgba = await _toStraightRgba(maskImage);
      return maskFromDecodedRgba(maskRgba, maskImage.width, maskImage.height);
    } finally {
      maskImage.dispose();
    }
  }

  Future<ui.Image> _decodeImage(Uint8List bytes) async {
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
    }
  }

  Future<Uint8List> _toStraightRgba(ui.Image image) async {
    final byteData = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (byteData == null) {
      throw const EditorExportException(
        'render_failed',
        'Rendering failed — try again',
      );
    }
    return byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
  }

  /// Builds a [ui.Image] from [straightRgba] (straight/unassociated alpha —
  /// our masks, mask-applied source, and outline rasters are all computed in
  /// that space). [ui.PixelFormat.rgba8888] is documented as premultiplied,
  /// so the bytes are premultiplied first; uploading straight bytes under
  /// that format would make dart:ui treat already-straight RGB as if it had
  /// already been scaled by alpha, and unpremultiplying it again on readback
  /// (our [_toStraightRgba] / the final [ui.ImageByteFormat.rawStraightRgba]
  /// readback) would inflate RGB into over-bright fringes wherever alpha is
  /// partial (soft mask edges, translucent outline colors).
  Future<ui.Image> _imageFromRgba(
    Uint8List straightRgba,
    int width,
    int height,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      _premultiplyRgba(straightRgba),
    );
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    ui.Codec? codec;
    try {
      codec = await descriptor.instantiateCodec();
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
  }

  /// Returns a new buffer with [straightRgba]'s RGB channels premultiplied
  /// by alpha (never mutates [straightRgba], since callers may still hold
  /// onto it). Fully opaque pixels are left untouched to skip pointless
  /// rounding.
  Uint8List _premultiplyRgba(Uint8List straightRgba) {
    final premultiplied = Uint8List.fromList(straightRgba);
    for (var i = 0; i < premultiplied.length; i += 4) {
      final alpha = premultiplied[i + 3];
      if (alpha == 255) continue;
      premultiplied[i] = premultiplied[i] * alpha ~/ 255;
      premultiplied[i + 1] = premultiplied[i + 1] * alpha ~/ 255;
      premultiplied[i + 2] = premultiplied[i + 2] * alpha ~/ 255;
    }
    return premultiplied;
  }

  // --- Drawing ------------------------------------------------------------

  /// Draws [image] (the masked subject or the outline raster, both living in
  /// source space) through the shared frozen render chain: crop subrect,
  /// contain-fit, subject transform about the 512-space canvas centre.
  void _drawSubjectLayer(
    ui.Canvas canvas,
    ui.Image image,
    SubjectGeometry geometry,
  ) {
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    canvas.drawImageRect(
      image,
      geometry.sourceRect,
      geometry.destRect,
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    canvas.restore();
  }

  Future<void> _drawImageSubject(
    ui.Canvas canvas,
    String packIdentifier,
    String stickerId,
    EditorProject project,
    ImageSubject extra,
    List<ui.Image> disposables,
  ) async {
    final sourceImage = await _decodeEditorAsset(
      packIdentifier,
      stickerId,
      extra.sourceImageName,
    );
    disposables.add(sourceImage);

    final mask = await _loadMask(
      packIdentifier,
      stickerId,
      extra.maskImageName,
      sourceImage,
    );

    final sourceRgba = await _toStraightRgba(sourceImage);
    final ui.Image subjectImage;
    if (mask != null) {
      final maskedRgba = Uint8List.fromList(sourceRgba);
      applyMaskInPlace(maskedRgba, mask);
      subjectImage = await _imageFromRgba(
        maskedRgba,
        sourceImage.width,
        sourceImage.height,
      );
      disposables.add(subjectImage);
    } else {
      subjectImage = sourceImage;
    }

    final geometry = SubjectGeometry(
      sourceWidth: sourceImage.width,
      sourceHeight: sourceImage.height,
      cropRect: extra.cropRect,
      transform: extra.transform,
    );
    if (!geometry.isValid) {
      throw const EditorExportException(
        'render_failed',
        'Rendering failed — try again',
      );
    }

    if (extra.outline.enabled && mask != null) {
      final radius = geometry.canvasLengthToSource(extra.outline.width);
      final dilated = dilateMask(
        mask,
        sourceImage.width,
        sourceImage.height,
        radius: radius,
      );
      final silhouette = _outlineSilhouetteRgba(
        dilated,
        mask,
        extra.outline.colorArgb,
      );
      final outlineImage = await _imageFromRgba(
        silhouette,
        sourceImage.width,
        sourceImage.height,
      );
      disposables.add(outlineImage);
      _drawSubjectLayer(canvas, outlineImage, geometry);
    }
    _drawSubjectLayer(canvas, subjectImage, geometry);
  }

  /// Draws [layer] about its own transform.offset as center (the offset IS)
  /// the layer center in 512-space): rotate then scale about that center.
  /// A stroke, when set, is painted as a second pass underneath the fill.
  void _drawTextLayer(ui.Canvas canvas, TextLayer layer) {
    final fontFamily = _resolveFontFamily(layer.fontFamily);
    final transform = layer.transform;

    TextPainter buildPainter({ui.Paint? foreground, ui.Color? color}) {
      final painter = TextPainter(
        text: TextSpan(
          text: layer.text,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: layer.fontSize,
            color: color,
            foreground: foreground,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      );
      painter.layout();
      return painter;
    }

    canvas.save();
    canvas.translate(transform.offset.dx, transform.offset.dy);
    canvas.rotate(transform.rotationRad);
    canvas.scale(
      transform.scale * (transform.flipH ? -1.0 : 1.0),
      transform.scale * (transform.flipV ? -1.0 : 1.0),
    );

    final strokeColor = layer.strokeColorArgb;
    if (strokeColor != null && layer.strokeWidth > 0) {
      final strokePainter = buildPainter(
        foreground: ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = layer.strokeWidth
          ..color = ui.Color(strokeColor),
      );
      strokePainter.paint(
        canvas,
        ui.Offset(-strokePainter.width / 2, -strokePainter.height / 2),
      );
    }

    final fillPainter = buildPainter(color: ui.Color(layer.colorArgb));
    fillPainter.paint(
      canvas,
      ui.Offset(-fillPainter.width / 2, -fillPainter.height / 2),
    );

    canvas.restore();
  }

  /// Resolves [fontFamily] (one of [EditorFonts.families]) to the loaded
  /// google_fonts family name, falling back to the platform default font
  /// (null family) when the font can't be resolved — offline test hosts in
  /// particular.
  String? _resolveFontFamily(String fontFamily) {
    try {
      return GoogleFonts.getFont(fontFamily).fontFamily;
    } catch (_) {
      return null;
    }
  }

  /// Builds the outline raster: [dilated] (the mask grown by the outline
  /// radius) minus the original kept pixels, filled with [colorArgb] where
  /// the silhouette is set and fully transparent elsewhere.
  Uint8List _outlineSilhouetteRgba(
    Uint8List dilated,
    Uint8List mask,
    int colorArgb, {
    int threshold = 128,
  }) {
    final pixelCount = mask.length;
    final rgba = Uint8List(pixelCount * 4);
    final alpha = (colorArgb >> 24) & 0xFF;
    final red = (colorArgb >> 16) & 0xFF;
    final green = (colorArgb >> 8) & 0xFF;
    final blue = colorArgb & 0xFF;
    for (var i = 0; i < pixelCount; i++) {
      if (dilated[i] != 255 || mask[i] >= threshold) continue;
      final base = i * 4;
      rgba[base] = red;
      rgba[base + 1] = green;
      rgba[base + 2] = blue;
      rgba[base + 3] = alpha;
    }
    return rgba;
  }

  bool _isFullyTransparent(Uint8List rgba) {
    for (var i = 3; i < rgba.length; i += 4) {
      if (rgba[i] != 0) return false;
    }
    return true;
  }

  Sticker? _findSticker(List<Sticker> stickers, String stickerId) {
    for (final sticker in stickers) {
      if (sticker.id == stickerId) return sticker;
    }
    return null;
  }

  int _nextSortOrder(List<Sticker> stickers) {
    if (stickers.isEmpty) return 0;
    return stickers.map((s) => s.sortOrder).reduce(math.max) + 1;
  }
}
