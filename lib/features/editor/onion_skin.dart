/// Neighbor-frame helpers for the animated editor onion skin.
library;

/// Opacity of the ghost previous / next frame (0–1).
const double kOnionSkinOpacity = 0.28;

int? onionPreviousIndex(List<int> playable, int current) {
  final index = playable.indexOf(current);
  if (index <= 0) return null;
  return playable[index - 1];
}

int? onionNextIndex(List<int> playable, int current) {
  final index = playable.indexOf(current);
  if (index < 0 || index >= playable.length - 1) return null;
  return playable[index + 1];
}
