// Tests for sliceExtractedAnimation and AnimatedStickerTrimService.retrim.
//
// AnimatedFrameExtractor and AnimatedWebPEncoder are handwritten fakes
// (copied from animated_sticker_import_service_test.dart) so the real
// decode/encode pipeline never runs. FileStorageService and PackDao are
// the real concrete classes, backed by a temp directory and an in-memory
// Drift database.
//
// Plain test() bodies on purpose: these await real file and database I/O,
// which hangs under the fake-async clock inside testWidgets.

import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/export/animated_frame_extractor.dart';
import 'package:sticker_forge/features/export/animated_sticker_trim_service.dart';
import 'package:sticker_forge/features/export/animated_webp_encoder.dart';

// --- Fakes -------------------------------------------------------------

/// Records every [extract] call and returns a canned [result] or throws a
/// canned [error]; the real decode/render pipeline never runs.
class FakeAnimatedFrameExtractor extends AnimatedFrameExtractor {
  final List<Uint8List> calls = [];
  ExtractedAnimation? result;
  AnimatedExtractException? error;

  @override
  Future<ExtractedAnimation> extract(
    Uint8List bytes, {
    int side = StickerSpecs.stickerSidePx,
    int maxFrames = AnimatedFrameExtractor.defaultMaxFrames,
  }) async {
    calls.add(bytes);
    final failure = error;
    if (failure != null) throw failure;
    return result!;
  }
}

/// Records every [encode] call (frames/dimensions/durations/maxBytes) and
/// returns a canned [result] or throws a canned [error]; no platform channel
/// is touched.
class FakeAnimatedWebPEncoder extends AnimatedWebPEncoder {
  final List<Map<String, Object?>> calls = [];
  AnimatedWebpEncodeResult? result;
  AnimatedWebpEncodeException? error;

  @override
  Future<AnimatedWebpEncodeResult> encode(
    List<Uint8List> frames, {
    required int width,
    required int height,
    required List<int> durationsMs,
    int maxBytes = StickerSpecs.maxAnimatedStickerBytes,
    List<double> qualityLadder = AnimatedWebPEncoder.defaultQualityLadder,
  }) async {
    calls.add({
      'frames': frames,
      'width': width,
      'height': height,
      'durationsMs': durationsMs,
      'maxBytes': maxBytes,
    });
    final failure = error;
    if (failure != null) throw failure;
    return result!;
  }
}

// --- Test fixtures -------------------------------------------------------

ExtractedAnimation _animationWithDurations(List<int> durationsMs) {
  return ExtractedAnimation(
    frames: List.generate(
      durationsMs.length,
      (i) => Uint8List.fromList([i, i, i, 255]),
    ),
    durationsMs: durationsMs,
    sourceFrameCount: durationsMs.length,
    wasTrimmed: false,
  );
}

AnimatedWebpEncodeResult _sampleEncodeResult({Uint8List? bytes}) {
  return AnimatedWebpEncodeResult(
    bytes: bytes ?? Uint8List.fromList([9, 9, 9, 9]),
    quality: 70,
    fpsHalvings: 0,
    frameCount: 3,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sliceExtractedAnimation', () {
    final source = _animationWithDurations([100, 100, 100]);

    test('keeps overlapping frames with overlap durations', () {
      final sliced = sliceExtractedAnimation(
        source,
        startMs: 50,
        endMs: 250,
      );

      expect(sliced.durationsMs, [50, 100, 50]);
      expect(sliced.frames, hasLength(3));
      expect(sliced.frames[0], same(source.frames[0]));
      expect(sliced.frames[1], same(source.frames[1]));
      expect(sliced.frames[2], same(source.frames[2]));
      expect(sliced.sourceFrameCount, source.sourceFrameCount);
      expect(sliced.wasTrimmed, isTrue);
    });

    test("a single surviving frame throws 'trim_too_short'", () {
      expect(
        () => sliceExtractedAnimation(source, startMs: 0, endMs: 100),
        throwsA(
          isA<AnimatedStickerTrimException>()
              .having((e) => e.code, 'code', 'trim_too_short')
              .having(
                (e) => e.message,
                'message',
                'That trim is too short — leave at least two frames',
              ),
        ),
      );
    });

    test("an inverted range throws 'trim_empty'", () {
      expect(
        () => sliceExtractedAnimation(source, startMs: 200, endMs: 100),
        throwsA(
          isA<AnimatedStickerTrimException>()
              .having((e) => e.code, 'code', 'trim_empty')
              .having(
                (e) => e.message,
                'message',
                'Pick a start before the end',
              ),
        ),
      );
    });
  });

  group('retrimAnimatedSticker', () {
    const packId = 'pack-1';
    const stickerId = 'sticker-1';
    const trayPath = '/existing/tray.webp';

    late AppDatabase db;
    late PackDao dao;
    late Directory tempDir;
    late FileStorageService storage;
    late FakeAnimatedFrameExtractor extractor;
    late FakeAnimatedWebPEncoder encoder;
    late AnimatedStickerTrimService service;

    Future<void> createPack({
      String identifier = packId,
      String trayImagePath = trayPath,
      bool isAnimated = true,
      int imageDataVersion = 1,
      List<Sticker> stickers = const [],
    }) {
      final now = DateTime.utc(2026, 1, 1, 12);
      return dao.createPack(
        StickerPack(
          identifier: identifier,
          name: 'My Pack',
          publisher: 'Me',
          trayImagePath: trayImagePath,
          isAnimated: isAnimated,
          imageDataVersion: imageDataVersion,
          createdAt: now,
          updatedAt: now,
          stickers: stickers,
        ),
      );
    }

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      dao = PackDao(db);
      tempDir = Directory.systemTemp.createTempSync(
        'animated_sticker_trim_test_',
      );
      storage = FileStorageService(rootProvider: () async => tempDir);
      extractor = FakeAnimatedFrameExtractor();
      encoder = FakeAnimatedWebPEncoder();
      service = AnimatedStickerTrimService(
        extractor: extractor,
        encoder: encoder,
        storage: storage,
        dao: dao,
      );
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'overwrites the same sticker with sliced durations and bumps imageDataVersion',
      () async {
        final originalBytes = Uint8List.fromList([1, 2, 3, 4]);
        final filePath = await storage.saveStickerBytes(
          packId,
          stickerId,
          originalBytes,
        );
        const emojis = ['🎉', '✨'];
        const accessibilityText = 'sparkles';
        const sortOrder = 3;
        const projectJson = '{"layers":[]}';
        await createPack(
          stickers: [
            const Sticker(
              id: stickerId,
              filePath: 'placeholder',
              emojis: emojis,
              accessibilityText: accessibilityText,
              sortOrder: sortOrder,
              projectJson: projectJson,
            ).copyWith(filePath: filePath),
          ],
        );

        final extracted = _animationWithDurations([100, 100, 100]);
        final encodeResult = _sampleEncodeResult(
          bytes: Uint8List.fromList([7, 7, 7, 7]),
        );
        extractor.result = extracted;
        encoder.result = encodeResult;

        final sticker = await service.retrimAnimatedSticker(
          packIdentifier: packId,
          stickerId: stickerId,
          startMs: 50,
          endMs: 250,
        );

        expect(sticker.id, stickerId);
        expect(sticker.emojis, emojis);
        expect(sticker.accessibilityText, accessibilityText);
        expect(sticker.sortOrder, sortOrder);
        expect(sticker.projectJson, projectJson);
        expect(await File(sticker.filePath).readAsBytes(), encodeResult.bytes);

        expect(extractor.calls, [originalBytes]);
        expect(encoder.calls, hasLength(1));
        final encodeCall = encoder.calls.single;
        expect(encodeCall['durationsMs'], [50, 100, 50]);
        expect(encodeCall['width'], StickerSpecs.stickerSidePx);
        expect(encodeCall['height'], StickerSpecs.stickerSidePx);
        expect(encodeCall['maxBytes'], StickerSpecs.maxAnimatedStickerBytes);

        final pack = await dao.getPack(packId);
        expect(pack!.imageDataVersion, 2);
        expect(pack.trayImagePath, trayPath);
        expect(pack.stickers, hasLength(1));
        expect(pack.stickers.single.id, stickerId);
        expect(pack.stickers.single.emojis, emojis);
        expect(pack.stickers.single.accessibilityText, accessibilityText);
        expect(pack.stickers.single.sortOrder, sortOrder);
        expect(pack.stickers.single.projectJson, projectJson);
        expect(pack.stickers.single.filePath, sticker.filePath);
      },
    );

    test("an unknown pack throws 'pack_missing'", () async {
      await expectLater(
        service.retrimAnimatedSticker(
          packIdentifier: 'does-not-exist',
          stickerId: stickerId,
        ),
        throwsA(
          isA<AnimatedStickerTrimException>()
              .having((e) => e.code, 'code', 'pack_missing')
              .having(
                (e) => e.message,
                'message',
                "That pack isn't there anymore — go back and pick another pack",
              ),
        ),
      );
      expect(extractor.calls, isEmpty);
      expect(encoder.calls, isEmpty);
    });

    test("a static pack throws 'pack_not_animated'", () async {
      await createPack(isAnimated: false);

      await expectLater(
        service.retrimAnimatedSticker(
          packIdentifier: packId,
          stickerId: stickerId,
        ),
        throwsA(
          isA<AnimatedStickerTrimException>()
              .having((e) => e.code, 'code', 'pack_not_animated')
              .having(
                (e) => e.message,
                'message',
                'This pack holds still stickers — animated ones need an '
                    'animated pack',
              ),
        ),
      );
      expect(extractor.calls, isEmpty);
      expect(encoder.calls, isEmpty);
    });

    test("a missing sticker throws 'sticker_missing'", () async {
      await createPack();

      await expectLater(
        service.retrimAnimatedSticker(
          packIdentifier: packId,
          stickerId: stickerId,
        ),
        throwsA(
          isA<AnimatedStickerTrimException>()
              .having((e) => e.code, 'code', 'sticker_missing')
              .having(
                (e) => e.message,
                'message',
                "That sticker isn't in this pack anymore",
              ),
        ),
      );
      expect(extractor.calls, isEmpty);
      expect(encoder.calls, isEmpty);
    });
  });
}
