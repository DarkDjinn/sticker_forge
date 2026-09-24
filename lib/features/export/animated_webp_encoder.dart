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
///   loop count 0 (infinite). The first ANMF must sit at (0,0) and cover
///   the VP8X canvas (WhatsApp first-frame rule). libwebp crops frame 0
///   to visible pixels unless [pinFirstAnimatedFrameToCanvas] runs first.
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

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/asset_inspector.dart';
import '../../domain/pack_validator.dart' show StickerAssetInfo, ImageFormat;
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

  /// Method name for the platform channel call (see library doc).
  static const String encodeMethod = 'encodeAnimated';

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
  }) : _channel = channel,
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
    _validateInput(
      frames,
      width: width,
      height: height,
      durationsMs: durationsMs,
      qualityLadder: qualityLadder,
    );

    // Pin frame 0 so libwebp cannot crop the first ANMF. Remaining frames
    // stay unmodified (same instances). Halving keeps index 0 first.
    final pinnedFrames = <Uint8List>[
      pinFirstAnimatedFrameToCanvas(frames.first, width: width, height: height),
      ...frames.skip(1),
    ];

    var currentFrames = pinnedFrames;
    var currentDurationsMs = durationsMs;

    for (var halvings = 0; halvings <= maxFpsHalvings; halvings++) {
      if (halvings > 0) {
        // Halving must leave at least 2 frames (ceil(n/2) >= 2 => n >= 3).
        if (currentFrames.length < 3) {
          break;
        }
        final halved = _halveFps(currentFrames, currentDurationsMs);
        currentFrames = halved.frames;
        currentDurationsMs = halved.durationsMs;
      }

      for (final quality in qualityLadder) {
        final bytes = await _encodeAtQuality(
          currentFrames,
          width: width,
          height: height,
          durationsMs: currentDurationsMs,
          quality: quality,
        );
        if (bytes.length <= maxBytes) {
          _verify(bytes, width: width, height: height);
          return AnimatedWebpEncodeResult(
            bytes: bytes,
            quality: quality,
            fpsHalvings: halvings,
            frameCount: currentFrames.length,
          );
        }
      }
    }

    throw AnimatedWebpEncodeException(
      'too_large',
      'Over ${maxBytes ~/ 1024} KB even at lowest quality — shorten the '
          'animation or reduce detail',
    );
  }

  void _validateInput(
    List<Uint8List> frames, {
    required int width,
    required int height,
    required List<int> durationsMs,
    required List<double> qualityLadder,
  }) {
    if (frames.isEmpty) {
      throw const AnimatedWebpEncodeException(
        'bad_input',
        'No frames to encode — provide at least one frame',
      );
    }
    if (durationsMs.length != frames.length) {
      throw const AnimatedWebpEncodeException(
        'bad_input',
        'Frame durations do not match the frame count — provide one '
            'duration per frame',
      );
    }
    if (width <= 0 || height <= 0) {
      throw const AnimatedWebpEncodeException(
        'bad_input',
        'Animation has invalid dimensions — width and height must be '
            'positive',
      );
    }
    final expectedFrameBytes = width * height * 4;
    for (final frame in frames) {
      if (frame.length != expectedFrameBytes) {
        throw const AnimatedWebpEncodeException(
          'bad_input',
          'A frame does not match the given dimensions — expected '
              'width * height * 4 bytes per frame',
        );
      }
    }
    var totalDurationMs = 0;
    for (final duration in durationsMs) {
      if (duration < StickerSpecs.minAnimationFrameMs) {
        throw AnimatedWebpEncodeException(
          'bad_input',
          'A frame is shorter than ${StickerSpecs.minAnimationFrameMs} ms — '
              'slow the animation down',
        );
      }
      totalDurationMs += duration;
    }
    if (totalDurationMs > StickerSpecs.maxAnimationTotalMs) {
      throw AnimatedWebpEncodeException(
        'bad_input',
        'Animation is longer than '
            '${StickerSpecs.maxAnimationTotalMs ~/ 1000} seconds — trim it',
      );
    }
    if (qualityLadder.isEmpty) {
      throw const AnimatedWebpEncodeException(
        'bad_input',
        'No quality levels to try — provide at least one quality',
      );
    }
  }

  /// Drops odd-indexed frames, folding each dropped frame's duration into
  /// its surviving predecessor (index 0, 2, 4, …).
  _HalvedFrames _halveFps(List<Uint8List> frames, List<int> durationsMs) {
    final survivingFrames = <Uint8List>[];
    final survivingDurations = <int>[];
    for (var i = 0; i < frames.length; i += 2) {
      survivingFrames.add(frames[i]);
      var duration = durationsMs[i];
      if (i + 1 < frames.length) {
        duration += durationsMs[i + 1];
      }
      survivingDurations.add(duration);
    }
    return _HalvedFrames(
      frames: survivingFrames,
      durationsMs: survivingDurations,
    );
  }

  Future<Uint8List> _encodeAtQuality(
    List<Uint8List> frames, {
    required int width,
    required int height,
    required List<int> durationsMs,
    required double quality,
  }) async {
    Uint8List? result;
    try {
      result = await _channel.invokeMethod<Uint8List>(encodeMethod, {
        'frames': frames,
        'width': width,
        'height': height,
        'durationsMs': durationsMs,
        'quality': quality,
      });
    } on PlatformException catch (e) {
      final code = e.code == 'bad_input' || e.code == 'bad_args'
          ? 'bad_input'
          : 'encode_failed';
      throw AnimatedWebpEncodeException(
        code,
        e.message ??
            'The encoder failed — try again or use a different animation',
      );
    }

    if (result == null) {
      throw const AnimatedWebpEncodeException(
        'encode_failed',
        'The encoder returned no data — try again or use a different '
            'animation',
      );
    }

    return result;
  }

  void _verify(Uint8List bytes, {required int width, required int height}) {
    final StickerAssetInfo info;
    try {
      info = _inspector.inspect(bytes);
    } on UnsupportedImageFormatException {
      throw const AnimatedWebpEncodeException(
        'verify_failed',
        'The encoded file is not a valid WebP — try again or use a '
            'different animation',
      );
    }

    if (info.format != ImageFormat.webp) {
      throw const AnimatedWebpEncodeException(
        'verify_failed',
        'The encoded file is not a valid WebP — try again or use a '
            'different animation',
      );
    }
    if (!info.isAnimated) {
      throw const AnimatedWebpEncodeException(
        'verify_failed',
        'The encoded file is not animated — try again or use a different '
            'animation',
      );
    }
    if (info.width != width || info.height != height) {
      throw AnimatedWebpEncodeException(
        'verify_failed',
        'The encoded file is ${info.width}x${info.height} but should be '
            '${width}x$height — try again',
      );
    }
    final animation = info.animation;
    if (animation == null || !animation.firstFrameCoversCanvas) {
      throw const AnimatedWebpEncodeException(
        'verify_failed',
        'The first frame must be the complete image — try again',
      );
    }
  }
}

/// Copies [frame] and sets opposite corners to `(0,0,0,1)` when those
/// pixels are fully transparent so libwebp cannot shrink the first ANMF.
/// Does not mutate [frame]. [frame] must be `width * height * 4` RGBA.
@visibleForTesting
Uint8List pinFirstAnimatedFrameToCanvas(
  Uint8List frame, {
  required int width,
  required int height,
}) {
  if (width <= 0 || height <= 0 || frame.length != width * height * 4) {
    throw ArgumentError(
      'frame must be width * height * 4 RGBA bytes with positive dimensions',
    );
  }

  final pinned = Uint8List.fromList(frame);

  void pinCorner(int offset) {
    if (pinned[offset + 3] == 0) {
      pinned[offset] = 0;
      pinned[offset + 1] = 0;
      pinned[offset + 2] = 0;
      pinned[offset + 3] = 1;
    }
  }

  pinCorner(0);
  pinCorner(((height - 1) * width + (width - 1)) * 4);
  return pinned;
}

class _HalvedFrames {
  final List<Uint8List> frames;
  final List<int> durationsMs;

  const _HalvedFrames({required this.frames, required this.durationsMs});
}
