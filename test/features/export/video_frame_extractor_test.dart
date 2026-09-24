// Tests for VideoFrameExtractor against a mocked platform channel.
//
// Native stills are tiny 2×2 PNGs (Dart contain-fits each onto 512×512
// straight RGBA). Plain test() bodies on purpose: dart:ui codec work hangs
// under the fake-async clock inside testWidgets. Never pumpAndSettle.

import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/export/animated_frame_extractor.dart';
import 'package:sticker_forge/features/export/video_frame_extractor.dart';

Future<Uint8List> _tinyPng({
  ui.Color color = const ui.Color(0xFFFF0000),
}) async {
  const size = 2;
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    ui.Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(VideoFrameExtractor.channelName);
  final calls = <MethodCall>[];

  void setHandler(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return handler(call);
        });
  }

  setUp(calls.clear);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'extractFromPath contain-fits two native stills onto 512 RGBA',
    () async {
      final first = await _tinyPng(color: const ui.Color(0xFFFF0000));
      final second = await _tinyPng(color: const ui.Color(0xFF00FF00));

      setHandler((call) async {
        return <String, Object>{
          'frames': [first, second],
          'durationsMs': [100, 100],
          'sourceFrameCount': 2,
          'wasTrimmed': false,
        };
      });

      final result = await VideoFrameExtractor().extractFromPath(
        '/tmp/clip.mp4',
      );

      expect(result.animation.frames.length, 2);
      expect(result.animation.frames[0].length, 512 * 512 * 4);
      expect(result.animation.frames[1].length, 512 * 512 * 4);
      expect(result.traySourceBytes, first);

      expect(calls, hasLength(1));
      expect(calls.single.method, VideoFrameExtractor.methodExtract);
      final args = calls.single.arguments as Map;
      expect(args['path'], '/tmp/clip.mp4');
      expect(args['maxDurationMs'], StickerSpecs.maxAnimationTotalMs);
      expect(args['intervalMs'], VideoFrameExtractor.defaultIntervalMs);
      expect(args['maxFrames'], AnimatedFrameExtractor.defaultMaxFrames);
    },
  );

  test('platform unreadable_video maps to VideoExtractException', () async {
    setHandler(
      (call) async => throw PlatformException(
        code: 'unreadable_video',
        message: "Couldn't read that video — try a different clip",
      ),
    );

    await expectLater(
      VideoFrameExtractor().extractFromPath('/tmp/missing.mp4'),
      throwsA(
        isA<VideoExtractException>().having(
          (e) => e.code,
          'code',
          'unreadable_video',
        ),
      ),
    );
    expect(calls, hasLength(1));
  });

  test('invalid frame bytes throw VideoExtractException', () async {
    final valid = await _tinyPng(color: const ui.Color(0xFFFF0000));
    final invalid = Uint8List.fromList([0, 1, 2, 3, 4]);

    setHandler((call) async {
      return <String, Object>{
        'frames': [valid, invalid],
        'durationsMs': [100, 100],
        'sourceFrameCount': 2,
        'wasTrimmed': false,
      };
    });

    await expectLater(
      VideoFrameExtractor().extractFromPath('/tmp/bad-frame.mp4'),
      throwsA(
        isA<VideoExtractException>().having(
          (e) => e.code,
          'code',
          'unreadable_video',
        ),
      ),
    );
  });
}
