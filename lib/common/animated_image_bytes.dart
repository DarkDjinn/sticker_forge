/// Sniff GIF/WebP containers and downscale stills in-app.
///
/// Gallery/import picks must not pass `maxDimension` into `image_picker`:
/// the plugin's platform resize re-encodes a single frame and silently
/// flattens animated GIFs. Callers sniff first, then downscale stills here.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

/// GIF87a or GIF89a magic (`GIF87a` / `GIF89a`).
bool hasGifSignature(Uint8List bytes) {
  if (bytes.length < 6) return false;
  return bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61;
}

/// RIFF container with a `WEBP` fourcc at offset 8.
bool hasWebpSignature(Uint8List bytes) {
  if (bytes.length < 12) return false;
  return bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50;
}

/// Animated WebP: a RIFF/WEBP that contains an `ANIM` fourcc.
bool hasAnimatedWebpSignature(Uint8List bytes) {
  if (!hasWebpSignature(bytes)) return false;
  for (var i = 12; i + 4 <= bytes.length; i++) {
    if (bytes[i] == 0x41 &&
        bytes[i + 1] == 0x4E &&
        bytes[i + 2] == 0x49 &&
        bytes[i + 3] == 0x4D) {
      return true;
    }
  }
  return false;
}

/// True for GIF headers and ANIM WebP. Does not decode frames — a 1-frame
/// GIF still matches so still-pack imports can refuse before flattening.
bool looksLikeAnimatedContainer(Uint8List bytes) {
  return hasGifSignature(bytes) || hasAnimatedWebpSignature(bytes);
}

/// Decodes [bytes] and reports whether dart:ui sees two or more frames.
Future<bool> isMultiFrameImage(Uint8List bytes) async {
  ui.Codec? codec;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    return codec.frameCount >= 2;
  } finally {
    codec?.dispose();
  }
}

/// Returns [bytes] unchanged when already within [maxDimension] or when
/// the payload is multi-frame (never re-encode an animation). Otherwise
/// decodes and writes a PNG whose long side is `<= maxDimension.round()`,
/// aspect preserved.
///
/// Throws [ArgumentError] when [maxDimension] is NaN, 0, or negative.
Future<Uint8List> downscaleStillIfNeeded(
  Uint8List bytes, {
  required double maxDimension,
}) async {
  if (maxDimension.isNaN || maxDimension <= 0) {
    throw ArgumentError.value(maxDimension, 'maxDimension');
  }
  if (await isMultiFrameImage(bytes)) return bytes;

  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    image = frame.image;
    final longSide = image.width > image.height ? image.width : image.height;
    if (longSide <= maxDimension.round()) return bytes;

    final scale = maxDimension / longSide;
    final targetWidth = (image.width * scale).round();
    final targetHeight = (image.height * scale).round();

    codec.dispose();
    codec = null;
    image.dispose();
    image = null;

    codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    final scaled = await codec.getNextFrame();
    image = scaled.image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    return png!.buffer.asUint8List();
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}
