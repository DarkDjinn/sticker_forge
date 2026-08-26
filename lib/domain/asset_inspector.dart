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
    if (_matchesAt(bytes, _pngSignature, 0)) {
      return _inspectPng(bytes);
    }
    if (_matchesAt(bytes, _riffTag, 0) && _matchesAt(bytes, _webpTag, 8)) {
      return _inspectWebp(bytes);
    }
    throw const UnsupportedImageFormatException(
      'Not a WebP or PNG file: unrecognized signature',
    );
  }
}

// --- Signatures -------------------------------------------------------------

const List<int> _pngSignature = [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
];
const List<int> _riffTag = [0x52, 0x49, 0x46, 0x46]; // 'RIFF'
const List<int> _webpTag = [0x57, 0x45, 0x42, 0x50]; // 'WEBP'

/// PNG: 8-byte signature + 4-byte chunk length + 'IHDR' + 13-byte IHDR data.
/// Only the first 26 bytes are needed (width, height, color type).
const int _pngMinHeaderLength = 26;
const int _pngWidthOffset = 16;
const int _pngHeightOffset = 20;
const int _pngColorTypeOffset = 25;
const int _pngColorTypeGrayscaleAlpha = 4;
const int _pngColorTypeRgba = 6;

/// RIFF header ('RIFF' + size + 'WEBP') followed by a chunk header
/// (4-byte tag + 4-byte payload size).
const int _webpFirstChunkOffset = 12;
const int _webpChunkHeaderLength = 8;

const int _vp8xAlphaFlag = 0x10;
const int _vp8xAnimationFlag = 0x02;

// --- PNG --------------------------------------------------------------------

StickerAssetInfo _inspectPng(Uint8List bytes) {
  if (bytes.length < _pngMinHeaderLength) {
    throw const UnsupportedImageFormatException('PNG header is truncated');
  }
  final colorType = bytes[_pngColorTypeOffset];
  return StickerAssetInfo(
    width: _readUint32BigEndian(bytes, _pngWidthOffset),
    height: _readUint32BigEndian(bytes, _pngHeightOffset),
    sizeInBytes: bytes.length,
    hasAlpha:
        colorType == _pngColorTypeGrayscaleAlpha ||
        colorType == _pngColorTypeRgba,
    isAnimated: false,
    format: ImageFormat.png,
  );
}

// --- WebP -------------------------------------------------------------------

StickerAssetInfo _inspectWebp(Uint8List bytes) {
  if (bytes.length < _webpFirstChunkOffset + _webpChunkHeaderLength) {
    throw const UnsupportedImageFormatException('WebP header is truncated');
  }
  final tag = String.fromCharCodes(
    bytes,
    _webpFirstChunkOffset,
    _webpFirstChunkOffset + 4,
  );
  final payloadStart = _webpFirstChunkOffset + _webpChunkHeaderLength;
  switch (tag) {
    case 'VP8 ':
      return _inspectLossyWebp(bytes, payloadStart);
    case 'VP8L':
      return _inspectLosslessWebp(bytes, payloadStart);
    case 'VP8X':
      return _inspectExtendedWebp(bytes, payloadStart);
    default:
      throw UnsupportedImageFormatException(
        'Unsupported WebP chunk "$tag": expected VP8 , VP8L, or VP8X',
      );
  }
}

/// Lossy VP8 keyframe header: 3-byte frame tag, 3-byte sync code, then
/// 14-bit width and height (the top 2 bits of each are the scale factor).
StickerAssetInfo _inspectLossyWebp(Uint8List bytes, int payloadStart) {
  _requirePayload(bytes, payloadStart, 10, 'VP8');
  final hasSyncCode =
      bytes[payloadStart + 3] == 0x9D &&
      bytes[payloadStart + 4] == 0x01 &&
      bytes[payloadStart + 5] == 0x2A;
  if (!hasSyncCode) {
    throw const UnsupportedImageFormatException(
      'VP8 chunk is missing its keyframe sync code',
    );
  }
  return StickerAssetInfo(
    width: _readUint16LittleEndian(bytes, payloadStart + 6) & 0x3FFF,
    height: _readUint16LittleEndian(bytes, payloadStart + 8) & 0x3FFF,
    sizeInBytes: bytes.length,
    hasAlpha: false,
    isAnimated: false,
    format: ImageFormat.webp,
  );
}

/// Lossless VP8L header: 1 signature byte, then an LSB-first bitstream of
/// 14-bit width-1, 14-bit height-1, 1 alpha-hint bit, 3 version bits.
StickerAssetInfo _inspectLosslessWebp(Uint8List bytes, int payloadStart) {
  _requirePayload(bytes, payloadStart, 5, 'VP8L');
  if (bytes[payloadStart] != 0x2F) {
    throw const UnsupportedImageFormatException(
      'VP8L chunk is missing its signature byte',
    );
  }
  final b1 = bytes[payloadStart + 1];
  final b2 = bytes[payloadStart + 2];
  final b3 = bytes[payloadStart + 3];
  final b4 = bytes[payloadStart + 4];
  return StickerAssetInfo(
    width: 1 + (b1 | ((b2 & 0x3F) << 8)),
    height: 1 + ((b2 >> 6) | (b3 << 2) | ((b4 & 0x0F) << 10)),
    sizeInBytes: bytes.length,
    hasAlpha: ((b4 >> 4) & 1) == 1,
    isAnimated: false,
    format: ImageFormat.webp,
  );
}

/// Extended VP8X header: 1 flags byte, 3 reserved bytes, then 24-bit
/// canvas width-1 and height-1.
StickerAssetInfo _inspectExtendedWebp(Uint8List bytes, int payloadStart) {
  _requirePayload(bytes, payloadStart, 10, 'VP8X');
  final flags = bytes[payloadStart];
  return StickerAssetInfo(
    width: 1 + _readUint24LittleEndian(bytes, payloadStart + 4),
    height: 1 + _readUint24LittleEndian(bytes, payloadStart + 7),
    sizeInBytes: bytes.length,
    hasAlpha: (flags & _vp8xAlphaFlag) != 0,
    isAnimated: (flags & _vp8xAnimationFlag) != 0,
    format: ImageFormat.webp,
  );
}

// --- Byte readers -----------------------------------------------------------

void _requirePayload(
  Uint8List bytes,
  int payloadStart,
  int requiredLength,
  String chunkName,
) {
  if (bytes.length < payloadStart + requiredLength) {
    throw UnsupportedImageFormatException('$chunkName chunk is truncated');
  }
}

bool _matchesAt(Uint8List bytes, List<int> pattern, int offset) {
  if (bytes.length < offset + pattern.length) return false;
  for (var i = 0; i < pattern.length; i++) {
    if (bytes[offset + i] != pattern[i]) return false;
  }
  return true;
}

int _readUint16LittleEndian(Uint8List bytes, int offset) =>
    bytes[offset] | (bytes[offset + 1] << 8);

int _readUint24LittleEndian(Uint8List bytes, int offset) =>
    bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16);

int _readUint32BigEndian(Uint8List bytes, int offset) =>
    (bytes[offset] << 24) |
    (bytes[offset + 1] << 16) |
    (bytes[offset + 2] << 8) |
    bytes[offset + 3];
