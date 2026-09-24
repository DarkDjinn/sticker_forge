// Tests for AnimatedStickerImportService: pack validation -> extract ->
// encode -> save -> DB, plus the failure codes and the auto-generated tray.
//
// AnimatedFrameExtractor, AnimatedWebPEncoder, and StickerImportService are
// exercised through handwritten fakes (subclasses overriding their single
// entry point) rather than mocked platform channels, since none of their
// internals are under test here — only the orchestration in
// AnimatedStickerImportService is. FileStorageService and PackDao are the
// real concrete classes, same as sticker_import_service_test.dart, backed by
// a temp directory and an in-memory Drift database.
//
// Plain test() bodies on purpose: these await real file and database I/O,
// which hangs under the fake-async clock inside testWidgets.

import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/export/animated_frame_extractor.dart';
import 'package:sticker_forge/features/export/animated_sticker_import_service.dart';
import 'package:sticker_forge/features/export/animated_webp_encoder.dart';
import 'package:sticker_forge/features/export/sticker_import_service.dart';
import 'package:sticker_forge/features/export/video_frame_extractor.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';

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

/// Records every [extractFromPath] call and returns a canned [result] or
/// throws a canned [error]; the native channel is never touched.
class FakeVideoFrameExtractor extends VideoFrameExtractor {
  FakeVideoFrameExtractor()
    : super(channel: const MethodChannel('fake.video.frames'));

  final List<String> calls = [];
  VideoExtractResult? result;
  VideoExtractException? error;

  @override
  Future<VideoExtractResult> extractFromPath(
    String path, {
    int side = StickerSpecs.stickerSidePx,
    int maxDurationMs = StickerSpecs.maxAnimationTotalMs,
    int intervalMs = VideoFrameExtractor.defaultIntervalMs,
    int maxFrames = AnimatedFrameExtractor.defaultMaxFrames,
  }) async {
    calls.add(path);
    final failure = error;
    if (failure != null) throw failure;
    return result!;
  }
}

/// Records every [renderTrayBytes] call and returns canned [trayBytes] or
/// throws a canned [error]; the real dart:ui decode/render pipeline never
/// runs. Saving the returned bytes (and updating the pack row) is the
/// caller's job — that's the whole point of this split, so a tray failure
/// here happens before any sticker persistence.
class FakeStaticImportService extends StickerImportService {
  FakeStaticImportService({
    required super.encoder,
    required super.storage,
    required super.dao,
  });

  final List<Uint8List> trayBytesCalls = [];
  Uint8List? trayBytes;
  StickerImportException? error;

  @override
  Future<Uint8List> renderTrayBytes({required Uint8List imageBytes}) async {
    trayBytesCalls.add(imageBytes);
    final failure = error;
    if (failure != null) throw failure;
    return trayBytes!;
  }
}

// --- Test fixtures -------------------------------------------------------

ExtractedAnimation _sampleAnimation({int frameCount = 3}) {
  return ExtractedAnimation(
    frames: List.generate(
      frameCount,
      (i) => Uint8List.fromList([i, i, i, 255]),
    ),
    durationsMs: List.generate(frameCount, (i) => 100 + i),
    sourceFrameCount: frameCount,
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

  const packId = 'pack-1';

  late AppDatabase db;
  late PackDao dao;
  late Directory tempDir;
  late FileStorageService storage;
  late FakeAnimatedFrameExtractor extractor;
  late FakeAnimatedWebPEncoder encoder;
  late FakeVideoFrameExtractor videoExtractor;
  late FakeStaticImportService staticImport;
  late AnimatedStickerImportService service;

  Future<void> createPack({
    String identifier = packId,
    String trayImagePath = '',
    bool isAnimated = true,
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
        imageDataVersion: 1,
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
      'animated_sticker_import_test_',
    );
    storage = FileStorageService(rootProvider: () async => tempDir);
    extractor = FakeAnimatedFrameExtractor();
    encoder = FakeAnimatedWebPEncoder();
    videoExtractor = FakeVideoFrameExtractor();
    staticImport = FakeStaticImportService(
      encoder: WebPEncoder(),
      storage: storage,
      dao: dao,
    );
    service = AnimatedStickerImportService(
      extractor: extractor,
      encoder: encoder,
      storage: storage,
      dao: dao,
      staticImport: staticImport,
      videoExtractor: videoExtractor,
    );
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('importAnimatedImageAsSticker happy path', () {
    test('persists the encoded sticker and auto-generates the tray from the original bytes', () async {
      await createPack();
      final animation = _sampleAnimation();
      final encodeResult = _sampleEncodeResult();
      extractor.result = animation;
      encoder.result = encodeResult;
      final trayBytes = Uint8List.fromList([5, 5, 5, 5]);
      staticImport.trayBytes = trayBytes;
      final imageBytes = Uint8List.fromList([1, 2, 3, 4]);

      final sticker = await service.importAnimatedImageAsSticker(
        packIdentifier: packId,
        imageBytes: imageBytes,
      );

      expect(sticker.sortOrder, 0);
      expect(sticker.emojis, ['🙂']);
      expect(sticker.accessibilityText, isNull);
      expect(sticker.projectJson, isNull);
      expect(await File(sticker.filePath).readAsBytes(), encodeResult.bytes);

      // The extractor saw the original bytes untouched.
      expect(extractor.calls, [imageBytes]);

      // The encoder received exactly the extractor's frames/durations, the
      // 512x512 sticker canvas, and the 500 KB animated cap.
      expect(encoder.calls, hasLength(1));
      final encodeCall = encoder.calls.single;
      expect(encodeCall['frames'], same(animation.frames));
      expect(encodeCall['durationsMs'], same(animation.durationsMs));
      expect(encodeCall['width'], StickerSpecs.stickerSidePx);
      expect(encodeCall['height'], StickerSpecs.stickerSidePx);
      expect(encodeCall['maxBytes'], 500 * 1024);

      // The tray was rendered from the original (not re-encoded) bytes,
      // then saved and persisted onto the pack row.
      expect(staticImport.trayBytesCalls, [imageBytes]);

      final pack = await dao.getPack(packId);
      expect(pack!.stickers, hasLength(1));
      expect(pack.stickers.single.id, sticker.id);
      expect(pack.stickers.single.filePath, sticker.filePath);
      expect(pack.trayImagePath, isNotEmpty);
      expect(await File(pack.trayImagePath).readAsBytes(), trayBytes);
    });

    test('second import appends at sortOrder 1', () async {
      await createPack(
        trayImagePath: '/existing/tray.webp',
        stickers: [
          const Sticker(
            id: 'existing-0',
            filePath: '/tmp/existing-0.webp',
            emojis: ['🙂'],
            sortOrder: 0,
          ),
        ],
      );
      extractor.result = _sampleAnimation();
      encoder.result = _sampleEncodeResult();

      final sticker = await service.importAnimatedImageAsSticker(
        packIdentifier: packId,
        imageBytes: Uint8List.fromList([1]),
      );

      expect(sticker.sortOrder, 1);
      final pack = await dao.getPack(packId);
      expect(pack!.stickers, hasLength(2));
    });
  });

  group('tray generation is conditional', () {
    test('tray is skipped when the pack already has one', () async {
      await createPack(trayImagePath: '/existing/tray.webp');
      extractor.result = _sampleAnimation();
      encoder.result = _sampleEncodeResult();

      await service.importAnimatedImageAsSticker(
        packIdentifier: packId,
        imageBytes: Uint8List.fromList([1]),
      );

      expect(staticImport.trayBytesCalls, isEmpty);
      final pack = await dao.getPack(packId);
      expect(pack!.trayImagePath, '/existing/tray.webp');
    });

    test('tray is skipped when autoGenerateTrayIfMissing is false', () async {
      await createPack();
      extractor.result = _sampleAnimation();
      encoder.result = _sampleEncodeResult();

      await service.importAnimatedImageAsSticker(
        packIdentifier: packId,
        imageBytes: Uint8List.fromList([1]),
        autoGenerateTrayIfMissing: false,
      );

      expect(staticImport.trayBytesCalls, isEmpty);
      final pack = await dao.getPack(packId);
      expect(pack!.trayImagePath, isEmpty);
    });
  });

  group('pack validation failures (checked before extractor/encoder run)', () {
    test("an unknown pack throws 'pack_missing'", () async {
      await expectLater(
        service.importAnimatedImageAsSticker(
          packIdentifier: 'does-not-exist',
          imageBytes: Uint8List.fromList([1]),
        ),
        throwsA(
          isA<AnimatedStickerImportException>().having(
            (e) => e.code,
            'code',
            'pack_missing',
          ),
        ),
      );
      expect(extractor.calls, isEmpty);
      expect(encoder.calls, isEmpty);
    });

    test("a pack holding 30 stickers throws 'pack_full'", () async {
      await createPack(
        stickers: List.generate(
          StickerSpecs.maxStickersPerPack,
          (i) => Sticker(
            id: 'existing-$i',
            filePath: '/tmp/existing-$i.webp',
            emojis: const ['🙂'],
            sortOrder: i,
          ),
        ),
      );

      await expectLater(
        service.importAnimatedImageAsSticker(
          packIdentifier: packId,
          imageBytes: Uint8List.fromList([1]),
        ),
        throwsA(
          isA<AnimatedStickerImportException>()
              .having((e) => e.code, 'code', 'pack_full')
              .having(
                (e) => e.message,
                'message',
                'This pack is full — remove a sticker to add another',
              ),
        ),
      );
      expect(extractor.calls, isEmpty);
      expect(encoder.calls, isEmpty);
    });

    test("a static pack throws 'pack_not_animated'", () async {
      await createPack(isAnimated: false);

      await expectLater(
        service.importAnimatedImageAsSticker(
          packIdentifier: packId,
          imageBytes: Uint8List.fromList([1]),
        ),
        throwsA(
          isA<AnimatedStickerImportException>()
              .having((e) => e.code, 'code', 'pack_not_animated')
              .having(
                (e) => e.message,
                'message',
                'This pack holds still stickers — animated ones need an animated pack',
              ),
        ),
      );
      expect(extractor.calls, isEmpty);
      expect(encoder.calls, isEmpty);
    });
  });

  group('extractor/encoder failures pass through untouched', () {
    test("extractor 'not_animated' passes through with code and message intact; nothing persisted", () async {
      await createPack();
      extractor.error = const AnimatedExtractException(
        'not_animated',
        "That image isn't animated — import it as a regular sticker",
      );

      await expectLater(
        service.importAnimatedImageAsSticker(
          packIdentifier: packId,
          imageBytes: Uint8List.fromList([1]),
        ),
        throwsA(
          isA<AnimatedStickerImportException>()
              .having((e) => e.code, 'code', 'not_animated')
              .having(
                (e) => e.message,
                'message',
                "That image isn't animated — import it as a regular sticker",
              ),
        ),
      );

      expect(encoder.calls, isEmpty);
      final pack = await dao.getPack(packId);
      expect(pack!.stickers, isEmpty);
      expect(pack.imageDataVersion, 1);
      expect(Directory('${tempDir.path}/packs/$packId').existsSync(), isFalse);
    });

    test("encoder 'too_large' passes through with code and message intact; nothing persisted", () async {
      await createPack();
      extractor.result = _sampleAnimation();
      encoder.error = const AnimatedWebpEncodeException(
        'too_large',
        'Over 500 KB even at lowest quality — shorten the animation or '
            'reduce detail',
      );

      await expectLater(
        service.importAnimatedImageAsSticker(
          packIdentifier: packId,
          imageBytes: Uint8List.fromList([1]),
        ),
        throwsA(
          isA<AnimatedStickerImportException>()
              .having((e) => e.code, 'code', 'too_large')
              .having(
                (e) => e.message,
                'message',
                'Over 500 KB even at lowest quality — shorten the animation '
                    'or reduce detail',
              ),
        ),
      );

      final pack = await dao.getPack(packId);
      expect(pack!.stickers, isEmpty);
      expect(pack.imageDataVersion, 1);
      expect(Directory('${tempDir.path}/packs/$packId').existsSync(), isFalse);
    });
  });

  group('importVideoAsSticker happy path', () {
    test('encodes extracted frames, saves the sticker, and trays from traySourceBytes', () async {
      await createPack();
      final animation = _sampleAnimation();
      final encodeResult = _sampleEncodeResult();
      final trayBytes = Uint8List.fromList([7, 7, 7, 7]);
      videoExtractor.result = VideoExtractResult(
        animation: animation,
        traySourceBytes: trayBytes,
      );
      encoder.result = encodeResult;
      final renderedTrayBytes = Uint8List.fromList([6, 6, 6, 6]);
      staticImport.trayBytes = renderedTrayBytes;
      const videoPath = '/tmp/clip.mp4';

      final sticker = await service.importVideoAsSticker(
        packIdentifier: packId,
        videoPath: videoPath,
      );

      expect(sticker.sortOrder, 0);
      expect(sticker.emojis, ['🙂']);
      expect(await File(sticker.filePath).readAsBytes(), encodeResult.bytes);

      expect(videoExtractor.calls, [videoPath]);
      expect(encoder.calls, hasLength(1));
      final encodeCall = encoder.calls.single;
      expect(encodeCall['frames'], same(animation.frames));
      expect(encodeCall['durationsMs'], same(animation.durationsMs));
      expect(encodeCall['width'], StickerSpecs.stickerSidePx);
      expect(encodeCall['height'], StickerSpecs.stickerSidePx);
      expect(encodeCall['maxBytes'], 500 * 1024);

      expect(staticImport.trayBytesCalls, [trayBytes]);

      final pack = await dao.getPack(packId);
      expect(pack!.stickers, hasLength(1));
      expect(pack.stickers.single.id, sticker.id);
      expect(pack.trayImagePath, isNotEmpty);
      expect(await File(pack.trayImagePath).readAsBytes(), renderedTrayBytes);
    });

    test('tray is skipped when the pack already has one', () async {
      await createPack(trayImagePath: '/existing/tray.webp');
      videoExtractor.result = VideoExtractResult(
        animation: _sampleAnimation(),
        traySourceBytes: Uint8List.fromList([7]),
      );
      encoder.result = _sampleEncodeResult();

      await service.importVideoAsSticker(
        packIdentifier: packId,
        videoPath: '/tmp/clip.mp4',
      );

      expect(staticImport.trayBytesCalls, isEmpty);
      final pack = await dao.getPack(packId);
      expect(pack!.trayImagePath, '/existing/tray.webp');
    });
  });

  group('importVideoAsSticker failures', () {
    test("a missing extractor throws 'unsupported' without touching extract/encode", () async {
      final noVideo = AnimatedStickerImportService(
        extractor: extractor,
        encoder: encoder,
        storage: storage,
        dao: dao,
        staticImport: staticImport,
      );

      await expectLater(
        noVideo.importVideoAsSticker(
          packIdentifier: packId,
          videoPath: '/tmp/clip.mp4',
        ),
        throwsA(
          isA<AnimatedStickerImportException>()
              .having((e) => e.code, 'code', 'unsupported')
              .having(
                (e) => e.message,
                'message',
                "Video stickers aren't available on this device",
              ),
        ),
      );
      expect(videoExtractor.calls, isEmpty);
      expect(encoder.calls, isEmpty);
    });

    test('VideoExtractException becomes AnimatedStickerImportException; nothing persisted', () async {
      await createPack();
      videoExtractor.error = const VideoExtractException(
        'unreadable_video',
        "Couldn't read that video — try a different clip",
      );

      await expectLater(
        service.importVideoAsSticker(
          packIdentifier: packId,
          videoPath: '/tmp/clip.mp4',
        ),
        throwsA(
          isA<AnimatedStickerImportException>()
              .having((e) => e.code, 'code', 'unreadable_video')
              .having(
                (e) => e.message,
                'message',
                "Couldn't read that video — try a different clip",
              ),
        ),
      );

      expect(encoder.calls, isEmpty);
      final pack = await dao.getPack(packId);
      expect(pack!.stickers, isEmpty);
      expect(pack.imageDataVersion, 1);
      expect(Directory('${tempDir.path}/packs/$packId').existsSync(), isFalse);
    });
  });

  group('tray failure', () {
    test('surfaces as AnimatedStickerImportException, and nothing is persisted '
        '— the tray is encoded before the sticker file or row exist', () async {
      await createPack();
      extractor.result = _sampleAnimation();
      encoder.result = _sampleEncodeResult();
      staticImport.error = const StickerImportException(
        'unreadable_image',
        "Couldn't read that image — try a different photo",
      );

      await expectLater(
        service.importAnimatedImageAsSticker(
          packIdentifier: packId,
          imageBytes: Uint8List.fromList([1]),
        ),
        throwsA(
          isA<AnimatedStickerImportException>()
              .having((e) => e.code, 'code', 'unreadable_image')
              .having(
                (e) => e.message,
                'message',
                "Couldn't read that image — try a different photo",
              ),
        ),
      );

      // The tray is now rendered/encoded (step where StickerImportService
      // failed here) BEFORE the sticker file/row are written, so the
      // failure leaves nothing behind: no sticker row, no pack directory
      // on disk.
      final pack = await dao.getPack(packId);
      expect(pack!.stickers, isEmpty);
      expect(pack.trayImagePath, isEmpty);
      expect(pack.imageDataVersion, 1);
      expect(Directory('${tempDir.path}/packs/$packId').existsSync(), isFalse);
    });

    test('importVideoAsSticker: tray failure surfaces before the sticker is '
        'persisted', () async {
      await createPack();
      videoExtractor.result = VideoExtractResult(
        animation: _sampleAnimation(),
        traySourceBytes: Uint8List.fromList([7]),
      );
      encoder.result = _sampleEncodeResult();
      staticImport.error = const StickerImportException(
        'too_large',
        'Over 50 KB even at lowest quality',
      );

      await expectLater(
        service.importVideoAsSticker(
          packIdentifier: packId,
          videoPath: '/tmp/clip.mp4',
        ),
        throwsA(
          isA<AnimatedStickerImportException>().having(
            (e) => e.code,
            'code',
            'too_large',
          ),
        ),
      );

      final pack = await dao.getPack(packId);
      expect(pack!.stickers, isEmpty);
      expect(pack.trayImagePath, isEmpty);
      expect(Directory('${tempDir.path}/packs/$packId').existsSync(), isFalse);
    });
  });
}
