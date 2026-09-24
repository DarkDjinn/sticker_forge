/// Turns a picked video file into spec-ready sticker frames.
///
/// Native (Android MediaMetadataRetriever / iOS AVAssetImageGenerator)
/// samples JPEG frames; this Dart wrapper contain-fits each onto a
/// transparent 512×512 canvas as straight RGBA — same geometry as
/// [AnimatedFrameExtractor], duplicated here so that class stays frozen.
///
/// Channel `com.stickerforge/video_frames`, method `extractFrames`.
/// Args: `path` String, `maxDurationMs` int, `intervalMs` int,
/// `maxFrames` int. Success map:
///   `frames` list of JPEG/PNG byte arrays,
///   `durationsMs` list of ints (hint; Dart re-normalizes to [intervalMs]),
///   `sourceFrameCount` int,
///   `wasTrimmed` bool.
/// Errors: `unreadable_video`, `not_animated`, `unsupported`.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../../domain/sticker_specs.dart';
import 'animated_frame_extractor.dart';

class VideoExtractException implements Exception {
  final String code;
  final String message;

  const VideoExtractException(this.code, this.message);

  @override
  String toString() => 'VideoExtractException($code): $message';
}

/// RGBA frames plus the first native still, for tray generation.
class VideoExtractResult {
  const VideoExtractResult({
    required this.animation,
    required this.traySourceBytes,
  });

  final ExtractedAnimation animation;
  final Uint8List traySourceBytes;
}

class VideoFrameExtractor {
  static const channelName = 'com.stickerforge/video_frames';
  static const methodExtract = 'extractFrames';
  static const defaultIntervalMs = 100;

  VideoFrameExtractor({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  final MethodChannel _channel;

  /// Samples [path] at [intervalMs] up to [maxDurationMs] / [maxFrames].
  /// Throws [VideoExtractException].
  Future<VideoExtractResult> extractFromPath(
    String path, {
    int side = StickerSpecs.stickerSidePx,
    int maxDurationMs = StickerSpecs.maxAnimationTotalMs,
    int intervalMs = defaultIntervalMs,
    int maxFrames = AnimatedFrameExtractor.defaultMaxFrames,
  }) async {
    if (path.isEmpty) {
      throw const VideoExtractException(
        'unreadable_video',
        "Couldn't read that video — try a different clip",
      );
    }

    final Object? raw;
    try {
      raw = await _channel.invokeMethod<Object>(methodExtract, {
        'path': path,
        'maxDurationMs': maxDurationMs,
        'intervalMs': intervalMs,
        'maxFrames': maxFrames,
      });
    } on MissingPluginException {
      throw const VideoExtractException(
        'unsupported',
        "Video stickers aren't available on this device",
      );
    } on PlatformException catch (error) {
      throw VideoExtractException(
        error.code,
        error.message ?? "Couldn't read that video — try a different clip",
      );
    }

    if (raw is! Map) {
      throw const VideoExtractException(
        'unreadable_video',
        "Couldn't read that video — try a different clip",
      );
    }
    final map = Map<Object?, Object?>.from(raw);
    final rawFrames = map['frames'];
    if (rawFrames is! List || rawFrames.length < 2) {
      throw const VideoExtractException(
        'not_animated',
        'That clip is too short — pick a video at least a fraction of a second long',
      );
    }

    final sourceCount = map['sourceFrameCount'];
    final sourceFrameCount = sourceCount is num
        ? sourceCount.toInt()
        : rawFrames.length;
    final wasTrimmed = map['wasTrimmed'] == true;

    final rgba = <Uint8List>[];
    Uint8List? traySource;
    try {
      for (final entry in rawFrames) {
        if (entry is! Uint8List) {
          throw const VideoExtractException(
            'unreadable_video',
            "Couldn't read that video — try a different clip",
          );
        }
        traySource ??= Uint8List.fromList(entry);
        rgba.add(await _containFitRgba(entry, side));
      }
    } on VideoExtractException {
      rethrow;
    } catch (_) {
      throw const VideoExtractException(
        'unreadable_video',
        "Couldn't read that video — try a different clip",
      );
    }

    final duration = math.max(intervalMs, StickerSpecs.minAnimationFrameMs);
    var durations = List<int>.filled(rgba.length, duration);
    var trimmed = wasTrimmed;
    var total = durations.fold<int>(0, (sum, d) => sum + d);
    if (total > StickerSpecs.maxAnimationTotalMs) {
      trimmed = true;
      final keep = <int>[];
      var running = 0;
      for (final frameDuration in durations) {
        if (running + frameDuration > StickerSpecs.maxAnimationTotalMs) break;
        keep.add(frameDuration);
        running += frameDuration;
      }
      if (keep.length < 2) {
        throw const VideoExtractException(
          'not_animated',
          'That clip is too short — pick a video at least a fraction of a second long',
        );
      }
      durations = keep;
      rgba.removeRange(durations.length, rgba.length);
    }

    return VideoExtractResult(
      animation: ExtractedAnimation(
        frames: rgba,
        durationsMs: durations,
        sourceFrameCount: sourceFrameCount,
        wasTrimmed: trimmed || sourceFrameCount > rgba.length,
      ),
      traySourceBytes: traySource!,
    );
  }

  Future<Uint8List> _containFitRgba(Uint8List encoded, int side) async {
    final codec = await ui.instantiateImageCodec(encoded);
    try {
      final frame = await codec.getNextFrame();
      final source = frame.image;
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawImageRect(
        source,
        ui.Rect.fromLTWH(
          0,
          0,
          source.width.toDouble(),
          source.height.toDouble(),
        ),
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
          throw const VideoExtractException(
            'unreadable_video',
            "Couldn't read that video — try a different clip",
          );
        }
        return pixels.buffer.asUint8List(
          pixels.offsetInBytes,
          pixels.lengthInBytes,
        );
      } finally {
        source.dispose();
        rendered?.dispose();
        picture.dispose();
      }
    } finally {
      codec.dispose();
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
