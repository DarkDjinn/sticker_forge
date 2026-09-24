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
/// - alpha:    STRAIGHT (unpremultiplied) — what WebP itself stores. Dart
///   callers must read pixels back with ImageByteFormat.rawStraightRgba;
///   the Android channel un-premultiplies nothing (it marks its bitmap
///   non-premultiplied), and iOS WebPEncodeRGBA takes straight input as-is.
/// - args:     {'rgba': Uint8List(w*h*4, RGBA order), 'width': int,
///              'height': int, 'quality': int 0-100}
/// - returns:  Uint8List (encoded WebP bytes)
/// - errors:   PlatformException code 'bad_args' | 'encode_failed'
library;

import 'package:flutter/services.dart';

import '../../domain/asset_inspector.dart';
import '../../domain/pack_validator.dart' show StickerAssetInfo, ImageFormat;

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
  }) async {
    _validateInput(
      rgba,
      width: width,
      height: height,
      qualityLadder: qualityLadder,
    );

    for (final quality in qualityLadder) {
      final bytes = await _encodeAtQuality(
        rgba,
        width: width,
        height: height,
        quality: quality,
      );
      if (bytes.length <= maxBytes) {
        _verify(
          bytes,
          width: width,
          height: height,
          maxBytes: maxBytes,
          requireAlpha: requireAlpha,
        );
        return EncodedWebp(bytes: bytes, quality: quality);
      }
    }

    throw WebpEncodeException(
      'too_large',
      'Over ${maxBytes ~/ 1024} KB even at lowest quality — simplify the '
          'image or reduce detail',
    );
  }

  void _validateInput(
    Uint8List rgba, {
    required int width,
    required int height,
    required List<int> qualityLadder,
  }) {
    if (width <= 0 || height <= 0) {
      throw const WebpEncodeException(
        'bad_input',
        'Image has invalid dimensions — width and height must be positive',
      );
    }
    if (rgba.length != width * height * 4) {
      throw const WebpEncodeException(
        'bad_input',
        'Pixel data does not match the given dimensions — expected '
            'width * height * 4 bytes',
      );
    }
    if (qualityLadder.isEmpty) {
      throw const WebpEncodeException(
        'bad_input',
        'No quality levels to try — provide at least one quality',
      );
    }
  }

  Future<Uint8List> _encodeAtQuality(
    Uint8List rgba, {
    required int width,
    required int height,
    required int quality,
  }) async {
    Object? result;
    try {
      result = await _channel.invokeMethod<Object?>(encodeMethod, {
        'rgba': rgba,
        'width': width,
        'height': height,
        'quality': quality,
      });
    } on PlatformException catch (e) {
      if (e.code == 'bad_args') {
        throw WebpEncodeException(
          'bad_input',
          e.message ??
              'The encoder rejected the image data — try a different image',
        );
      }
      throw WebpEncodeException(
        'encode_failed',
        e.message ?? 'The encoder failed — try again or use a different image',
      );
    }

    if (result == null) {
      throw const WebpEncodeException(
        'encode_failed',
        'The encoder returned no data — try again or use a different image',
      );
    }

    return result is Uint8List
        ? result
        : Uint8List.fromList(result as List<int>);
  }

  void _verify(
    Uint8List bytes, {
    required int width,
    required int height,
    required int maxBytes,
    required bool requireAlpha,
  }) {
    final StickerAssetInfo info;
    try {
      info = _inspector.inspect(bytes);
    } on UnsupportedImageFormatException {
      throw const WebpEncodeException(
        'verify_failed',
        'The encoded file is not a valid WebP — try again or use a '
            'different image',
      );
    }

    if (info.format != ImageFormat.webp) {
      throw const WebpEncodeException(
        'verify_failed',
        'The encoded file is not a valid WebP — try again or use a '
            'different image',
      );
    }
    if (info.width != width || info.height != height) {
      throw WebpEncodeException(
        'verify_failed',
        'The encoded file is ${info.width}x${info.height} but should be '
            '${width}x$height — try again',
      );
    }
    if (info.sizeInBytes > maxBytes) {
      throw const WebpEncodeException(
        'verify_failed',
        'The encoded file is larger than the size limit — simplify the '
            'image or reduce detail',
      );
    }
    if (info.isAnimated) {
      throw const WebpEncodeException(
        'verify_failed',
        'The encoded file is animated but a static image was expected',
      );
    }
    if (requireAlpha && !info.hasAlpha) {
      throw const WebpEncodeException(
        'verify_failed',
        'The encoded file lost its transparency — try again or use a '
            'different image',
      );
    }
  }
}
