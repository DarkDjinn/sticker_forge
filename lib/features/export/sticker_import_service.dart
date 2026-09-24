/// Turns arbitrary picked images into spec-compliant stickers and tray icons.
///
/// Pipeline: decode any supported image format (dart:ui codec) → fit onto a
/// transparent square canvas (contain, centered, never cropped or stretched) →
/// raw RGBA → WebPEncoder (quality ladder + verification) → save bytes via
/// FileStorageService → insert/update rows via PackDao (which owns the
/// imageDataVersion bump).
library;

// Constructor exposes public named params mapped onto private fields.
// ignore_for_file: prefer_initializing_formals

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:uuid/uuid.dart';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import '../../domain/sticker_specs.dart';
import 'webp_encoder.dart';

/// Raised when an import cannot produce a valid sticker.
class StickerImportException implements Exception {
  /// One of: 'unreadable_image' (bytes failed to decode),
  /// 'pack_full' (pack already has 30 stickers),
  /// 'pack_missing' (no pack with that identifier),
  /// 'pack_is_animated' (pack holds animated stickers; still images need a
  /// still pack), plus pass-throughs of WebpEncodeException codes
  /// ('too_large', ...).
  final String code;

  /// User-facing, copy rules apply.
  final String message;

  const StickerImportException(this.code, this.message);

  @override
  String toString() => 'StickerImportException($code): $message';
}

class StickerImportService {
  final WebPEncoder _encoder;
  final FileStorageService _storage;
  final PackDao _dao;

  StickerImportService({
    required WebPEncoder encoder,
    required FileStorageService storage,
    required PackDao dao,
  }) : _encoder = encoder,
       _storage = storage,
       _dao = dao;

  /// Imports [imageBytes] into the pack as a new sticker appended at the end.
  ///
  /// - Decodes any format dart:ui supports; opaque sources sit on a transparent
  ///   canvas, so the result always carries alpha.
  /// - Output is exactly 512x512, <= 100 KB. This service is static-only;
  ///   animated imports are Milestone 6. A pack that already holds animated
  ///   stickers is refused with 'pack_is_animated' — packs are never mixed.
  /// - [emojis] defaults to a sensible tag; WhatsApp search needs at least one.
  /// - When [autoGenerateTrayIfMissing] and the pack has an empty trayImagePath,
  ///   also generates the 96x96 tray from the same image and persists it via
  ///   updatePackMetadata(trayImagePath:). The tray is rendered and encoded
  ///   BEFORE the sticker file/row are written — the encode is the
  ///   failure-prone step (size cap), so a tray failure here leaves nothing
  ///   persisted at all.
  ///
  /// Throws [StickerImportException] on any failure.
  Future<Sticker> importImageAsSticker({
    required String packIdentifier,
    required Uint8List imageBytes,
    List<String> emojis = const ['🙂'],
    bool autoGenerateTrayIfMissing = true,
  }) async {
    final pack = await _loadPackWithRoom(packIdentifier);
    final source = await _decode(imageBytes);
    try {
      final needsTray = autoGenerateTrayIfMissing && pack.trayImagePath.isEmpty;
      // Render + encode the tray first: it's the step that can fail (size
      // cap), and nothing should be persisted if it does.
      final trayBytes = needsTray ? await _renderTrayBytes(source) : null;

      final sticker = await _saveSticker(
        pack: pack,
        source: source,
        emojis: emojis,
      );

      if (trayBytes != null) {
        final trayPath = await _storage.saveTrayBytes(
          packIdentifier,
          trayBytes,
        );
        await _dao.updatePackMetadata(packIdentifier, trayImagePath: trayPath);
      }
      return sticker;
    } finally {
      source.dispose();
    }
  }

  /// Renders [imageBytes] into 96x96 <= 50 KB WebP tray bytes without saving
  /// or persisting anything. Exposed so callers that need to encode-before-
  /// persist across a second persistence pipeline (the animated import
  /// service's tray, which precedes its own sticker save) can fail before
  /// writing anything.
  Future<Uint8List> renderTrayBytes({required Uint8List imageBytes}) async {
    final source = await _decode(imageBytes);
    try {
      return await _renderTrayBytes(source);
    } finally {
      source.dispose();
    }
  }

  /// Renders [imageBytes] into a 96x96 <= 50 KB WebP tray icon, saves it, and
  /// returns the saved file path. Does NOT touch the pack row — callers decide
  /// when to persist (tray override flow in the metadata screen).
  Future<String> generateTrayFromImage({
    required String packIdentifier,
    required Uint8List imageBytes,
  }) async {
    final source = await _decode(imageBytes);
    try {
      return await _renderAndSaveTray(packIdentifier, source);
    } finally {
      source.dispose();
    }
  }

  // --- Pack lookup ----------------------------------------------------------

  /// Loads [packIdentifier] and checks it can accept a new still sticker:
  /// it must exist, have room, and not already be an animated pack (packs
  /// are never mixed — animated imports go through
  /// AnimatedStickerImportService instead).
  Future<StickerPack> _loadPackWithRoom(String packIdentifier) async {
    final pack = await _dao.getPack(packIdentifier);
    if (pack == null) {
      throw const StickerImportException(
        'pack_missing',
        "That pack isn't there anymore — go back and pick another pack",
      );
    }
    if (pack.stickers.length >= StickerSpecs.maxStickersPerPack) {
      throw const StickerImportException(
        'pack_full',
        'This pack is full — remove a sticker to add another',
      );
    }
    if (pack.isAnimated) {
      throw const StickerImportException(
        'pack_is_animated',
        'This pack holds animated stickers — still images need a still pack',
      );
    }
    return pack;
  }

  // --- Decode ---------------------------------------------------------------

  /// Decodes the first frame of [imageBytes] in whatever format dart:ui
  /// supports. An animated source contributes its first frame only; animated
  /// stickers are Milestone 6.
  Future<ui.Image> _decode(Uint8List imageBytes) async {
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(imageBytes);
      final frame = await codec.getNextFrame();
      return frame.image;
    } catch (_) {
      throw const StickerImportException(
        'unreadable_image',
        "Couldn't read that image — try a different photo",
      );
    } finally {
      codec?.dispose();
    }
  }

  // --- Persist --------------------------------------------------------------

  Future<Sticker> _saveSticker({
    required StickerPack pack,
    required ui.Image source,
    required List<String> emojis,
  }) async {
    final bytes = await _renderAndEncode(
      source,
      side: StickerSpecs.stickerSidePx,
      maxBytes: StickerSpecs.maxStaticStickerBytes,
      requireAlpha: true,
    );
    final stickerId = const Uuid().v4();
    final filePath = await _storage.saveStickerBytes(
      pack.identifier,
      stickerId,
      bytes,
    );
    final sticker = Sticker(
      id: stickerId,
      filePath: filePath,
      emojis: emojis,
      accessibilityText: null,
      sortOrder: _nextSortOrder(pack.stickers),
      projectJson: null,
    );
    await _dao.upsertSticker(pack.identifier, sticker);
    return sticker;
  }

  Future<String> _renderAndSaveTray(
    String packIdentifier,
    ui.Image source,
  ) async {
    final bytes = await _renderTrayBytes(source);
    return _storage.saveTrayBytes(packIdentifier, bytes);
  }

  /// Renders + encodes a 96x96 <= 50 KB WebP tray from [source] without
  /// saving it anywhere.
  Future<Uint8List> _renderTrayBytes(ui.Image source) {
    return _renderAndEncode(
      source,
      side: StickerSpecs.traySidePx,
      maxBytes: StickerSpecs.maxTrayBytes,
      requireAlpha: false,
    );
  }

  int _nextSortOrder(List<Sticker> stickers) {
    if (stickers.isEmpty) return 0;
    return stickers.map((s) => s.sortOrder).reduce(math.max) + 1;
  }

  // --- Render + encode ------------------------------------------------------

  Future<Uint8List> _renderAndEncode(
    ui.Image source, {
    required int side,
    required int maxBytes,
    required bool requireAlpha,
  }) async {
    final rgba = await _renderContainFitRgba(source, side);
    try {
      final encoded = await _encoder.encode(
        rgba,
        width: side,
        height: side,
        maxBytes: maxBytes,
        requireAlpha: requireAlpha,
      );
      return encoded.bytes;
    } on WebpEncodeException catch (e) {
      throw StickerImportException(e.code, e.message);
    }
  }

  /// Draws [source] centered on a transparent [side] x [side] canvas, scaled
  /// to fit entirely inside it, and returns the tightly packed RGBA pixels.
  /// Uniform scaling plus letterboxing means nothing is ever cropped or
  /// stretched, and an opaque source still yields an image with alpha.
  Future<Uint8List> _renderContainFitRgba(ui.Image source, int side) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      source,
      ui.Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      _containRect(
        sourceWidth: source.width,
        sourceHeight: source.height,
        side: side,
      ),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final picture = recorder.endRecording();
    ui.Image? rendered;
    try {
      rendered = await picture.toImage(side, side);
      // Straight alpha per the channel contract in webp_encoder.dart —
      // rawRgba would hand the encoder premultiplied bytes.
      final pixels = await rendered.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (pixels == null) {
        throw const StickerImportException(
          'unreadable_image',
          "Couldn't read that image — try a different photo",
        );
      }
      return pixels.buffer.asUint8List(
        pixels.offsetInBytes,
        pixels.lengthInBytes,
      );
    } finally {
      rendered?.dispose();
      picture.dispose();
    }
  }

  ui.Rect _containRect({
    required int sourceWidth,
    required int sourceHeight,
    required int side,
  }) {
    final scale = math.min(side / sourceWidth, side / sourceHeight);
    final width = sourceWidth * scale;
    final height = sourceHeight * scale;
    return ui.Rect.fromLTWH(
      (side - width) / 2,
      (side - height) / 2,
      width,
      height,
    );
  }
}
