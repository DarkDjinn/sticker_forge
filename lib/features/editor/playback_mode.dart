/// Playback direction and speed helpers for animated editor projects.
///
/// JSON values: `playback_mode` is `forward` | `reverse` | `boomerang`;
/// `playback_speed` is one of [kAllowedPlaybackSpeeds]. Unknown / missing
/// values decode as forward @ 1.0. Schema version stays 1.
library;

import 'dart:math' as math;

import '../../domain/sticker_specs.dart';

/// Allowed persisted speeds. Snap any other value to the nearest entry.
const List<double> kAllowedPlaybackSpeeds = [0.5, 1.0, 1.5, 2.0];

enum PlaybackMode {
  forward,
  reverse,
  boomerang;

  static PlaybackMode fromJson(Object? value) {
    if (value == 'reverse') return PlaybackMode.reverse;
    if (value == 'boomerang') return PlaybackMode.boomerang;
    return PlaybackMode.forward;
  }

  String toJson() => name;
}

bool isDefaultPlayback(PlaybackMode mode, double speed) =>
    mode == PlaybackMode.forward && normalizePlaybackSpeed(speed) == 1.0;

/// Snaps to [kAllowedPlaybackSpeeds]. Non-finite or non-positive → 1.0.
double normalizePlaybackSpeed(double speed) {
  if (!speed.isFinite || speed <= 0) return 1.0;
  var best = 1.0;
  var bestDist = (speed - 1.0).abs();
  for (final allowed in kAllowedPlaybackSpeeds) {
    final dist = (speed - allowed).abs();
    if (dist < bestDist) {
      best = allowed;
      bestDist = dist;
    }
  }
  return best;
}

/// `durationMs / speed`, floored at [StickerSpecs.minAnimationFrameMs].
int scaleFrameDurationMs(int durationMs, double speed) {
  final normalized = normalizePlaybackSpeed(speed);
  if (normalized == 1.0) return durationMs;
  return math.max(
    StickerSpecs.minAnimationFrameMs,
    (durationMs / normalized).round(),
  );
}

List<int> scalePlaybackDurations(List<int> durationsMs, double speed) {
  return [
    for (final duration in durationsMs) scaleFrameDurationMs(duration, speed),
  ];
}

/// Scales all durations so the total is ≤ [StickerSpecs.maxAnimationTotalMs].
/// Each frame stays ≥ [StickerSpecs.minAnimationFrameMs]. If that still
/// overshoots (should not at 120 frames), drop trailing frames down to 2.
List<int> fitDurationsToMaxTotal(List<int> durationsMs) {
  if (durationsMs.length < 2) return List<int>.of(durationsMs);
  final maxTotal = StickerSpecs.maxAnimationTotalMs;
  final minFrame = StickerSpecs.minAnimationFrameMs;
  var next = List<int>.of(durationsMs);
  var total = next.fold<int>(0, (sum, d) => sum + d);
  if (total <= maxTotal) return next;

  final scale = maxTotal / total;
  next = [
    for (final duration in next)
      math.max(minFrame, (duration * scale).round()),
  ];
  total = next.fold<int>(0, (sum, d) => sum + d);
  while (total > maxTotal && next.length > 2) {
    total -= next.removeLast();
  }
  while (total > maxTotal && next.isNotEmpty) {
    final last = next.length - 1;
    final shave = math.min(next[last] - minFrame, total - maxTotal);
    if (shave <= 0) break;
    next[last] -= shave;
    total -= shave;
  }
  return next;
}

/// In-editor play order over [playable] source indices. Boomerang is
/// `[0,1,2,3,2,1]` (no duplicated last, no duplicated first at the end).
List<int> buildPlaybackSequence({
  required List<int> playable,
  required PlaybackMode mode,
}) {
  if (playable.length < 2) return List<int>.of(playable);
  switch (mode) {
    case PlaybackMode.forward:
      return List<int>.of(playable);
    case PlaybackMode.reverse:
      return playable.reversed.toList();
    case PlaybackMode.boomerang:
      return [
        ...playable,
        ...playable.sublist(1, playable.length - 1).reversed,
      ];
  }
}
