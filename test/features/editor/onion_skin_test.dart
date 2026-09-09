import 'package:flutter_test/flutter_test.dart';

import 'package:sticker_forge/features/editor/onion_skin.dart';

void main() {
  group('onionPreviousIndex', () {
    test('returns the prior playable frame', () {
      expect(onionPreviousIndex([0, 1, 2], 1), 0);
    });

    test('is null on the first playable frame', () {
      expect(onionPreviousIndex([0, 1, 2], 0), isNull);
    });
  });

  group('onionNextIndex', () {
    test('is null on the last playable frame', () {
      expect(onionNextIndex([0, 1, 2], 2), isNull);
    });

    test('returns the following playable frame', () {
      expect(onionNextIndex([0, 1, 2], 1), 2);
    });
  });
}
