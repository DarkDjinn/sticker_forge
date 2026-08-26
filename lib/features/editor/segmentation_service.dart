/// FROZEN INTERFACE — on-device subject segmentation. Implemented in M5 T3.
///
/// Android: google_mlkit_subject_segmentation plugin (dependency already in
/// pubspec; the ML model downloads via Play Services on first use).
/// iOS: MethodChannel 'com.stickerforge/segmentation', method
/// 'segmentSubject' {pngBytes: Uint8List} -> Uint8List? maskPng (Vision,
/// iOS 17+; null below 17). Swift side lands in a later round.
/// Everything else (web, desktop, tests): unavailable.
library;

import 'package:flutter/services.dart';

/// Result of a segmentation attempt.
class SegmentationResult {
  const SegmentationResult({required this.mask, required this.width, required this.height});

  /// Alpha mask per mask_ops.dart conventions (255 = subject).
  final Uint8List mask;
  final int width;
  final int height;
}

class SegmentationService {
  SegmentationService({
    this._channel = const MethodChannel('com.stickerforge/segmentation'),
  });

  // ignore: unused_field
  final MethodChannel _channel;

  /// Whether auto-cutout can be attempted on this platform (Android, or the
  /// iOS channel reporting 17+). False must mean [segmentSubject] is never
  /// called — the editor goes straight to manual mode.
  Future<bool> get isAvailable {
    throw UnimplementedError('T3');
  }

  /// Runs subject segmentation on a decoded image (raw RGBA + dimensions).
  /// Returns the subject mask at the SAME dimensions, or null when no
  /// subject was found or the engine is unavailable. Never throws for
  /// "no subject" — null is the signal; genuine engine failures throw
  /// [SegmentationException] with a user-facing message.
  Future<SegmentationResult?> segmentSubject(
    Uint8List rgba,
    int width,
    int height,
  ) {
    throw UnimplementedError('T3');
  }
}

class SegmentationException implements Exception {
  const SegmentationException(this.code, this.message);

  /// 'engine_failed' | 'model_download_failed'.
  final String code;
  final String message;

  @override
  String toString() => 'SegmentationException($code): $message';
}
