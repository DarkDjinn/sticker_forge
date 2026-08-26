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

import 'dart:typed_data';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import 'webp_encoder.dart';

/// Raised when an import cannot produce a valid sticker.
class StickerImportException implements Exception {
  /// One of: 'unreadable_image' (bytes failed to decode),
  /// 'pack_full' (pack already has 30 stickers),
  /// 'pack_missing' (no pack with that identifier),
  /// plus pass-throughs of WebpEncodeException codes ('too_large', ...).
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
  })  : _encoder = encoder,
        _storage = storage,
        _dao = dao;

  /// Imports [imageBytes] into the pack as a new sticker appended at the end.
  ///
  /// - Decodes any format dart:ui supports; opaque sources sit on a transparent
  ///   canvas, so the result always carries alpha.
  /// - Output is exactly 512x512, <= 100 KB. This service is static-only;
  ///   animated imports are Milestone 6.
  /// - [emojis] defaults to a sensible tag; WhatsApp search needs at least one.
  /// - When [autoGenerateTrayIfMissing] and the pack has an empty trayImagePath,
  ///   also generates the 96x96 tray from the same image and persists it via
  ///   updatePackMetadata(trayImagePath:).
  ///
  /// Throws [StickerImportException] on any failure.
  Future<Sticker> importImageAsSticker({
    required String packIdentifier,
    required Uint8List imageBytes,
    List<String> emojis = const ['🙂'],
    bool autoGenerateTrayIfMissing = true,
  }) {
    throw UnimplementedError('T1');
  }

  /// Renders [imageBytes] into a 96x96 <= 50 KB WebP tray icon, saves it, and
  /// returns the saved file path. Does NOT touch the pack row — callers decide
  /// when to persist (tray override flow in the metadata screen).
  Future<String> generateTrayFromImage({
    required String packIdentifier,
    required Uint8List imageBytes,
  }) {
    throw UnimplementedError('T1');
  }
}
