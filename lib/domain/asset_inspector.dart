/// Pure-Dart header parsing for WebP and PNG files.
///
/// Reads container headers only (no full decode) to extract dimensions,
/// alpha capability, and the animation flag. Frame-level animated-WebP
/// parsing (ANMF durations) is Milestone 6, not here.
library;

import 'dart:typed_data';

import 'pack_validator.dart';

/// Thrown when bytes are not a parseable WebP or PNG file.
class UnsupportedImageFormatException implements Exception {
  final String message;
  const UnsupportedImageFormatException(this.message);

  @override
  String toString() => 'UnsupportedImageFormatException: $message';
}

class AssetInspector {
  const AssetInspector();

  /// Parses [bytes] and returns image facts.
  ///
  /// Supports:
  /// - WebP: RIFF container with VP8 (lossy), VP8L (lossless), or VP8X
  ///   (extended) chunks. hasAlpha from the VP8L alpha bit / VP8X alpha flag
  ///   (plain VP8 has no alpha). isAnimated from the VP8X animation flag.
  /// - PNG: IHDR width/height; hasAlpha from color type 4/6; never animated.
  ///
  /// Throws [UnsupportedImageFormatException] for anything else, including
  /// truncated headers.
  StickerAssetInfo inspect(Uint8List bytes) {
    throw UnimplementedError('T1');
  }
}
