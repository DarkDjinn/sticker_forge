/// FROZEN INTERFACE — renders an EditorProject to a spec-compliant sticker
/// and persists it. Implemented in M5 T6.
library;

import 'package:flutter/services.dart';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import '../export/webp_encoder.dart';
import 'editor_project.dart';

/// Thrown on export failures; [message] is user-facing (copy rules apply).
class EditorExportException implements Exception {
  const EditorExportException(this.code, this.message);

  /// 'render_failed' | 'empty_sticker' | encoder codes passed through
  /// ('too_large', 'encode_failed', 'verify_failed', ...).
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

  // ignore: unused_field
  final WebPEncoder _encoder;
  // ignore: unused_field
  final FileStorageService _storage;
  // ignore: unused_field
  final PackDao _dao;

  /// Renders [project] at exactly 512x512 and saves it as [stickerId] in
  /// [packIdentifier], creating or replacing the sticker row (existing row:
  /// keep emojis/sortOrder/accessibilityText, replace filePath bytes and
  /// projectJson; new row: sortOrder = max+1, emojis empty).
  ///
  /// Render order (all in 512-space): transparent canvas → outline raster
  /// (dilated mask silhouette in outline color, when enabled and a mask
  /// exists) → cropped/transformed source with mask applied → text layers in
  /// list order. Throws [EditorExportException] 'empty_sticker' ("This
  /// sticker is empty — restore some of the image first") when the masked
  /// subject has no visible pixels and there are no text layers.
  ///
  /// Encoding: 100 KB cap, alpha required, tray untouched (only first import
  /// auto-generates trays). The DAO bump refreshes WhatsApp via the publisher
  /// automatically.
  Future<Sticker> renderAndSave({
    required String packIdentifier,
    required String stickerId,
    required EditorProject project,
  }) {
    throw UnimplementedError('T6');
  }

  /// Pure render step exposed for tests and previews: 512x512 RGBA bytes.
  Future<Uint8List> renderRgba(
    String packIdentifier,
    String stickerId,
    EditorProject project,
  ) {
    throw UnimplementedError('T6');
  }
}
