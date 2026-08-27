// On-device smoke test for SegmentationService — requires a real Android
// device (ML Kit subject segmentation; the model downloads via Play Services
// on first use, so the first run needs network) or an iOS 17+ device.
//
// ML Kit is trained on photos, so a synthetic scene may legitimately yield
// no subject: null is an acceptable outcome here. What this test proves is
// the full pipeline — plugin linkage, model availability, RGBA->PNG temp
// file handoff, and mask decode — completes without throwing.

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sticker_forge/features/editor/segmentation_service.dart';

/// A soft-shaded "blob subject" on a light plain background — the closest a
/// deterministic synthetic image gets to a photographic subject.
Uint8List _syntheticSubjectRgba(int size) {
  final rgba = Uint8List(size * size * 4);
  final center = size / 2.0;
  final radius = size * 0.3;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final idx = (y * size + x) * 4;
      final dx = x - center;
      final dy = y - center;
      final dist = sqrt(dx * dx + dy * dy);
      if (dist <= radius) {
        // Shaded sphere-ish subject.
        final shade = (1.0 - dist / radius) * 0.6 + 0.4;
        rgba[idx] = (200 * shade).round();
        rgba[idx + 1] = (80 * shade).round();
        rgba[idx + 2] = (60 * shade).round();
      } else {
        // Plain light background.
        rgba[idx] = 235;
        rgba[idx + 1] = 235;
        rgba[idx + 2] = 230;
      }
      rgba[idx + 3] = 255;
    }
  }
  return rgba;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('SegmentationService on device', () {
    late SegmentationService service;

    setUp(() {
      service = SegmentationService();
    });

    test('reports availability', () async {
      final available = await service.isAvailable;
      // ignore: avoid_print
      print('segmentation available: $available');
      expect(available, isA<bool>());
    });

    test(
      'segmentSubject completes end to end',
      () async {
        if (!await service.isAvailable) {
          // ignore: avoid_print
          print('segmentation unavailable on this device — skipping');
          return;
        }
        const size = 512;
        final rgba = _syntheticSubjectRgba(size);

        final result = await service.segmentSubject(rgba, size, size);

        if (result == null) {
          // ignore: avoid_print
          print('no subject found in synthetic image (acceptable) — '
              'pipeline completed without error');
          return;
        }
        expect(result.width, size);
        expect(result.height, size);
        expect(result.mask.length, size * size);
        final subjectPixels = result.mask.where((v) => v > 127).length;
        // ignore: avoid_print
        print('mask returned: $subjectPixels/${size * size} subject pixels');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}
