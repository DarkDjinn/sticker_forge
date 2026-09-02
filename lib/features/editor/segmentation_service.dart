/// FROZEN INTERFACE — on-device subject segmentation. Implemented in M5 T3.
///
/// Android: google_mlkit_subject_segmentation plugin (dependency already in
/// pubspec; the ML model downloads via Play Services on first use).
/// iOS: MethodChannel 'com.stickerforge/segmentation', method
/// 'segmentSubject' {pngBytes: Uint8List} -> Uint8List? maskPng (Vision,
/// iOS 17+; null below 17). Native side: ios/Runner/SegmentationChannel.swift.
/// Everything else (web, desktop, tests): unavailable.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_subject_segmentation/google_mlkit_subject_segmentation.dart';

/// Result of a segmentation attempt.
class SegmentationResult {
  const SegmentationResult({required this.mask, required this.width, required this.height});

  /// Alpha mask per mask_ops.dart conventions (255 = subject).
  final Uint8List mask;
  final int width;
  final int height;
}

/// Runs the Android ML Kit segmenter against a temp PNG file at [pngPath] and
/// returns the foreground confidence mask already scaled to the 0..255
/// convention, or null when no subject was found. Injected so unit tests
/// never have to touch the real plugin (the platform check below prevents
/// the Android path from ever running on the test host anyway, but the seam
/// also lets a future device-side test double the backend without a real
/// model download).
typedef AndroidSegmenterBackend = Future<Uint8List?> Function(String pngPath);

class SegmentationService {
  SegmentationService({
    this._channel = const MethodChannel('com.stickerforge/segmentation'),
    @visibleForTesting AndroidSegmenterBackend? androidBackend,
  }) : _androidBackend = androidBackend ?? _runAndroidSegmenter;

  final MethodChannel _channel;
  final AndroidSegmenterBackend _androidBackend;

  /// Whether auto-cutout can be attempted on this platform (Android, or the
  /// iOS channel reporting 17+). False must mean [segmentSubject] is never
  /// called — the editor goes straight to manual mode.
  Future<bool> get isAvailable async {
    if (kIsWeb) return false;
    if (Platform.isAndroid) return true;
    if (Platform.isIOS) return checkIosSegmentationAvailability(_channel);
    return false;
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
  ) async {
    if (kIsWeb) return null;
    if (Platform.isAndroid) {
      return _segmentAndroid(rgba, width, height);
    }
    if (Platform.isIOS) {
      return segmentSubjectViaIosChannel(_channel, rgba, width, height);
    }
    return null;
  }

  Future<SegmentationResult?> _segmentAndroid(
    Uint8List rgba,
    int width,
    int height,
  ) async {
    final pngBytes = await encodeRgbaToPng(rgba, width, height);
    final tempFile = File(
      '${Directory.systemTemp.path}/stickerforge_seg_'
      '${DateTime.now().microsecondsSinceEpoch}.png',
    );
    await tempFile.writeAsBytes(pngBytes, flush: true);
    try {
      final Uint8List? mask;
      try {
        mask = await _androidBackend(tempFile.path);
      } on PlatformException catch (e) {
        throw mapSegmentationPlatformException(e);
      }
      if (mask == null || mask.isEmpty) return null;
      return SegmentationResult(mask: mask, width: width, height: height);
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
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

// --- Android real backend (default; unreachable on the test host since
// Platform.isAndroid is false there — kept isolated so it never needs a
// unit-test double beyond the seam-never-invoked check). -----------------

Future<Uint8List?> _runAndroidSegmenter(String pngPath) async {
  final segmenter = SubjectSegmenter(
    options: SubjectSegmenterOptions(
      enableForegroundBitmap: false,
      enableForegroundConfidenceMask: true,
      enableMultipleSubjects: SubjectResultOptions(
        enableConfidenceMask: false,
        enableSubjectBitmap: false,
      ),
    ),
  );
  try {
    final result = await segmenter.processImage(InputImage.fromFilePath(pngPath));
    final confidenceMask = result.foregroundConfidenceMask;
    if (confidenceMask == null || confidenceMask.isEmpty) return null;
    return floatMaskToByteMask(confidenceMask);
  } finally {
    await segmenter.close();
  }
}

// --- iOS channel path, factored out so tests can drive it directly without
// tripping the Platform.isIOS dispatch check. -----------------------------

@visibleForTesting
Future<bool> checkIosSegmentationAvailability(MethodChannel channel) async {
  try {
    final result = await channel.invokeMethod<bool>('isAvailable');
    return result ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

@visibleForTesting
Future<SegmentationResult?> segmentSubjectViaIosChannel(
  MethodChannel channel,
  Uint8List rgba,
  int width,
  int height,
) async {
  final pngBytes = await encodeRgbaToPng(rgba, width, height);
  final Uint8List? maskPng;
  try {
    maskPng = await channel.invokeMethod<Uint8List>('segmentSubject', {
      'pngBytes': pngBytes,
    });
  } on PlatformException catch (e) {
    throw mapSegmentationPlatformException(e);
  }
  if (maskPng == null || maskPng.isEmpty) return null;
  final decoded = await decodePngToRgba(maskPng);
  final mask = maskFromDecodedRgba(decoded.rgba, decoded.width, decoded.height);
  return SegmentationResult(mask: mask, width: decoded.width, height: decoded.height);
}

// --- Exception mapping, shared by both backends. -------------------------

/// The plugins don't expose a stable enum of native error codes here, so we
/// key off 'download' appearing in the code or message — that's how both
/// ML Kit's Play Services model manager and Vision's on-demand asset
/// downloads surface connectivity failures.
@visibleForTesting
SegmentationException mapSegmentationPlatformException(PlatformException e) {
  final needle = '${e.code} ${e.message ?? ''}'.toLowerCase();
  if (needle.contains('download')) {
    return const SegmentationException(
      'model_download_failed',
      "Couldn't download the cutout model — check your connection and try again.",
    );
  }
  return const SegmentationException(
    'engine_failed',
    'Auto cutout failed — you can still cut out manually.',
  );
}

// --- RGBA <-> PNG conversion helpers (dart:ui, so they can't live in the
// pure-Dart mask_ops.dart). Production API — the editor controller and
// export service use them too; keep them the single encode/decode pair so
// masks round-trip byte-exact. ----------------------------------------------

/// Encodes tightly-packed straight-alpha [rgba] pixels ([width] x [height])
/// as PNG bytes, for handing to the ML Kit file API or the iOS channel.
///
/// [ui.PixelFormat.rgba8888] is premultiplied, so the straight bytes are
/// premultiplied before upload; the engine un-premultiplies on PNG encode,
/// giving a PNG that faithfully stores the original straight pixels.
Future<Uint8List> encodeRgbaToPng(Uint8List rgba, int width, int height) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    _premultiplyRgba(rgba),
  );
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    image = frame.image;
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw const SegmentationException(
        'engine_failed',
        'Auto cutout failed — you can still cut out manually.',
      );
    }
    return byteData.buffer.asUint8List();
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor.dispose();
    buffer.dispose();
  }
}

/// Returns a new buffer with RGB premultiplied by alpha; never mutates the
/// input. Opaque pixels are skipped.
Uint8List _premultiplyRgba(Uint8List straightRgba) {
  final premultiplied = Uint8List.fromList(straightRgba);
  for (var i = 0; i < premultiplied.length; i += 4) {
    final alpha = premultiplied[i + 3];
    if (alpha == 255) continue;
    premultiplied[i] = premultiplied[i] * alpha ~/ 255;
    premultiplied[i + 1] = premultiplied[i + 1] * alpha ~/ 255;
    premultiplied[i + 2] = premultiplied[i + 2] * alpha ~/ 255;
  }
  return premultiplied;
}

/// A decoded PNG's raw straight-alpha RGBA pixels plus its dimensions.
class DecodedRgbaImage {
  const DecodedRgbaImage({required this.rgba, required this.width, required this.height});
  final Uint8List rgba;
  final int width;
  final int height;
}

/// Decodes [pngBytes] back to tightly-packed straight-alpha RGBA pixels.
Future<DecodedRgbaImage> decodePngToRgba(Uint8List pngBytes) async {
  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await ui.instantiateImageCodec(pngBytes);
    final frame = await codec.getNextFrame();
    image = frame.image;
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    if (byteData == null) {
      throw const SegmentationException(
        'engine_failed',
        'Auto cutout failed — you can still cut out manually.',
      );
    }
    return DecodedRgbaImage(
      rgba: byteData.buffer.asUint8List(),
      width: image.width,
      height: image.height,
    );
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

// --- Mask <-> byte/channel conversions. -----------------------------------

/// Scales a 0..1 confidence mask (ML Kit's convention) to the 0..255 alpha
/// mask convention used by mask_ops.dart, clamping out-of-range inputs.
Uint8List floatMaskToByteMask(List<double> confidenceMask) {
  final bytes = Uint8List(confidenceMask.length);
  for (var i = 0; i < confidenceMask.length; i++) {
    final clamped = confidenceMask[i].clamp(0.0, 1.0);
    bytes[i] = (clamped * 255).round();
  }
  return bytes;
}

/// Extracts a mask from decoded RGBA pixels: the alpha channel when it
/// varies (the mask was encoded as transparency), otherwise the red channel
/// (the mask was encoded as an opaque grayscale image).
Uint8List maskFromDecodedRgba(Uint8List rgba, int width, int height) {
  final pixelCount = width * height;
  final mask = Uint8List(pixelCount);
  final isOpaque = _allAlphaOpaque(rgba, pixelCount);
  for (var i = 0; i < pixelCount; i++) {
    final base = i * 4;
    mask[i] = isOpaque ? rgba[base] : rgba[base + 3];
  }
  return mask;
}

bool _allAlphaOpaque(Uint8List rgba, int pixelCount) {
  for (var i = 0; i < pixelCount; i++) {
    if (rgba[i * 4 + 3] != 255) return false;
  }
  return true;
}
