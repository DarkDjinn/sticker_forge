/// Re-trims an existing animated sticker in place (extract → slice → encode).
/// Native encoder is unchanged: Dart slices frames before `encodeAnimated`.
library;

// Constructor exposes public named params mapped onto private fields.
// ignore_for_file: prefer_initializing_formals

import 'dart:math' as math;
import 'dart:typed_data';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import '../../domain/sticker_specs.dart';
import 'animated_frame_extractor.dart';
import 'animated_webp_encoder.dart';

/// Raised when a trim cannot produce a valid sticker. Codes:
/// - 'pack_missing'
/// - 'pack_not_animated'
/// - 'sticker_missing'
/// - 'trim_empty'      startMs >= endMs after clamp
/// - 'trim_too_short'  fewer than 2 frames survive
/// - pass-throughs of [AnimatedExtractException] / [AnimatedWebpEncodeException]
class AnimatedStickerTrimException implements Exception {
  final String code;

  /// User-facing, copy rules apply.
  final String message;

  const AnimatedStickerTrimException(this.code, this.message);

  @override
  String toString() => 'AnimatedStickerTrimException($code): $message';
}

/// Inclusive [startMs], exclusive [endMs], in the extracted timeline.
///
/// Frame i occupies `[t_i, t_i + d_i)` with `t_0 = 0`. Keep frames that
/// overlap `[startMs, endMs)`. Each kept duration is the overlap length;
/// drop a frame if that overlap is `< StickerSpecs.minAnimationFrameMs`.
/// Clamp both ends to `[0, source.totalDurationMs]` first.
///
/// `sourceFrameCount` is copied. `wasTrimmed` is true when the range is
/// not the full source or any frame was dropped.
ExtractedAnimation sliceExtractedAnimation(
  ExtractedAnimation source, {
  required int startMs,
  required int endMs,
}) {
  final totalMs = source.totalDurationMs;
  final clampedStart = _clampToTimeline(startMs, totalMs);
  final clampedEnd = _clampToTimeline(endMs, totalMs);
  if (clampedStart >= clampedEnd) {
    throw const AnimatedStickerTrimException(
      'trim_empty',
      'Pick a start before the end',
    );
  }

  final keptFrames = <Uint8List>[];
  final keptDurations = <int>[];
  var frameStart = 0;
  var droppedAny = false;

  for (var i = 0; i < source.durationsMs.length; i++) {
    final duration = source.durationsMs[i];
    final frameEnd = frameStart + duration;
    final overlapStart = math.max(frameStart, clampedStart);
    final overlapEnd = math.min(frameEnd, clampedEnd);
    final overlap = overlapEnd - overlapStart;
    if (overlap >= StickerSpecs.minAnimationFrameMs) {
      keptFrames.add(source.frames[i]);
      keptDurations.add(overlap);
    } else {
      droppedAny = true;
    }
    frameStart = frameEnd;
  }

  if (keptFrames.length < 2) {
    throw const AnimatedStickerTrimException(
      'trim_too_short',
      'That trim is too short — leave at least two frames',
    );
  }

  return ExtractedAnimation(
    frames: keptFrames,
    durationsMs: keptDurations,
    sourceFrameCount: source.sourceFrameCount,
    wasTrimmed:
        clampedStart > 0 || clampedEnd < totalMs || droppedAny,
  );
}

int _clampToTimeline(int ms, int totalMs) {
  if (ms < 0) return 0;
  if (ms > totalMs) return totalMs;
  return ms;
}

class AnimatedStickerTrimService {
  final AnimatedFrameExtractor _extractor;
  final AnimatedWebPEncoder _encoder;
  final FileStorageService _storage;
  final PackDao _dao;

  AnimatedStickerTrimService({
    required AnimatedFrameExtractor extractor,
    required AnimatedWebPEncoder encoder,
    required FileStorageService storage,
    required PackDao dao,
  })  : _extractor = extractor,
        _encoder = encoder,
        _storage = storage,
        _dao = dao;

  /// Re-encodes [stickerId] in place. Keeps emojis / a11y / sortOrder /
  /// projectJson. Does not regenerate the tray. Bumps imageDataVersion
  /// via [PackDao.upsertSticker].
  ///
  /// [startMs] inclusive, [endMs] exclusive; clamped to the extracted
  /// duration. Default range is the full animation.
  Future<Sticker> retrimAnimatedSticker({
    required String packIdentifier,
    required String stickerId,
    int startMs = 0,
    int? endMs,
  }) async {
    final pack = await _dao.getPack(packIdentifier);
    if (pack == null) {
      throw const AnimatedStickerTrimException(
        'pack_missing',
        "That pack isn't there anymore — go back and pick another pack",
      );
    }
    if (!pack.isAnimated) {
      throw const AnimatedStickerTrimException(
        'pack_not_animated',
        'This pack holds still stickers — animated ones need an animated pack',
      );
    }

    final stickerIndex = pack.stickers.indexWhere((s) => s.id == stickerId);
    if (stickerIndex < 0) {
      throw const AnimatedStickerTrimException(
        'sticker_missing',
        "That sticker isn't in this pack anymore",
      );
    }
    final sticker = pack.stickers[stickerIndex];

    final sourceBytes = await _storage.readBytes(sticker.filePath);

    final ExtractedAnimation extracted;
    try {
      extracted = await _extractor.extract(sourceBytes);
    } on AnimatedExtractException catch (e) {
      throw AnimatedStickerTrimException(e.code, e.message);
    }

    final resolvedEnd = endMs ?? extracted.totalDurationMs;
    final sliced = sliceExtractedAnimation(
      extracted,
      startMs: startMs,
      endMs: resolvedEnd,
    );

    final AnimatedWebpEncodeResult encoded;
    try {
      encoded = await _encoder.encode(
        sliced.frames,
        width: StickerSpecs.stickerSidePx,
        height: StickerSpecs.stickerSidePx,
        durationsMs: sliced.durationsMs,
        maxBytes: StickerSpecs.maxAnimatedStickerBytes,
      );
    } on AnimatedWebpEncodeException catch (e) {
      throw AnimatedStickerTrimException(e.code, e.message);
    }

    final filePath = await _storage.saveStickerBytes(
      packIdentifier,
      stickerId,
      encoded.bytes,
    );

    final updated = sticker.copyWith(filePath: filePath);
    await _dao.upsertSticker(packIdentifier, updated);
    return updated;
  }
}
