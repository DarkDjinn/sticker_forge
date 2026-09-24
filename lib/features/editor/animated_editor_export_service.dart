/// Re-encodes an [AnimatedEditorProject] to an animated WebP in place.
library;

// ignore_for_file: prefer_initializing_formals

import 'dart:typed_data';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import '../../domain/sticker_specs.dart';
import '../export/animated_webp_encoder.dart';
import 'animated_editor_project.dart';
import 'editor_export_service.dart';

class AnimatedEditorExportException implements Exception {
  final String code;
  final String message;

  const AnimatedEditorExportException(this.code, this.message);

  @override
  String toString() => 'AnimatedEditorExportException($code): $message';
}

class AnimatedEditorExportService {
  AnimatedEditorExportService({
    required EditorExportService staticExport,
    required AnimatedWebPEncoder encoder,
    required FileStorageService storage,
    required PackDao dao,
  }) : _staticExport = staticExport,
       _encoder = encoder,
       _storage = storage,
       _dao = dao;

  final EditorExportService _staticExport;
  final AnimatedWebPEncoder _encoder;
  final FileStorageService _storage;
  final PackDao _dao;

  /// Renders [AnimatedEditorProject.slicedForExport] frames via
  /// [EditorExportService.renderRgba] on
  /// [AnimatedEditorProject.toEditorProject], encodes animated WebP,
  /// overwrites the same sticker file, upserts the full [project.encode]
  /// as [projectJson].
  /// Keeps emojis / a11y / sortOrder. Does not regenerate the tray.
  /// Returns the sticker as persisted (including DAO-stamped updatedAt).
  Future<Sticker> renderAndSave({
    required String packIdentifier,
    required String stickerId,
    required AnimatedEditorProject project,
  }) async {
    final pack = await _dao.getPack(packIdentifier);
    if (pack == null) {
      throw const AnimatedEditorExportException(
        'pack_missing',
        "That pack isn't there anymore — go back and pick another pack",
      );
    }

    final stickerIndex = pack.stickers.indexWhere((s) => s.id == stickerId);
    if (stickerIndex < 0) {
      throw const AnimatedEditorExportException(
        'sticker_missing',
        "That sticker isn't in this pack anymore",
      );
    }
    final existing = pack.stickers[stickerIndex];

    final encodedProject = project.slicedForExport();

    final rgbaList = <Uint8List>[];
    try {
      for (var i = 0; i < encodedProject.frames.length; i++) {
        rgbaList.add(
          await _staticExport.renderRgba(
            packIdentifier,
            stickerId,
            encodedProject.toEditorProject(i),
          ),
        );
      }
    } on EditorExportException catch (e) {
      throw AnimatedEditorExportException(e.code, e.message);
    }

    final AnimatedWebpEncodeResult encoded;
    try {
      encoded = await _encoder.encode(
        rgbaList,
        width: StickerSpecs.stickerSidePx,
        height: StickerSpecs.stickerSidePx,
        durationsMs: encodedProject.durationsMs,
        maxBytes: StickerSpecs.maxAnimatedStickerBytes,
      );
    } on AnimatedWebpEncodeException catch (e) {
      throw AnimatedEditorExportException(e.code, e.message);
    }

    final filePath = await _storage.saveStickerBytes(
      packIdentifier,
      stickerId,
      encoded.bytes,
    );

    final updated = existing.copyWith(
      filePath: filePath,
      projectJson: project.encode(),
    );
    await _dao.upsertSticker(packIdentifier, updated);
    // Re-read so callers get DAO-stamped updatedAt (image cache keys on it;
    // the on-disk sticker path is stable across saves).
    final persisted = await _dao.getPack(packIdentifier);
    final stored = persisted?.stickers
        .where((s) => s.id == stickerId)
        .firstOrNull;
    return stored ?? updated;
  }
}
