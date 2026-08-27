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

import 'dart:typed_data';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import 'animated_frame_extractor.dart';
import 'animated_webp_encoder.dart';
import 'sticker_import_service.dart';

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

  AnimatedStickerImportService({
    required AnimatedFrameExtractor extractor,
    required AnimatedWebPEncoder encoder,
    required FileStorageService storage,
    required PackDao dao,
    required StickerImportService staticImport,
  })  : _extractor = extractor,
        _encoder = encoder,
        _storage = storage,
        _dao = dao,
        _staticImport = staticImport;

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
    throw UnimplementedError('M6 T6');
  }
}
