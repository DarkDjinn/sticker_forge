/// WebP encoding via platform channel.
///
/// The native side (Android: Bitmap.compress; iOS: libwebp) exposes exactly one
/// primitive — encode RGBA pixels at a single quality. The quality ladder,
/// size-cap check, and post-encode verification live here in Dart so the logic
/// exists once and is unit-testable with a mocked channel.
///
/// Channel contract (must match WebPEncoderChannel.kt / WebPEncoderChannel.swift):
/// - channel:  com.stickerforge/webp_encoder
/// - method:   encodeRgbaToWebp
/// - args:     {'rgba': Uint8List(w*h*4, RGBA order), 'width': int,
///              'height': int, 'quality': int 0-100}
/// - returns:  Uint8List (encoded WebP bytes)
/// - errors:   PlatformException code 'bad_args' | 'encode_failed'
library;

import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../../domain/asset_inspector.dart';

/// Raised when encoding cannot produce a spec-compliant file.
class WebpEncodeException implements Exception {
  /// One of: 'bad_input', 'too_large', 'verify_failed', 'encode_failed'.
  final String code;

  /// User-facing, copy rules apply (sentence case, names the fix, no jargon).
  final String message;

  const WebpEncodeException(this.code, this.message);

  @override
  String toString() => 'WebpEncodeException($code): $message';
}

/// A successful encode: the bytes and the quality that produced them.
class EncodedWebp {
  final Uint8List bytes;
  final int quality;

  const EncodedWebp({required this.bytes, required this.quality});
}

class WebPEncoder {
  static const String channelName = 'com.stickerforge/webp_encoder';
  static const String encodeMethod = 'encodeRgbaToWebp';

  /// Spec §8: loop quality downward until under the size cap.
  static const List<int> defaultQualityLadder = [95, 80, 65, 50];

  final MethodChannel _channel;
  final AssetInspector _inspector;

  /// [channel] and [inspector] are injectable for tests.
  WebPEncoder({MethodChannel? channel, AssetInspector? inspector})
      : _channel = channel ?? const MethodChannel(channelName),
        _inspector = inspector ?? const AssetInspector();

  /// Encodes [rgba] (tightly packed RGBA, length == width*height*4) to a WebP
  /// no larger than [maxBytes], walking down [qualityLadder] until it fits.
  ///
  /// After encoding, always verifies via AssetInspector (spec §8): the output
  /// parses as WebP, dimensions equal [width] x [height], byte size is within
  /// [maxBytes], and — when [requireAlpha] — the alpha flag is present.
  ///
  /// Throws [WebpEncodeException]:
  /// - 'bad_input'     — rgba length mismatch, non-positive dimensions, or an
  ///                     empty quality ladder.
  /// - 'too_large'     — even the lowest ladder quality exceeds [maxBytes].
  /// - 'verify_failed' — encoder returned bytes that fail a §3 check.
  /// - 'encode_failed' — the platform side reported an error.
  Future<EncodedWebp> encode(
    Uint8List rgba, {
    required int width,
    required int height,
    required int maxBytes,
    bool requireAlpha = true,
    List<int> qualityLadder = defaultQualityLadder,
  }) {
    throw UnimplementedError('T1');
  }
}
