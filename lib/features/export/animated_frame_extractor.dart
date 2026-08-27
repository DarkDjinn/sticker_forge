/// FROZEN INTERFACE — turns a picked animated image (GIF or animated WebP;
/// anything multi-frame that dart:ui decodes) into spec-ready sticker
/// frames. Implemented in M6 T5.
///
/// Pipeline per frame: decode via ui.instantiateImageCodec → draw centered
/// contain-fit onto a transparent 512x512 canvas (never cropped or
/// stretched, same geometry as StickerImportService) → read back STRAIGHT
/// RGBA (rawStraightRgba — the encoder channel contract).
///
/// Duration normalization (frozen — do not improvise):
/// 1. Raw frame durations <= 10 ms are treated as 100 ms (the web-browser
///    GIF convention; zero-duration GIFs are common and would otherwise
///    become a hyperspeed flicker). Anything else is kept as-is.
/// 2. Frames are kept in order while their START time is < 10 s
///    (StickerSpecs.maxAnimationTotalMs). The last kept frame's duration is
///    clamped so the total is exactly <= 10 s; if that clamp would push it
///    under 8 ms (StickerSpecs.minAnimationFrameMs), the frame is dropped
///    instead.
/// 3. If more than [maxFrames] frames survive, drop frames evenly (keep
///    every ceil(n/maxFrames)-th frame, adding each dropped frame's
///    duration to its surviving predecessor) so playback speed is
///    preserved.
/// Result invariant: every duration >= 8 ms, total <= 10 s, 2..maxFrames
/// frames.
library;

import 'dart:typed_data';

import '../../domain/sticker_specs.dart';

/// Raised when extraction cannot produce sticker frames. Codes:
/// - 'unreadable_image': bytes failed to decode.
/// - 'not_animated':     the source has a single frame — callers route
///   static sources to StickerImportService instead.
class AnimatedExtractException implements Exception {
  final String code;

  /// User-facing, copy rules apply.
  final String message;

  const AnimatedExtractException(this.code, this.message);

  @override
  String toString() => 'AnimatedExtractException($code): $message';
}

/// Spec-ready frames: 512x512 straight-alpha RGBA each, normalized
/// durations (see library doc).
class ExtractedAnimation {
  final List<Uint8List> frames;
  final List<int> durationsMs;

  /// Frame count of the source before truncation/thinning.
  final int sourceFrameCount;

  /// True when rule 2 or 3 dropped frames (UI mentions the trim).
  final bool wasTrimmed;

  const ExtractedAnimation({
    required this.frames,
    required this.durationsMs,
    required this.sourceFrameCount,
    required this.wasTrimmed,
  });

  int get totalDurationMs => durationsMs.fold(0, (sum, d) => sum + d);
}

class AnimatedFrameExtractor {
  /// Hard frame budget after truncation (rule 3). 120 frames at the typical
  /// 80-100 ms GIF cadence covers the full 10 s; denser sources get thinned
  /// rather than blowing up memory (120 frames * 512*512*4 = ~126 MB peak
  /// is already the ceiling of acceptable).
  static const int defaultMaxFrames = 120;

  const AnimatedFrameExtractor();

  /// Extracts spec-ready frames from [bytes] per the library doc.
  ///
  /// [side] is the output canvas size (512 for stickers).
  /// Throws [AnimatedExtractException] on failure.
  Future<ExtractedAnimation> extract(
    Uint8List bytes, {
    int side = StickerSpecs.stickerSidePx,
    int maxFrames = defaultMaxFrames,
  }) async {
    throw UnimplementedError('M6 T5');
  }
}
