// Tests for AnimatedWebPEncoder: quality-ladder walk, fps-halving strategy,
// and post-encode verification, all against a mocked platform channel.
//
// Synthetic animated WebP bytes are built with the same VP8X byte-building
// technique as test/features/webp_encoder_test.dart, extended with the
// animation flag (bit 0x02).

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/features/export/animated_webp_encoder.dart';

// --- Low-level byte helpers (duplicated from webp_encoder_test.dart) ---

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

/// Builds a synthetic WebP file with a single VP8X (extended) chunk.
/// [extraChunks] (e.g. ANIM/ANMF, see [_chunk]) are appended right after the
/// fixed-size VP8X payload, as in a real animated WebP.
Uint8List _buildVp8x({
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(AnimatedWebPEncoder.channelName);
  const width = 4;
  const height = 4;
  // Must be larger than a VP8X+ANIM+ANMF fixture (~69 bytes). The old
  // VP8X-only 31-byte fixture no longer passes verify.
  const maxBytes = 200;
  final frameBytes = Uint8List(width * height * 4);
  final pinnedFirstFrame = Uint8List.fromList(frameBytes)
    ..[3] = 1
    ..[((height - 1) * width + (width - 1)) * 4 + 3] = 1;

  final List<MethodCall> calls = [];

  void setHandler(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return handler(call);
        });
  }

  /// Handler that returns [bytesByQuality] looked up by the 'quality' arg.
  void setHandlerByQuality(Map<double, Uint8List> bytesByQuality) {
    setHandler((call) async {
      final quality = call.arguments['quality'] as double;
      return bytesByQuality[quality];
    });
  }

  setUp(() {
    calls.clear();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  AnimatedWebPEncoder buildEncoder() => AnimatedWebPEncoder();

  List<Uint8List> framesOf(int count) =>
      List.generate(count, (_) => Uint8List(width * height * 4));

  final fittingAnimated = _buildVp8x(
    width: width,
    height: height,
    alpha: true,
    animation: true,
    extraChunks: [
      ..._animChunk(),
      ..._anmfChunk(x: 0, y: 0, width: width, height: height, durationMs: 100),
    ],
  );
  final oversized = Uint8List(maxBytes + 10);

  test('pinFirstAnimatedFrameToCanvas copies and pins transparent corners', () {
    const pinWidth = 2;
    const pinHeight = 2;
    final input = Uint8List(pinWidth * pinHeight * 4);

    final pinned = pinFirstAnimatedFrameToCanvas(
      input,
      width: pinWidth,
      height: pinHeight,
    );

    expect(identical(pinned, input), isFalse);
    expect(input, everyElement(0));
    expect(pinned.sublist(0, 4), [0, 0, 0, 1]);
    expect(pinned.sublist(4, 8), [0, 0, 0, 0]);
    expect(pinned.sublist(8, 12), [0, 0, 0, 0]);
    expect(pinned.sublist(12, 16), [0, 0, 0, 1]);

    input[0] = 10;
    input[1] = 20;
    input[2] = 30;
    input[3] = 255;
    input[12] = 40;
    input[13] = 50;
    input[14] = 60;
    input[15] = 255;
    final alreadyOpaque = pinFirstAnimatedFrameToCanvas(
      input,
      width: pinWidth,
      height: pinHeight,
    );
    expect(alreadyOpaque.sublist(0, 4), [10, 20, 30, 255]);
    expect(alreadyOpaque.sublist(12, 16), [40, 50, 60, 255]);
  });

  test('happy path: first ladder quality (70) fits', () async {
    setHandlerByQuality({70: fittingAnimated});

    final frames = framesOf(4);
    final durationsMs = [100, 100, 100, 100];

    final result = await buildEncoder().encode(
      frames,
      width: width,
      height: height,
      durationsMs: durationsMs,
      maxBytes: maxBytes,
    );

    expect(result.quality, 70);
    expect(result.fpsHalvings, 0);
    expect(result.frameCount, 4);
    expect(result.bytes, fittingAnimated);
    expect(calls, hasLength(1));

    final args = calls.single.arguments as Map;
    expect(calls.single.method, 'encodeAnimated');
    expect(args.keys.toSet(), {
      'frames',
      'width',
      'height',
      'durationsMs',
      'quality',
    });
    final sentFrames = args['frames'] as List;
    expect(sentFrames.length, 4);
    expect(listEquals(sentFrames[0] as Uint8List, pinnedFirstFrame), isTrue);
    expect(listEquals(sentFrames[1] as Uint8List, frameBytes), isTrue);
    expect(args['width'], width);
    expect(args['height'], height);
    expect(args['durationsMs'], durationsMs);
    expect(args['quality'], 70);
  });

  test('ladder walk: 70 and 50 oversized, 35 fits', () async {
    setHandlerByQuality({70: oversized, 50: oversized, 35: fittingAnimated});

    final result = await buildEncoder().encode(
      framesOf(4),
      width: width,
      height: height,
      durationsMs: [100, 100, 100, 100],
      maxBytes: maxBytes,
    );

    expect(result.quality, 35);
    expect(calls, hasLength(3));
    expect(calls.map((c) => c.arguments['quality']).toList(), [70, 50, 35]);
  });

  test(
    'fps halving: always oversized at 4 frames, fits at 2 frames quality 70',
    () async {
      setHandler((call) async {
        final frames = call.arguments['frames'] as List;
        if (frames.length == 4) return oversized;
        if (frames.length == 2) {
          final quality = call.arguments['quality'] as double;
          return quality == 70 ? fittingAnimated : oversized;
        }
        return oversized;
      });

      final result = await buildEncoder().encode(
        framesOf(4),
        width: width,
        height: height,
        durationsMs: [100, 200, 300, 400],
        maxBytes: maxBytes,
      );

      expect(result.fpsHalvings, 1);
      expect(result.frameCount, 2);
      expect(result.quality, 70);

      // First 4 calls: full quality ladder walk at 4 frames (all oversized).
      expect(calls.length, greaterThanOrEqualTo(5));
      for (final call in calls.take(4)) {
        expect((call.arguments['frames'] as List).length, 4);
      }

      // The call that succeeded is at 2 frames, quality 70.
      final winningCall = calls.firstWhere(
        (c) => (c.arguments['frames'] as List).length == 2,
      );
      expect(winningCall.arguments['quality'], 70);

      // Surviving frames are indices 0 and 2; durations merged: 100+200=300,
      // 300+400=700.
      final sentFrames = winningCall.arguments['frames'] as List;
      expect(sentFrames.length, 2);
      expect(winningCall.arguments['durationsMs'], [300, 700]);
    },
  );

  group("'too_large'", () {
    test('after 2 halvings, everything still oversized', () async {
      setHandler((call) async => oversized);

      final frames = framesOf(8);
      final durationsMs = List.generate(8, (i) => 100);

      await expectLater(
        buildEncoder().encode(
          frames,
          width: width,
          height: height,
          durationsMs: durationsMs,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'too_large',
          ),
        ),
      );

      // 3 full ladder walks (0, 1, 2 halvings) of 4 qualities each = 12.
      expect(calls, hasLength(12));
      // Frame counts seen: 8 (x4), 4 (x4), 2 (x4).
      final frameCounts = calls
          .map((c) => (c.arguments['frames'] as List).length)
          .toSet();
      expect(frameCounts, {8, 4, 2});
    });

    test('when halving would drop below 2 frames', () async {
      setHandler((call) async => oversized);

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: [100, 100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'too_large',
          ),
        ),
      );

      // Only the initial (0-halving) ladder walk at 2 frames should occur.
      expect(calls, hasLength(4));
      for (final call in calls) {
        expect((call.arguments['frames'] as List).length, 2);
      }
    });
  });

  group("'bad_input': channel never called", () {
    test('empty frames', () async {
      setHandler((call) async => fittingAnimated);

      await expectLater(
        buildEncoder().encode(
          const <Uint8List>[],
          width: width,
          height: height,
          durationsMs: const <int>[],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'bad_input',
          ),
        ),
      );
      expect(calls, isEmpty);
    });

    test('durationsMs length mismatch', () async {
      setHandler((call) async => fittingAnimated);

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'bad_input',
          ),
        ),
      );
      expect(calls, isEmpty);
    });

    test('zero width', () async {
      setHandler((call) async => fittingAnimated);

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: 0,
          height: height,
          durationsMs: const [100, 100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'bad_input',
          ),
        ),
      );
      expect(calls, isEmpty);
    });

    test('zero height', () async {
      setHandler((call) async => fittingAnimated);

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: 0,
          durationsMs: const [100, 100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'bad_input',
          ),
        ),
      );
      expect(calls, isEmpty);
    });

    test('a frame has the wrong byte length', () async {
      setHandler((call) async => fittingAnimated);

      final frames = [Uint8List(width * height * 4), Uint8List(4)];

      await expectLater(
        buildEncoder().encode(
          frames,
          width: width,
          height: height,
          durationsMs: const [100, 100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'bad_input',
          ),
        ),
      );
      expect(calls, isEmpty);
    });

    test('a duration is zero or negative', () async {
      setHandler((call) async => fittingAnimated);

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [100, 0],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'bad_input',
          ),
        ),
      );
      expect(calls, isEmpty);
    });

    test('a frame shorter than 8 ms', () async {
      setHandler((call) async => fittingAnimated);

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [8, 7],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>()
              .having((e) => e.code, 'code', 'bad_input')
              .having((e) => e.message, 'message', contains('8 ms')),
        ),
      );
      expect(calls, isEmpty);
    });

    test('total duration over 10 seconds', () async {
      setHandler((call) async => fittingAnimated);

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [5001, 5000],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>()
              .having((e) => e.code, 'code', 'bad_input')
              .having((e) => e.message, 'message', contains('10 seconds')),
        ),
      );
      expect(calls, isEmpty);
    });

    test(
      'total duration exactly 10 seconds with min frame ms proceeds',
      () async {
        setHandlerByQuality({70: fittingAnimated});

        final result = await buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [5000, 5000],
          maxBytes: maxBytes,
        );

        expect(result.quality, 70);
        expect(calls, hasLength(1));
      },
    );

    test('empty quality ladder', () async {
      setHandler((call) async => fittingAnimated);

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [100, 100],
          maxBytes: maxBytes,
          qualityLadder: const [],
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'bad_input',
          ),
        ),
      );
      expect(calls, isEmpty);
    });
  });

  group("'verify_failed'", () {
    test('mock returns a non-animated WebP', () async {
      final nonAnimated = _buildVp8x(
        width: width,
        height: height,
        alpha: true,
        animation: false,
      );
      setHandlerByQuality({70: nonAnimated});

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [100, 100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'verify_failed',
          ),
        ),
      );
      expect(calls, hasLength(1));
    });

    test('mock returns cropped first ANMF', () async {
      final cropped = _buildVp8x(
        width: width,
        height: height,
        alpha: true,
        animation: true,
        extraChunks: [
          ..._anmfChunk(x: 2, y: 2, width: 2, height: 2, durationMs: 100),
        ],
      );
      setHandlerByQuality({70: cropped});

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [100, 100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>()
              .having((e) => e.code, 'code', 'verify_failed')
              .having((e) => e.message, 'message', contains('complete image')),
        ),
      );
      expect(calls, hasLength(1));
    });

    test('mock returns wrong-size animated WebP', () async {
      final wrongDims = _buildVp8x(
        width: 3,
        height: height,
        alpha: true,
        animation: true,
      );
      setHandlerByQuality({70: wrongDims});

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [100, 100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'verify_failed',
          ),
        ),
      );
      expect(calls, hasLength(1));
    });
  });

  group("'encode_failed'", () {
    test('PlatformException(encode_failed) from the channel', () async {
      setHandler(
        (call) async => throw PlatformException(
          code: 'encode_failed',
          message: 'native encoder crashed',
        ),
      );

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [100, 100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>()
              .having((e) => e.code, 'code', 'encode_failed')
              .having(
                (e) => e.message,
                'message',
                contains('native encoder crashed'),
              ),
        ),
      );
      expect(calls, hasLength(1));
    });

    test(
      'PlatformException(bad_input) from the channel maps to bad_input',
      () async {
        setHandler(
          (call) async => throw PlatformException(
            code: 'bad_input',
            message: 'native rejected the args',
          ),
        );

        await expectLater(
          buildEncoder().encode(
            framesOf(2),
            width: width,
            height: height,
            durationsMs: const [100, 100],
            maxBytes: maxBytes,
          ),
          throwsA(
            isA<AnimatedWebpEncodeException>().having(
              (e) => e.code,
              'code',
              'bad_input',
            ),
          ),
        );
        expect(calls, hasLength(1));
      },
    );

    test('null channel result', () async {
      setHandler((call) async => null);

      await expectLater(
        buildEncoder().encode(
          framesOf(2),
          width: width,
          height: height,
          durationsMs: const [100, 100],
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<AnimatedWebpEncodeException>().having(
            (e) => e.code,
            'code',
            'encode_failed',
          ),
        ),
      );
      expect(calls, hasLength(1));
    });
  });
}
