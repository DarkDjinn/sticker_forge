// Tests for WebPEncoder: quality-ladder walk, size-cap enforcement, and
// post-encode verification, all against a mocked platform channel.
//
// Synthetic WebP bytes are built with the same VP8X byte-building technique
// as test/domain/asset_inspector_test.dart (helpers duplicated here per the
// task brief, not imported across test files).

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';

// --- Low-level byte helpers (duplicated from asset_inspector_test.dart) ---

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
/// minimal RIFF/WEBP container: "RIFF" + size + "WEBP" + tag + size + payload.
Uint8List _riffFile(String tag, List<int> payload) {
  final paddedPayload = List<int>.from(payload);
  if (paddedPayload.length.isOdd) {
    paddedPayload.add(0);
  }
  final content = <int>[
    ...'WEBP'.codeUnits,
    ...tag.codeUnits,
    ..._le32(payload.length),
    ...paddedPayload,
  ];
  return Uint8List.fromList([
    ...'RIFF'.codeUnits,
    ..._le32(content.length),
    ...content,
  ]);
}

/// Builds a synthetic WebP file with a single VP8X (extended) chunk.
Uint8List _buildVp8x({
  required int width,
  required int height,
  bool alpha = false,
  bool animation = false,
}) {
  final flags = (alpha ? 0x10 : 0) | (animation ? 0x02 : 0);
  final payload = <int>[
    flags,
    0, 0, 0, // reserved
    ..._le24(width - 1),
    ..._le24(height - 1),
  ];
  return _riffFile('VP8X', payload);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(WebPEncoder.channelName);
  const width = 4;
  const height = 4;
  const maxBytes = 50;
  final rgba = Uint8List(width * height * 4);

  final List<MethodCall> calls = [];

  void setHandler(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return handler(call);
        });
  }

  /// Handler that returns [bytesByQuality] looked up by the 'quality' arg.
  void setHandlerByQuality(Map<int, Uint8List> bytesByQuality) {
    setHandler((call) async {
      final quality = call.arguments['quality'] as int;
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

  WebPEncoder buildEncoder() => WebPEncoder();

  test('happy path: first quality (95) fits', () async {
    final fitting = _buildVp8x(width: width, height: height, alpha: true);
    setHandlerByQuality({95: fitting});

    final result = await buildEncoder().encode(
      rgba,
      width: width,
      height: height,
      maxBytes: maxBytes,
    );

    expect(result.quality, 95);
    expect(result.bytes, fitting);
    expect(calls, hasLength(1));

    final args = calls.single.arguments as Map;
    expect(calls.single.method, WebPEncoder.encodeMethod);
    expect(args.keys.toSet(), {'rgba', 'width', 'height', 'quality'});
    expect(listEquals(args['rgba'] as Uint8List, rgba), isTrue);
    expect(args['width'], width);
    expect(args['height'], height);
    expect(args['quality'], 95);
  });

  test('ladder walk: 95 and 80 oversized, 65 fits', () async {
    final oversized = Uint8List(maxBytes + 10);
    final fitting = _buildVp8x(width: width, height: height, alpha: true);
    setHandlerByQuality({95: oversized, 80: oversized, 65: fitting});

    final result = await buildEncoder().encode(
      rgba,
      width: width,
      height: height,
      maxBytes: maxBytes,
    );

    expect(result.quality, 65);
    expect(result.bytes, fitting);
    expect(calls, hasLength(3));
    expect(calls.map((c) => c.arguments['quality']).toList(), [95, 80, 65]);
  });

  test("'too_large': all ladder steps oversized", () async {
    final oversized = Uint8List(maxBytes + 10);
    setHandler((call) async => oversized);

    await expectLater(
      buildEncoder().encode(
        rgba,
        width: width,
        height: height,
        maxBytes: maxBytes,
      ),
      throwsA(
        isA<WebpEncodeException>().having((e) => e.code, 'code', 'too_large'),
      ),
    );

    expect(calls, hasLength(WebPEncoder.defaultQualityLadder.length));
    expect(
      calls.map((c) => c.arguments['quality']).toList(),
      WebPEncoder.defaultQualityLadder,
    );
  });

  test("'too_large' message reflects maxBytes cap", () async {
    const trayMaxBytes = 50 * 1024;
    final oversized = Uint8List(trayMaxBytes + 10);
    setHandler((call) async => oversized);

    await expectLater(
      buildEncoder().encode(
        rgba,
        width: width,
        height: height,
        maxBytes: trayMaxBytes,
      ),
      throwsA(
        isA<WebpEncodeException>()
            .having((e) => e.code, 'code', 'too_large')
            .having((e) => e.message, 'message', contains('50 KB')),
      ),
    );
  });

  group("'bad_input': channel never called", () {
    test('wrong rgba length', () async {
      setHandler((call) async => _buildVp8x(width: width, height: height));

      await expectLater(
        buildEncoder().encode(
          Uint8List(width * height * 4 - 1),
          width: width,
          height: height,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<WebpEncodeException>().having((e) => e.code, 'code', 'bad_input'),
        ),
      );
      expect(calls, isEmpty);
    });

    test('zero width', () async {
      setHandler((call) async => _buildVp8x(width: width, height: height));

      await expectLater(
        buildEncoder().encode(
          rgba,
          width: 0,
          height: height,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<WebpEncodeException>().having((e) => e.code, 'code', 'bad_input'),
        ),
      );
      expect(calls, isEmpty);
    });

    test('empty quality ladder', () async {
      setHandler((call) async => _buildVp8x(width: width, height: height));

      await expectLater(
        buildEncoder().encode(
          rgba,
          width: width,
          height: height,
          maxBytes: maxBytes,
          qualityLadder: const [],
        ),
        throwsA(
          isA<WebpEncodeException>().having((e) => e.code, 'code', 'bad_input'),
        ),
      );
      expect(calls, isEmpty);
    });
  });

  group("'verify_failed'", () {
    test('mismatched dimensions', () async {
      final wrongDims = _buildVp8x(width: 3, height: height, alpha: true);
      setHandlerByQuality({95: wrongDims});

      await expectLater(
        buildEncoder().encode(
          rgba,
          width: width,
          height: height,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<WebpEncodeException>().having(
            (e) => e.code,
            'code',
            'verify_failed',
          ),
        ),
      );
      expect(calls, hasLength(1));
    });

    test('missing alpha while requireAlpha is true', () async {
      final noAlpha = _buildVp8x(width: width, height: height, alpha: false);
      setHandlerByQuality({95: noAlpha});

      await expectLater(
        buildEncoder().encode(
          rgba,
          width: width,
          height: height,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<WebpEncodeException>().having(
            (e) => e.code,
            'code',
            'verify_failed',
          ),
        ),
      );
      expect(calls, hasLength(1));
    });

    test('garbage bytes the inspector cannot parse', () async {
      final garbage = Uint8List.fromList([1, 2, 3, 4, 5]);
      setHandlerByQuality({95: garbage});

      await expectLater(
        buildEncoder().encode(
          rgba,
          width: width,
          height: height,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<WebpEncodeException>().having(
            (e) => e.code,
            'code',
            'verify_failed',
          ),
        ),
      );
      expect(calls, hasLength(1));
    });

    test('animation flag set', () async {
      final animated = _buildVp8x(
        width: width,
        height: height,
        alpha: true,
        animation: true,
      );
      setHandlerByQuality({95: animated});

      await expectLater(
        buildEncoder().encode(
          rgba,
          width: width,
          height: height,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<WebpEncodeException>().having(
            (e) => e.code,
            'code',
            'verify_failed',
          ),
        ),
      );
      expect(calls, hasLength(1));
    });
  });

  test('requireAlpha false: alpha-less output passes', () async {
    final noAlpha = _buildVp8x(width: width, height: height, alpha: false);
    setHandlerByQuality({95: noAlpha});

    final result = await buildEncoder().encode(
      rgba,
      width: width,
      height: height,
      maxBytes: maxBytes,
      requireAlpha: false,
    );

    expect(result.quality, 95);
    expect(result.bytes, noAlpha);
    expect(calls, hasLength(1));
  });

  group("'encode_failed'", () {
    test('PlatformException from the channel', () async {
      setHandler(
        (call) async => throw PlatformException(
          code: 'encode_failed',
          message: 'native encoder crashed',
        ),
      );

      await expectLater(
        buildEncoder().encode(
          rgba,
          width: width,
          height: height,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<WebpEncodeException>()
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

    test('PlatformException(bad_args) maps to bad_input', () async {
      setHandler(
        (call) async => throw PlatformException(
          code: 'bad_args',
          message: 'invalid rgba buffer',
        ),
      );

      await expectLater(
        buildEncoder().encode(
          rgba,
          width: width,
          height: height,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<WebpEncodeException>()
              .having((e) => e.code, 'code', 'bad_input')
              .having(
                (e) => e.message,
                'message',
                contains('invalid rgba buffer'),
              ),
        ),
      );
      expect(calls, hasLength(1));
    });

    test('null channel result', () async {
      setHandler((call) async => null);

      await expectLater(
        buildEncoder().encode(
          rgba,
          width: width,
          height: height,
          maxBytes: maxBytes,
        ),
        throwsA(
          isA<WebpEncodeException>().having(
            (e) => e.code,
            'code',
            'encode_failed',
          ),
        ),
      );
      expect(calls, hasLength(1));
    });
  });

  test('custom qualityLadder is honored', () async {
    final fitting = _buildVp8x(width: width, height: height, alpha: true);
    setHandlerByQuality({77: fitting});

    final result = await buildEncoder().encode(
      rgba,
      width: width,
      height: height,
      maxBytes: maxBytes,
      qualityLadder: const [77],
    );

    expect(result.quality, 77);
    expect(calls, hasLength(1));
    expect(calls.single.arguments['quality'], 77);
  });
}
