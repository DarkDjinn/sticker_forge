/// FROZEN INTERFACE — imports a picked animated image (GIF / animated WebP)
/// into an ANIMATED pack as a spec-compliant animated WebP sticker.
/// Implemented in M6 T6.
///
/// Pipeline: AnimatedFrameExtractor (decode, 512-fit, duration rules) →
/// AnimatedWebPEncoder (quality/fps strategy under 500 KB) → save bytes via
/// FileStorageService.saveStickerBytes → PackDao.upsertSticker (which owns
/// the imageDataVersion bump). Tray icons are always static (spec):
/// when the pack has none, the injected StickerImportService renders one
/// from the source's first frame via generateTrayFromImage.
library;

// Constructor exposes public named params mapped onto private fields.
// ignore_for_file: prefer_initializing_formals

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import '../../domain/sticker_specs.dart';
import 'animated_frame_extractor.dart';
import 'animated_webp_encoder.dart';
import 'sticker_import_service.dart';
import 'video_frame_extractor.dart';

/// Raised when an animated import cannot produce a valid sticker. Codes:
/// - 'pack_missing'      no pack with that identifier.
/// - 'pack_full'         pack already has 30 stickers.
/// - 'pack_not_animated' target pack is static — packs are never mixed.
/// - pass-throughs of AnimatedExtractException codes ('unreadable_image',
///   'not_animated') and AnimatedWebpEncodeException codes ('too_large', …).
class AnimatedStickerImportException implements Exception {
  final String code;

  /// User-facing, copy rules apply.
  final String message;

  const AnimatedStickerImportException(this.code, this.message);

  @override
  String toString() => 'AnimatedStickerImportException($code): $message';
}

class AnimatedStickerImportService {
  final AnimatedFrameExtractor _extractor;
  final AnimatedWebPEncoder _encoder;
  final FileStorageService _storage;
  final PackDao _dao;
  final StickerImportService _staticImport;
  final VideoFrameExtractor? _videoExtractor;

  AnimatedStickerImportService({
    required AnimatedFrameExtractor extractor,
    required AnimatedWebPEncoder encoder,
    required FileStorageService storage,
    required PackDao dao,
    required StickerImportService staticImport,
    VideoFrameExtractor? videoExtractor,
  })  : _extractor = extractor,
        _encoder = encoder,
        _storage = storage,
        _dao = dao,
        _staticImport = staticImport,
        _videoExtractor = videoExtractor;

  /// Imports [imageBytes] into the animated pack as a new sticker appended
  /// at the end.
  ///
  /// - The pack must exist, have room, and have isAnimated == true
  ///   ('pack_not_animated' otherwise — the UI routes static packs to
  ///   StickerImportService instead).
  /// - Output is exactly 512x512 animated WebP, <= 500 KB, durations per
  ///   the extractor rules, infinite loop.
  /// - [emojis] defaults to a sensible tag; WhatsApp search needs at least
  ///   one.
  /// - When [autoGenerateTrayIfMissing] and the pack has an empty
  ///   trayImagePath, a STATIC 96x96 tray is generated from the source
  ///   image (first frame) and persisted via updatePackMetadata.
  ///
  /// Throws [AnimatedStickerImportException] on any failure.
  Future<Sticker> importAnimatedImageAsSticker({
    required String packIdentifier,
    required Uint8List imageBytes,
    List<String> emojis = const ['🙂'],
    bool autoGenerateTrayIfMissing = true,
  }) async {
    final pack = await _loadAnimatedPackWithRoom(packIdentifier);
    final extracted = await _extract(imageBytes);
    final encoded = await _encode(extracted);
    final sticker = await _saveSticker(
      pack: pack,
      bytes: encoded.bytes,
      emojis: emojis,
    );

    if (autoGenerateTrayIfMissing && pack.trayImagePath.isEmpty) {
      await _generateAndPersistTray(pack.identifier, imageBytes);
    }

    return sticker;
  }

  /// Imports a local video file into the animated pack as a new sticker
  /// appended at the end.
  ///
  /// Same pack rules as [importAnimatedImageAsSticker]. Frames come from
  /// [VideoFrameExtractor.extractFromPath]; tray, when missing, is rendered
  /// from [VideoExtractResult.traySourceBytes].
  ///
  /// Throws [AnimatedStickerImportException] on any failure. When no
  /// video extractor is wired, the code is `unsupported`.
  Future<Sticker> importVideoAsSticker({
    required String packIdentifier,
    required String videoPath,
    List<String> emojis = const ['🙂'],
    bool autoGenerateTrayIfMissing = true,
  }) async {
    if (_videoExtractor == null) {
      throw const AnimatedStickerImportException(
        'unsupported',
        "Video stickers aren't available on this device",
      );
    }
    final pack = await _loadAnimatedPackWithRoom(packIdentifier);
    final extracted = await _extractVideo(videoPath);
    final encoded = await _encode(extracted.animation);
    final sticker = await _saveSticker(
      pack: pack,
      bytes: encoded.bytes,
      emojis: emojis,
    );

    if (autoGenerateTrayIfMissing && pack.trayImagePath.isEmpty) {
      await _generateAndPersistTray(pack.identifier, extracted.traySourceBytes);
    }

    return sticker;
  }

  // --- Pack lookup ------------------------------------------------------

  Future<StickerPack> _loadAnimatedPackWithRoom(String packIdentifier) async {
    final pack = await _dao.getPack(packIdentifier);
    if (pack == null) {
      throw const AnimatedStickerImportException(
        'pack_missing',
        "That pack isn't there anymore — go back and pick another pack",
      );
    }
    if (pack.stickers.length >= StickerSpecs.maxStickersPerPack) {
      throw const AnimatedStickerImportException(
        'pack_full',
        'This pack is full — remove a sticker to add another',
      );
    }
    if (!pack.isAnimated) {
      throw const AnimatedStickerImportException(
        'pack_not_animated',
        'This pack holds still stickers — animated ones need an animated pack',
      );
    }
    return pack;
  }

  // --- Extract + encode ------------------------------------------------

  Future<ExtractedAnimation> _extract(Uint8List imageBytes) async {
    try {
      return await _extractor.extract(imageBytes);
    } on AnimatedExtractException catch (e) {
      throw AnimatedStickerImportException(e.code, e.message);
    }
  }

  Future<VideoExtractResult> _extractVideo(String videoPath) async {
    try {
      return await _videoExtractor!.extractFromPath(videoPath);
    } on VideoExtractException catch (e) {
      throw AnimatedStickerImportException(e.code, e.message);
    }
  }

  Future<AnimatedWebpEncodeResult> _encode(ExtractedAnimation extracted) async {
    try {
      return await _encoder.encode(
        extracted.frames,
        width: StickerSpecs.stickerSidePx,
        height: StickerSpecs.stickerSidePx,
        durationsMs: extracted.durationsMs,
        maxBytes: StickerSpecs.maxAnimatedStickerBytes,
      );
    } on AnimatedWebpEncodeException catch (e) {
      throw AnimatedStickerImportException(e.code, e.message);
    }
  }

  // --- Persist -----------------------------------------------------------

  Future<Sticker> _saveSticker({
    required StickerPack pack,
    required Uint8List bytes,
    required List<String> emojis,
  }) async {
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

  int _nextSortOrder(List<Sticker> stickers) {
    if (stickers.isEmpty) return 0;
    return stickers.map((s) => s.sortOrder).reduce(math.max) + 1;
  }

  // --- Tray ----------------------------------------------------------------

  /// Renders and persists a static tray from the source's first frame. A
  /// tray failure is surfaced as a full import failure — an animated
  /// sticker without a tray still leaves the pack invalid, so failing
  /// loudly beats a silent skip (matches the static service's behavior).
  Future<void> _generateAndPersistTray(
    String packIdentifier,
    Uint8List imageBytes,
  ) async {
    try {
      final trayPath = await _staticImport.generateTrayFromImage(
        packIdentifier: packIdentifier,
        imageBytes: imageBytes,
      );
      await _dao.updatePackMetadata(packIdentifier, trayImagePath: trayPath);
    } on StickerImportException catch (e) {
      throw AnimatedStickerImportException(e.code, e.message);
    }
  }
}
