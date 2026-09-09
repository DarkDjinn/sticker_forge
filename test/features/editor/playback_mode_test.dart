import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/features/editor/playback_mode.dart';

void main() {
  group('normalizePlaybackSpeed', () {
    test('snaps 1.2 to 1.0 and 1.4 to 1.5', () {
      expect(normalizePlaybackSpeed(1.2), 1.0);
      expect(normalizePlaybackSpeed(1.4), 1.5);
    });

    test('maps non-positive and NaN to 1.0', () {
      expect(normalizePlaybackSpeed(0), 1.0);
      expect(normalizePlaybackSpeed(double.nan), 1.0);
    });
  });

  group('buildPlaybackSequence', () {
    const playable = [0, 1, 2, 3];

    test('reverse reverses playable indices', () {
      expect(
        buildPlaybackSequence(playable: playable, mode: PlaybackMode.reverse),
        [3, 2, 1, 0],
      );
    });

    test('boomerang is forward then back without duplicating ends', () {
      expect(
        buildPlaybackSequence(playable: playable, mode: PlaybackMode.boomerang),
        [0, 1, 2, 3, 2, 1],
      );
    });
  });

  group('scaleFrameDurationMs', () {
    test('halves duration at 2x speed', () {
      expect(scaleFrameDurationMs(100, 2.0), 50);
    });

    test('floors at minAnimationFrameMs', () {
      expect(scaleFrameDurationMs(10, 2.0), 8);
    });
  });
}
