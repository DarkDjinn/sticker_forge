// Tests for AssetInspector's WebP (VP8/VP8L/VP8X) and PNG header parsing.
//
// All test inputs are synthetic byte arrays built by the helpers below; no
// binary fixture files are used. Byte layouts follow the WebP RIFF container
// spec and the PNG spec as described in lib/domain/asset_inspector.dart.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/domain/asset_inspector.dart';
import 'package:sticker_forge/domain/pack_validator.dart';

// --- Low-level byte helpers ---

List<int> _le16(int value) => [value & 0xFF, (value >> 8) & 0xFF];

List<int> _le24(int value) => [
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
];

List<int> _le32(int value) => [
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 24) & 0xFF,
];

List<int> _be32(int value) => [
  (value >> 24) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 8) & 0xFF,
  value & 0xFF,
];

/// Wraps a single WebP chunk (given its 4-char [tag] and raw [payload]) in a
/// minimal RIFF/WEBP container: "RIFF" + size + "WEBP" + tag + size +
/// payload [+ extraChunks]. Odd-length payloads get a zero pad byte per the
/// RIFF spec (the chunk's own size field stays unpadded). [extraChunks] are
/// already-encoded sub-chunks (see [_chunk]) appended right after, as real
/// VP8X files do with ANIM/ANMF.
Uint8List _riffFile(
  String tag,
  List<int> payload, {
  List<int> extraChunks = const [],
}) {
  final paddedPayload = List<int>.from(payload);
  if (paddedPayload.length.isOdd) {
    paddedPayload.add(0);
  }
  final content = <int>[
    ...'WEBP'.codeUnits,
    ...tag.codeUnits,
    ..._le32(payload.length),
    ...paddedPayload,
    ...extraChunks,
  ];
  return Uint8List.fromList([
    ...'RIFF'.codeUnits,
    ..._le32(content.length),
    ...content,
  ]);
}

/// Encodes a single RIFF sub-chunk: 4-char tag + 4-byte LE size + payload,
/// padded to an even length. Used to build ANIM/ANMF chunks that follow a
/// VP8X chunk.
List<int> _chunk(String tag, List<int> payload) {
  final padded = List<int>.from(payload);
  if (padded.length.isOdd) {
    padded.add(0);
  }
  return [...tag.codeUnits, ..._le32(payload.length), ...padded];
}

/// Encodes an 'ANIM' chunk: 4-byte BGRA background color + 2-byte LE loop
/// count. Not parsed by the inspector (only ANMF frames are), but included
/// in fixtures for realism.
List<int> _animChunk({
  List<int> backgroundColorBgra = const [0, 0, 0, 0],
  int loopCount = 0,
}) => _chunk('ANIM', [...backgroundColorBgra, ..._le16(loopCount)]);

/// Encodes an 'ANMF' frame chunk: the 16-byte frame header (frame X/2,
/// frame Y/2, width-1, height-1, duration, 1 flags byte) followed by an
/// (empty, for tests) frame bitstream.
List<int> _anmfChunk({
  required int x,
  required int y,
  required int width,
  required int height,
  required int durationMs,
  List<int> frameBitstream = const [],
}) {
  final header = <int>[
    ..._le24(x ~/ 2),
    ..._le24(y ~/ 2),
    ..._le24(width - 1),
    ..._le24(height - 1),
    ..._le24(durationMs),
    0, // flags: no blending, no disposal
  ];
  return _chunk('ANMF', [...header, ...frameBitstream]);
}

// --- Format-specific builders ---

/// Builds a synthetic WebP file with a single VP8X (extended) chunk.
/// [extraChunks] (e.g. ANIM/ANMF, see [_chunk]) are appended right after the
/// fixed-size VP8X payload, as in a real animated WebP.
Uint8List buildVp8x({
  required int width,
  required int height,
  bool alpha = false,
  bool animation = false,
  List<int> extraChunks = const [],
}) {
  final flags = (alpha ? 0x10 : 0) | (animation ? 0x02 : 0);
  final payload = <int>[
    flags,
    0, 0, 0, // reserved
    ..._le24(width - 1),
    ..._le24(height - 1),
  ];
  return _riffFile('VP8X', payload, extraChunks: extraChunks);
}

/// Builds a synthetic WebP file with a single VP8L (lossless) chunk.
///
/// Inverts the decode formulas from the parsing spec:
/// width = 1 + (b1 | ((b2 & 0x3F) << 8))
/// height = 1 + ((b2 >> 6) | (b3 << 2) | ((b4 & 0x0F) << 10))
/// hasAlpha = (b4 >> 4) & 1
Uint8List buildVp8l({required int width, required int height, bool alpha = false}) {
  final w1 = width - 1;
  final h1 = height - 1;
  final b1 = w1 & 0xFF;
  final b2 = ((w1 >> 8) & 0x3F) | ((h1 & 0x03) << 6);
  final b3 = (h1 >> 2) & 0xFF;
  final b4 = ((h1 >> 10) & 0x0F) | (alpha ? 0x10 : 0);
  return _riffFile('VP8L', [0x2F, b1, b2, b3, b4]);
}

/// Builds a synthetic WebP file with a single VP8 (lossy) chunk.
Uint8List buildVp8({required int width, required int height}) {
  final payload = <int>[
    0x10, 0x00, 0x00, // arbitrary frame tag
    0x9D, 0x01, 0x2A, // lossy format start code
    ..._le16(width),
    ..._le16(height),
  ];
  return _riffFile('VP8 ', payload);
}

/// Builds a synthetic PNG file with a minimal IHDR chunk.
Uint8List buildPng({
  required int width,
  required int height,
  required int colorType,
  int bitDepth = 8,
}) {
  final ihdrData = <int>[
    ..._be32(width),
    ..._be32(height),
    bitDepth,
    colorType,
    0, // compression method
    0, // filter method
    0, // interlace method
  ];
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
    ..._be32(ihdrData.length),
    ...'IHDR'.codeUnits,
    ...ihdrData,
    0, 0, 0, 0, // CRC placeholder (not validated by the inspector)
  ]);
}

void main() {
  const inspector = AssetInspector();

  group('WebP VP8X (extended)', () {
    test('512x512 with alpha and animation flags decodes correctly', () {
      final bytes = buildVp8x(width: 512, height: 512, alpha: true, animation: true);
      final info = inspector.inspect(bytes);

      expect(info.width, 512);
      expect(info.height, 512);
      expect(info.hasAlpha, isTrue);
      expect(info.isAnimated, isTrue);
      expect(info.format, ImageFormat.webp);
      expect(info.sizeInBytes, bytes.length);
    });

    test('flags 0 means no alpha and not animated', () {
      final bytes = buildVp8x(width: 512, height: 512);
      final info = inspector.inspect(bytes);

      expect(info.hasAlpha, isFalse);
      expect(info.isAnimated, isFalse);
      expect(info.animation, isNull);
    });
  });

  group('WebP VP8X animated (ANMF frames)', () {
    test('3 frames with a full-canvas first frame parse correctly', () {
      final bytes = buildVp8x(
        width: 512,
        height: 512,
        animation: true,
        extraChunks: [
          ..._animChunk(),
          ..._anmfChunk(x: 0, y: 0, width: 512, height: 512, durationMs: 100),
          ..._anmfChunk(x: 0, y: 0, width: 512, height: 512, durationMs: 80),
          ..._anmfChunk(
            x: 0,
            y: 0,
            width: 512,
            height: 512,
            durationMs: 8107,
          ),
        ],
      );
      final info = inspector.inspect(bytes);

      expect(info.isAnimated, isTrue);
      expect(info.animation, isNotNull);
      expect(info.animation!.frameDurationsMs, [100, 80, 8107]);
      expect(info.animation!.totalDurationMs, 8287);
      expect(info.animation!.frameCount, 3);
      expect(info.animation!.firstFrameCoversCanvas, isTrue);
    });

    test('an offset, smaller first frame is not a full-canvas frame', () {
      final bytes = buildVp8x(
        width: 512,
        height: 512,
        animation: true,
        extraChunks: [
          ..._anmfChunk(
            x: 100,
            y: 100,
            width: 200,
            height: 200,
            durationMs: 100,
          ),
        ],
      );
      final info = inspector.inspect(bytes);

      expect(info.animation, isNotNull);
      expect(info.animation!.firstFrameCoversCanvas, isFalse);
    });

    test('a truncated ANMF chunk yields null animation, no throw, and '
        'isAnimated stays true', () {
      final fullBytes = buildVp8x(
        width: 512,
        height: 512,
        animation: true,
        extraChunks: _anmfChunk(
          x: 0,
          y: 0,
          width: 512,
          height: 512,
          durationMs: 100,
        ),
      );
      // Cuts into the fixed 16-byte ANMF header, so its declared chunk size
      // no longer fits in the remaining bytes.
      final truncated = fullBytes.sublist(0, fullBytes.length - 4);

      final info = inspector.inspect(truncated);

      expect(info.isAnimated, isTrue);
      expect(info.animation, isNull);
    });

    test('an odd-payload chunk between ANIM and the frames does not desync '
        'the chunk walk (RIFF even-padding)', () {
      final bytes = buildVp8x(
        width: 512,
        height: 512,
        animation: true,
        extraChunks: [
          ..._animChunk(),
          // 5-byte payload: the size field stays 5, but a pad byte follows.
          // A walker that ignores padding lands mid-chunk and misparses
          // everything after this.
          ..._chunk('XMP ', [1, 2, 3, 4, 5]),
          ..._anmfChunk(x: 0, y: 0, width: 512, height: 512, durationMs: 100),
          ..._anmfChunk(x: 0, y: 0, width: 512, height: 512, durationMs: 50),
        ],
      );

      final info = inspector.inspect(bytes);

      expect(info.animation, isNotNull);
      expect(info.animation!.frameDurationsMs, [100, 50]);
      expect(info.animation!.firstFrameCoversCanvas, isTrue);
    });

    test('an animation flag with zero ANMF chunks yields null animation, no '
        'throw, and isAnimated stays true', () {
      final bytes = buildVp8x(
        width: 512,
        height: 512,
        animation: true,
        extraChunks: _animChunk(),
      );

      final info = inspector.inspect(bytes);

      expect(info.isAnimated, isTrue);
      expect(info.animation, isNull);
    });
  });

  group('WebP VP8L (lossless)', () {
    test('512x512 with alpha decodes correctly', () {
      final bytes = buildVp8l(width: 512, height: 512, alpha: true);
      final info = inspector.inspect(bytes);

      expect(info.width, 512);
      expect(info.height, 512);
      expect(info.hasAlpha, isTrue);
      expect(info.isAnimated, isFalse);
      expect(info.format, ImageFormat.webp);
    });

    test('non-square 512x96 decodes correctly (catches bit-packing bugs)', () {
      final bytes = buildVp8l(width: 512, height: 96, alpha: false);
      final info = inspector.inspect(bytes);

      expect(info.width, 512);
      expect(info.height, 96);
      expect(info.hasAlpha, isFalse);
    });
  });

  group('WebP VP8 (lossy)', () {
    test('512x512 decodes correctly with no alpha and not animated', () {
      final bytes = buildVp8(width: 512, height: 512);
      final info = inspector.inspect(bytes);

      expect(info.width, 512);
      expect(info.height, 512);
      expect(info.hasAlpha, isFalse);
      expect(info.isAnimated, isFalse);
      expect(info.format, ImageFormat.webp);
    });
  });

  group('PNG', () {
    test('color type 6 (RGBA) has alpha', () {
      final bytes = buildPng(width: 96, height: 96, colorType: 6);
      final info = inspector.inspect(bytes);

      expect(info.width, 96);
      expect(info.height, 96);
      expect(info.hasAlpha, isTrue);
      expect(info.isAnimated, isFalse);
      expect(info.format, ImageFormat.png);
    });

    test('color type 2 (RGB) has no alpha', () {
      final bytes = buildPng(width: 96, height: 96, colorType: 2);
      final info = inspector.inspect(bytes);

      expect(info.hasAlpha, isFalse);
      expect(info.format, ImageFormat.png);
    });
  });

  group('sizeInBytes', () {
    test('matches the length of the input bytes', () {
      final bytes = buildVp8x(width: 512, height: 512, alpha: true);
      final info = inspector.inspect(bytes);

      expect(info.sizeInBytes, bytes.length);
    });
  });

  group('static fixtures have null animation', () {
    test('VP8L file', () {
      final bytes = buildVp8l(width: 512, height: 512, alpha: true);
      final info = inspector.inspect(bytes);

      expect(info.isAnimated, isFalse);
      expect(info.animation, isNull);
    });

    test('VP8 file', () {
      final bytes = buildVp8(width: 512, height: 512);
      final info = inspector.inspect(bytes);

      expect(info.isAnimated, isFalse);
      expect(info.animation, isNull);
    });

    test('PNG file', () {
      final bytes = buildPng(width: 96, height: 96, colorType: 6);
      final info = inspector.inspect(bytes);

      expect(info.isAnimated, isFalse);
      expect(info.animation, isNull);
    });
  });

  group('malformed input', () {
    test('garbage bytes throw UnsupportedImageFormatException', () {
      final bytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);

      expect(
        () => inspector.inspect(bytes),
        throwsA(isA<UnsupportedImageFormatException>()),
      );
    });

    test('empty input throws UnsupportedImageFormatException', () {
      expect(
        () => inspector.inspect(Uint8List(0)),
        throwsA(isA<UnsupportedImageFormatException>()),
      );
    });

    test('truncated header throws UnsupportedImageFormatException, not RangeError', () {
      final truncated = buildVp8x(width: 512, height: 512).sublist(0, 6);

      expect(
        () => inspector.inspect(truncated),
        throwsA(isA<UnsupportedImageFormatException>()),
      );
    });

    test('truncated chunk payload throws UnsupportedImageFormatException, not RangeError', () {
      final fullFile = buildVp8x(width: 512, height: 512, alpha: true);
      final truncated = fullFile.sublist(0, fullFile.length - 4);

      expect(
        () => inspector.inspect(truncated),
        throwsA(isA<UnsupportedImageFormatException>()),
      );
    });

    test('"RIFF" without "WEBP" throws UnsupportedImageFormatException', () {
      final bytes = Uint8List.fromList([
        ...'RIFF'.codeUnits,
        ..._le32(4),
        ...'XXXX'.codeUnits,
      ]);

      expect(
        () => inspector.inspect(bytes),
        throwsA(isA<UnsupportedImageFormatException>()),
      );
    });
  });
}
