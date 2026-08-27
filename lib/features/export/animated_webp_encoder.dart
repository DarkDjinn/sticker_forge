/// FROZEN INTERFACE — animated WebP encoding via the platform channel.
/// Implemented in M6 T3 (Dart) / T1 (Android) / T2 (iOS).
///
/// Channel contract (both platforms):
/// - channel:  'com.stickerforge/animated_webp_encoder'
/// - method:   'encodeAnimated'
/// - args:     {'frames': List of Uint8List (each width*height*4, RGBA order),
///              'width': int, 'height': int,
///              'durationsMs': List of int (one per frame),
///              'quality': double (0..100 lossy quality)}
/// - alpha:    STRAIGHT (unpremultiplied), same as the static encoder
///   contract in webp_encoder.dart. libwebp's WebPPictureImportRGBA takes
///   straight input on both platforms.
/// - returns:  Uint8List — a complete animated WebP (VP8X+ANIM+ANMF),
///   loop count 0 (infinite), every frame a full-canvas frame as produced
///   by WebPAnimEncoder (frame 1 is always a complete keyframe).
/// - errors:   PlatformException codes 'bad_input' (malformed args) and
///   'encode_failed' (libwebp failure; message carries the libwebp error).
///
/// Native sides encode at ONE quality per call; this Dart wrapper owns the
/// fit-under-maxBytes strategy:
/// 1. Walk [qualityLadder] (descending) until the result fits [maxBytes].
/// 2. If even the lowest quality overflows, halve the frame rate — drop
///    every second frame (odd indices) and add each dropped frame's
///    duration to its surviving predecessor — then re-walk the ladder.
/// 3. After [maxFpsHalvings] halvings still over budget: throw 'too_large'.
/// Every successful result is re-inspected with AssetInspector (WebP,
/// animated flag set, exact dimensions) before being returned.
library;

// Constructor exposes public named params mapped onto private fields.
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/services.dart';

import '../../domain/asset_inspector.dart';
import '../../domain/sticker_specs.dart';

/// Raised for any animated encode failure. Codes:
/// - 'bad_input':     malformed frames/durations/dimensions.
/// - 'encode_failed': libwebp reported an error.
/// - 'too_large':     over [maxBytes] after the full quality/fps strategy.
/// - 'verify_failed': encoder returned bytes that fail inspection.
class AnimatedWebpEncodeException implements Exception {
  final String code;

  /// User-facing, copy rules apply (sentence case, names the fix).
  final String message;

  const AnimatedWebpEncodeException(this.code, this.message);

  @override
  String toString() => 'AnimatedWebpEncodeException($code): $message';
}

/// A successful encode: the bytes plus what the strategy had to spend.
class AnimatedWebpEncodeResult {
  final Uint8List bytes;

  /// Quality that produced [bytes].
  final double quality;

  /// How many fps halvings were needed (0 = none).
  final int fpsHalvings;

  /// Frame count actually encoded (after any halvings).
  final int frameCount;

  const AnimatedWebpEncodeResult({
    required this.bytes,
    required this.quality,
    required this.fpsHalvings,
    required this.frameCount,
  });
}

class AnimatedWebPEncoder {
  static const String channelName = 'com.stickerforge/animated_webp_encoder';

  /// Default quality ladder, walked top-down. Animated stickers get a lower
  /// starting point than static ones — 500 KB across dozens of frames is
  /// tighter than 100 KB across one.
  static const List<double> defaultQualityLadder = [70, 50, 35, 20];

  /// Maximum fps halvings before giving up (see library doc, step 3).
  static const int maxFpsHalvings = 2;

  final MethodChannel _channel;
  final AssetInspector _inspector;

  AnimatedWebPEncoder({
    MethodChannel channel = const MethodChannel(channelName),
    AssetInspector inspector = const AssetInspector(),
  })  : _channel = channel,
        _inspector = inspector;

  /// Encodes [frames] (straight-alpha RGBA, [width] x [height] each) with
  /// per-frame [durationsMs] into an animated WebP no larger than
  /// [maxBytes], per the strategy in the library doc.
  ///
  /// Callers are expected to hand in spec-ready frames (512x512, durations
  /// >= 8 ms, total <= 10 s — AnimatedFrameExtractor's job); this method
  /// validates shape only (equal list lengths, non-empty, byte sizes).
  ///
  /// Throws [AnimatedWebpEncodeException]; never returns oversized bytes.
  Future<AnimatedWebpEncodeResult> encode(
    List<Uint8List> frames, {
    required int width,
    required int height,
    required List<int> durationsMs,
    int maxBytes = StickerSpecs.maxAnimatedStickerBytes,
    List<double> qualityLadder = defaultQualityLadder,
  }) async {
    throw UnimplementedError('M6 T3');
  }
}
