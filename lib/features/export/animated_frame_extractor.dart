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
/// If fewer than 2 frames survive rule 2, the animation is effectively
/// static within the cap: extraction throws 'not_animated' ("Only one
/// frame fits in the 10-second limit — import it as a regular sticker").
/// Result invariant: every duration >= 8 ms, total <= 10 s, 2..maxFrames
/// frames.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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

  /// True when rule 2 or 3 dropped frames OR rule 2 shortened the total
  /// (clamp without a drop) — anything the UI should mention as a trim.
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
    try {
      return await _extract(bytes, side: side, maxFrames: maxFrames);
    } on AnimatedExtractException {
      rethrow;
    } catch (_) {
      throw const AnimatedExtractException(
        'unreadable_image',
        "Couldn't read that image — try a different photo",
      );
    }
  }

  /// Runs the real two-pass pipeline: pass 1 decodes every source frame just
  /// far enough to read its duration (rule 1 + rule 2, no rendering), pass 2
  /// re-decodes only up to the rule-2 survivor count and renders exactly the
  /// frames rule 3 keeps. This way the frames rule 3 thins out are decoded
  /// (getNextFrame is sequential — there's no skipping ahead) but never
  /// rendered to a 1 MB RGBA buffer, keeping peak memory near maxFrames
  /// buffers instead of the full source length.
  Future<ExtractedAnimation> _extract(
    Uint8List bytes, {
    required int side,
    required int maxFrames,
  }) async {
    final scanCodec = await ui.instantiateImageCodec(bytes);
    final sourceFrameCount = scanCodec.frameCount;
    if (sourceFrameCount < 2) {
      scanCodec.dispose();
      throw const AnimatedExtractException(
        'not_animated',
        "That image isn't animated — import it as a regular sticker",
      );
    }

    final _DurationScan scan;
    try {
      scan = await _scanNormalizedDurations(scanCodec, sourceFrameCount);
    } finally {
      scanCodec.dispose();
    }

    if (scan.durationsMs.length < 2) {
      throw const AnimatedExtractException(
        'not_animated',
        'Only one frame fits in the 10-second limit — import it as a regular sticker',
      );
    }

    final plan = _planRuleThree(scan.durationsMs, maxFrames);

    final renderCodec = await ui.instantiateImageCodec(bytes);
    final List<Uint8List> frames;
    try {
      frames = await _renderPlannedFrames(
        renderCodec,
        side: side,
        survivorCount: scan.durationsMs.length,
        keepIndices: plan.keepIndices,
      );
    } finally {
      renderCodec.dispose();
    }

    return ExtractedAnimation(
      frames: frames,
      durationsMs: plan.durationsMs,
      sourceFrameCount: sourceFrameCount,
      wasTrimmed: scan.trimmed || plan.trimmed,
    );
  }

  // --- Pass 1: rules 1 + 2 (normalize, then cap at the 10 s total) ----------

  /// Walks every source frame in order, disposing each decoded image right
  /// away — only the duration is needed here. Returns the rule-1-normalized
  /// durations of the frames rule 2 keeps (in source order); stops as soon as
  /// a frame's start time reaches the 10 s cap, since no later frame could
  /// start any earlier.
  Future<_DurationScan> _scanNormalizedDurations(
    ui.Codec codec,
    int frameCount,
  ) async {
    final durationsMs = <int>[];
    var runningTotalMs = 0;
    var trimmed = false;

    for (var i = 0; i < frameCount; i++) {
      final frameInfo = await codec.getNextFrame();
      frameInfo.image.dispose();

      final rawMs = frameInfo.duration.inMilliseconds;
      final normalizedMs = rawMs <= 10 ? 100 : rawMs;

      final startMs = runningTotalMs;
      final endMs = startMs + normalizedMs;
      if (endMs <= StickerSpecs.maxAnimationTotalMs) {
        durationsMs.add(normalizedMs);
        runningTotalMs = endMs;
        continue;
      }

      trimmed = true;
      final clampedMs = StickerSpecs.maxAnimationTotalMs - startMs;
      if (clampedMs >= StickerSpecs.minAnimationFrameMs) {
        durationsMs.add(clampedMs);
      }
      break;
    }

    return _DurationScan(durationsMs: durationsMs, trimmed: trimmed);
  }

  // --- Rule 3: thin an oversized survivor list evenly -----------------------

  /// Decides, from the rule-2 survivor durations alone (no images involved),
  /// which survivor indices rule 3 keeps and what their merged durations are.
  _FrameThinPlan _planRuleThree(List<int> rule2DurationsMs, int maxFrames) {
    final n = rule2DurationsMs.length;
    if (n <= maxFrames) {
      return _FrameThinPlan(
        keepIndices: List.generate(n, (i) => i),
        durationsMs: List.of(rule2DurationsMs),
        trimmed: false,
      );
    }

    final k = (n / maxFrames).ceil();
    final keepIndices = <int>[];
    final durationsMs = <int>[];
    for (var i = 0; i < n; i++) {
      if (i % k == 0) {
        keepIndices.add(i);
        durationsMs.add(rule2DurationsMs[i]);
      } else {
        durationsMs[durationsMs.length - 1] += rule2DurationsMs[i];
      }
    }
    return _FrameThinPlan(
      keepIndices: keepIndices,
      durationsMs: durationsMs,
      trimmed: true,
    );
  }

  // --- Pass 2: render only the frames the plan keeps ------------------------

  /// Re-walks the source from the start, rendering only the survivor indices
  /// in [keepIndices]; every other frame up to [survivorCount] is still
  /// decoded (sequential codec) but disposed without the expensive
  /// draw-and-readback step. Never advances past [survivorCount] — later
  /// source frames were already excluded by rule 2.
  Future<List<Uint8List>> _renderPlannedFrames(
    ui.Codec codec, {
    required int side,
    required int survivorCount,
    required List<int> keepIndices,
  }) async {
    final keepSet = keepIndices.toSet();
    final frames = <Uint8List>[];
    for (var i = 0; i < survivorCount; i++) {
      final frameInfo = await codec.getNextFrame();
      if (!keepSet.contains(i)) {
        frameInfo.image.dispose();
        continue;
      }
      try {
        frames.add(await _renderContainFitRgba(frameInfo.image, side));
      } finally {
        frameInfo.image.dispose();
      }
    }
    return frames;
  }

  // --- Render: same contain-fit geometry as StickerImportService ------------
  // Duplicated privately per the M6 T5 brief rather than sharing code with
  // sticker_import_service.dart.

  /// Draws [source] centered on a transparent [side] x [side] canvas, scaled
  /// to fit entirely inside it, and returns the tightly packed straight-alpha
  /// RGBA pixels.
  Future<Uint8List> _renderContainFitRgba(ui.Image source, int side) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      source,
      ui.Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      _containRect(
        sourceWidth: source.width,
        sourceHeight: source.height,
        side: side,
      ),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final picture = recorder.endRecording();
    ui.Image? rendered;
    try {
      rendered = await picture.toImage(side, side);
      final pixels = await rendered.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (pixels == null) {
        throw const AnimatedExtractException(
          'unreadable_image',
          "Couldn't read that image — try a different photo",
        );
      }
      return pixels.buffer.asUint8List(
        pixels.offsetInBytes,
        pixels.lengthInBytes,
      );
    } finally {
      rendered?.dispose();
      picture.dispose();
    }
  }

  ui.Rect _containRect({
    required int sourceWidth,
    required int sourceHeight,
    required int side,
  }) {
    final scale = math.min(side / sourceWidth, side / sourceHeight);
    final width = sourceWidth * scale;
    final height = sourceHeight * scale;
    return ui.Rect.fromLTWH(
      (side - width) / 2,
      (side - height) / 2,
      width,
      height,
    );
  }
}

/// Rule-2 output: the normalized, cap-truncated survivor durations plus
/// whether anything was dropped or clamped.
class _DurationScan {
  final List<int> durationsMs;
  final bool trimmed;

  const _DurationScan({required this.durationsMs, required this.trimmed});
}

/// Rule-3 output: which rule-2-survivor indices to render and their merged
/// durations (same order/length as [keepIndices]).
class _FrameThinPlan {
  final List<int> keepIndices;
  final List<int> durationsMs;
  final bool trimmed;

  const _FrameThinPlan({
    required this.keepIndices,
    required this.durationsMs,
    required this.trimmed,
  });
}
