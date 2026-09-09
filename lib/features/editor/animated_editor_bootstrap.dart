/// Extracts an animated sticker file into per-frame editor PNGs.
library;

// ignore_for_file: prefer_initializing_formals

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import '../export/animated_frame_extractor.dart';
import 'animated_editor_project.dart';
import 'editor_project.dart';

/// Writes `frame_NNN.png` under `editor/<stickerId>/` and returns a new
/// [AnimatedEditorProject]. Does not encode WebP. Does not upsert unless
/// [persistProjectJson] is true.
class AnimatedEditorBootstrap {
  AnimatedEditorBootstrap({
    required AnimatedFrameExtractor extractor,
    required FileStorageService storage,
    required PackDao dao,
  })  : _extractor = extractor,
        _storage = storage,
        _dao = dao;

  final AnimatedFrameExtractor _extractor;
  final FileStorageService _storage;
  final PackDao _dao;

  /// If [existingProjectJson] looks like an animated project, decode and
  /// return it (no re-extract). Otherwise extract [imageBytes], write PNGs,
  /// and return a new project (outline off).
  Future<AnimatedEditorProject> loadOrCreate({
    required String packIdentifier,
    required String stickerId,
    required Uint8List imageBytes,
    String? existingProjectJson,
    bool persistProjectJson = false,
  }) async {
    if (looksLikeAnimatedEditorProject(existingProjectJson)) {
      return AnimatedEditorProject.decode(existingProjectJson!);
    }

    final ExtractedAnimation extracted;
    try {
      extracted = await _extractor.extract(imageBytes);
    } on AnimatedExtractException {
      rethrow;
    }

    for (var i = 0; i < extracted.frames.length; i++) {
      final png = await _rgbaToPng(extracted.frames[i]);
      await _storage.saveEditorAssetBytes(
        packIdentifier,
        stickerId,
        animatedFrameAssetName(i),
        png,
      );
    }

    final project = AnimatedEditorProject(
      durationsMs: extracted.durationsMs,
      frames: [
        for (var i = 0; i < extracted.frames.length; i++)
          FrameEditState(sourceImageName: animatedFrameAssetName(i)),
      ],
      outline: const OutlineSettings(enabled: false),
    );

    if (persistProjectJson) {
      await _persistProjectJson(packIdentifier, stickerId, project);
    }

    return project;
  }

  /// Optional helper for tests / callers that already have a [Sticker].
  Future<AnimatedEditorProject> loadOrCreateFromSticker({
    required String packIdentifier,
    required Sticker sticker,
    bool persistProjectJson = false,
  }) async {
    final imageBytes = await _storage.readBytes(sticker.filePath);
    return loadOrCreate(
      packIdentifier: packIdentifier,
      stickerId: sticker.id,
      imageBytes: imageBytes,
      existingProjectJson: sticker.projectJson,
      persistProjectJson: persistProjectJson,
    );
  }

  Future<void> _persistProjectJson(
    String packIdentifier,
    String stickerId,
    AnimatedEditorProject project,
  ) async {
    final pack = await _dao.getPack(packIdentifier);
    if (pack == null) {
      throw StateError('No StickerPack with identifier "$packIdentifier"');
    }
    Sticker? sticker;
    for (final candidate in pack.stickers) {
      if (candidate.id == stickerId) {
        sticker = candidate;
        break;
      }
    }
    if (sticker == null) {
      throw StateError(
        'No sticker "$stickerId" in pack "$packIdentifier"',
      );
    }
    await _dao.upsertSticker(
      packIdentifier,
      sticker.copyWith(projectJson: project.encode()),
    );
  }
}

/// Encodes a tightly packed square straight-RGBA buffer to PNG.
///
/// Side length is inferred from the buffer (`sqrt(length / 4)`), so a
/// production 512×512 extract and a smaller test fixture both work.
/// RGB is premultiplied before [ui.ImageDescriptor.raw] because
/// [ui.PixelFormat.rgba8888] is documented as premultiplied.
Future<Uint8List> _rgbaToPng(Uint8List straightRgba) async {
  if (straightRgba.lengthInBytes % 4 != 0) {
    throw StateError('RGBA buffer length must be a multiple of 4');
  }
  final pixelCount = straightRgba.lengthInBytes ~/ 4;
  final side = math.sqrt(pixelCount).round();
  if (side * side != pixelCount) {
    throw StateError('RGBA buffer is not a square frame');
  }

  final buffer = await ui.ImmutableBuffer.fromUint8List(
    _premultiplyRgba(straightRgba),
  );
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: side,
    height: side,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  ui.Codec? codec;
  try {
    codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    try {
      final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) {
        throw StateError('Failed to encode frame PNG');
      }
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec?.dispose();
    descriptor.dispose();
    buffer.dispose();
  }
}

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
