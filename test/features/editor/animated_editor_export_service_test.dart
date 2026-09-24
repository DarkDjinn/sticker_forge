// Tests for AnimatedEditorExportService.renderAndSave: per-frame RGBA
// render → animated encode → overwrite the same sticker file / upsert
// projectJson. Encoder and static export are handwritten fakes; PackDao
// and FileStorageService are real (in-memory Drift + temp directory).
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
import 'package:sticker_forge/features/editor/animated_editor_export_service.dart';
import 'package:sticker_forge/features/editor/animated_editor_project.dart';
import 'package:sticker_forge/features/editor/editor_export_service.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/export/animated_webp_encoder.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';

// --- Fakes -------------------------------------------------------------

/// Records every [renderRgba] call and returns a canned buffer (tiny, since
/// [FakeAnimatedWebPEncoder] does not check frame size) or throws [error].
class FakeEditorExportService extends EditorExportService {
  FakeEditorExportService({
    required super.encoder,
    required super.storage,
    required super.dao,
  });

  final List<EditorProject> projects = [];
  EditorExportException? error;

  @override
  Future<Uint8List> renderRgba(
    String packIdentifier,
    String stickerId,
    EditorProject project,
  ) async {
    projects.add(project);
    final failure = error;
    if (failure != null) throw failure;
    return Uint8List.fromList([projects.length, 0, 0, 255]);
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

AnimatedEditorProject _sampleProject({int frameCount = 3}) {
  return AnimatedEditorProject(
    durationsMs: List.generate(frameCount, (i) => 80 + i * 20),
    frames: List.generate(
      frameCount,
      (i) => FrameEditState(sourceImageName: animatedFrameAssetName(i)),
    ),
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
  const stickerId = 'sticker-1';
  const trayPath = '/existing/tray.webp';
  const emojis = ['🎉', '✨'];
  const accessibilityText = 'sparkles';
  const sortOrder = 3;

  late AppDatabase db;
  late PackDao dao;
  late Directory tempDir;
  late FileStorageService storage;
  late FakeEditorExportService staticExport;
  late FakeAnimatedWebPEncoder encoder;
  late AnimatedEditorExportService service;

  Future<void> expectReturnedStickerMatchesDaoRow(
    Sticker returned, {
    String packIdentifier = packId,
  }) async {
    final row = (await dao.getPack(packIdentifier))!.stickers
        .singleWhere((s) => s.id == returned.id);
    expect(returned.filePath, row.filePath);
    expect(returned.projectJson, row.projectJson);
    expect(returned.emojis, row.emojis);
    expect(returned.sortOrder, row.sortOrder);
    expect(returned.updatedAt, row.updatedAt);
  }

  Future<void> createPack({
    String identifier = packId,
    String trayImagePath = trayPath,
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

  Future<String> seedSticker({
    String filePath = 'placeholder',
    String? projectJson,
    Uint8List? existingBytes,
  }) async {
    final resolvedPath = existingBytes != null
        ? await storage.saveStickerBytes(packId, stickerId, existingBytes)
        : filePath;
    await createPack(
      stickers: [
        Sticker(
          id: stickerId,
          filePath: resolvedPath,
          emojis: emojis,
          accessibilityText: accessibilityText,
          sortOrder: sortOrder,
          projectJson: projectJson,
        ),
      ],
    );
    return resolvedPath;
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dao = PackDao(db);
    tempDir = Directory.systemTemp.createTempSync(
      'animated_editor_export_test_',
    );
    storage = FileStorageService(rootProvider: () async => tempDir);
    staticExport = FakeEditorExportService(
      encoder: WebPEncoder(),
      storage: storage,
      dao: dao,
    );
    encoder = FakeAnimatedWebPEncoder();
    service = AnimatedEditorExportService(
      staticExport: staticExport,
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

  group('renderAndSave happy path', () {
    test('encodes every frame, overwrites the sticker, and upserts animated projectJson', () async {
      final originalBytes = Uint8List.fromList([1, 2, 3, 4]);
      await seedSticker(
        existingBytes: originalBytes,
        projectJson: '{"kind":"old"}',
      );
      final project = _sampleProject();
      final encodeResult = _sampleEncodeResult(
        bytes: Uint8List.fromList([7, 7, 7, 7]),
      );
      encoder.result = encodeResult;

      final sticker = await service.renderAndSave(
        packIdentifier: packId,
        stickerId: stickerId,
        project: project,
      );

      expect(staticExport.projects, hasLength(project.frames.length));
      for (var i = 0; i < project.frames.length; i++) {
        expect(
          staticExport.projects[i].sourceImageName,
          animatedFrameAssetName(i),
        );
      }

      expect(encoder.calls, hasLength(1));
      final encodeCall = encoder.calls.single;
      expect(encodeCall['frames'], hasLength(project.frames.length));
      expect(encodeCall['durationsMs'], project.durationsMs);
      expect(encodeCall['width'], StickerSpecs.stickerSidePx);
      expect(encodeCall['height'], StickerSpecs.stickerSidePx);
      expect(encodeCall['maxBytes'], StickerSpecs.maxAnimatedStickerBytes);

      expect(sticker.emojis, emojis);
      expect(sticker.accessibilityText, accessibilityText);
      expect(sticker.sortOrder, sortOrder);
      expect(sticker.projectJson, project.encode());
      expect(looksLikeAnimatedEditorProject(sticker.projectJson), isTrue);
      final decoded = AnimatedEditorProject.decode(sticker.projectJson!);
      expect(decoded.durationsMs, project.durationsMs);
      expect(decoded.frames, hasLength(project.frames.length));
      expect(await File(sticker.filePath).readAsBytes(), encodeResult.bytes);
      await expectReturnedStickerMatchesDaoRow(sticker);

      final pack = await dao.getPack(packId);
      expect(pack!.trayImagePath, trayPath);
      expect(pack.stickers, hasLength(1));
      expect(pack.stickers.single.emojis, emojis);
      expect(pack.stickers.single.sortOrder, sortOrder);
      expect(pack.stickers.single.projectJson, project.encode());
      expect(
        looksLikeAnimatedEditorProject(pack.stickers.single.projectJson),
        isTrue,
      );
      expect(
        await File(pack.stickers.single.filePath).readAsBytes(),
        encodeResult.bytes,
      );
    });

    test(
      'trimmed project encodes the slice and persists the full document',
      () async {
        await seedSticker(existingBytes: Uint8List.fromList([1, 2, 3, 4]));
        final project = AnimatedEditorProject(
          durationsMs: const [100, 100, 100, 100],
          frames: List.generate(
            4,
            (i) => FrameEditState(sourceImageName: animatedFrameAssetName(i)),
          ),
          trimStartMs: 100,
          trimEndMs: 300,
        );
        final encodeResult = AnimatedWebpEncodeResult(
          bytes: Uint8List.fromList([8, 8, 8, 8]),
          quality: 70,
          fpsHalvings: 0,
          frameCount: 2,
        );
        encoder.result = encodeResult;

        final sticker = await service.renderAndSave(
          packIdentifier: packId,
          stickerId: stickerId,
          project: project,
        );

        expect(staticExport.projects, hasLength(2));
        expect(
          staticExport.projects[0].sourceImageName,
          animatedFrameAssetName(1),
        );
        expect(
          staticExport.projects[1].sourceImageName,
          animatedFrameAssetName(2),
        );

        expect(encoder.calls, hasLength(1));
        final encodeCall = encoder.calls.single;
        expect(encodeCall['frames'], hasLength(2));
        expect(encodeCall['durationsMs'], [100, 100]);

        expect(sticker.projectJson, project.encode());
        final decoded = AnimatedEditorProject.decode(sticker.projectJson!);
        expect(decoded.frames, hasLength(4));
        expect(decoded.durationsMs, const [100, 100, 100, 100]);
        expect(decoded.trimStartMs, 100);
        expect(decoded.trimEndMs, 300);
        await expectReturnedStickerMatchesDaoRow(sticker);
      },
    );
  });

  group('lookup failures (checked before render/encode)', () {
    test("an unknown pack throws 'pack_missing'", () async {
      await expectLater(
        service.renderAndSave(
          packIdentifier: 'does-not-exist',
          stickerId: stickerId,
          project: _sampleProject(),
        ),
        throwsA(
          isA<AnimatedEditorExportException>()
              .having((e) => e.code, 'code', 'pack_missing')
              .having(
                (e) => e.message,
                'message',
                "That pack isn't there anymore — go back and pick another pack",
              ),
        ),
      );
      expect(staticExport.projects, isEmpty);
      expect(encoder.calls, isEmpty);
    });

    test("a missing sticker throws 'sticker_missing'", () async {
      await createPack();

      await expectLater(
        service.renderAndSave(
          packIdentifier: packId,
          stickerId: stickerId,
          project: _sampleProject(),
        ),
        throwsA(
          isA<AnimatedEditorExportException>()
              .having((e) => e.code, 'code', 'sticker_missing')
              .having(
                (e) => e.message,
                'message',
                "That sticker isn't in this pack anymore",
              ),
        ),
      );
      expect(staticExport.projects, isEmpty);
      expect(encoder.calls, isEmpty);
    });
  });

  group('render/encode failures pass through as AnimatedEditorExportException', () {
    test("encoder 'too_large' surfaces with code and message intact", () async {
      await seedSticker(existingBytes: Uint8List.fromList([1, 2, 3, 4]));
      encoder.error = const AnimatedWebpEncodeException(
        'too_large',
        'Over 500 KB even at lowest quality — shorten the animation or '
            'reduce detail',
      );

      await expectLater(
        service.renderAndSave(
          packIdentifier: packId,
          stickerId: stickerId,
          project: _sampleProject(),
        ),
        throwsA(
          isA<AnimatedEditorExportException>()
              .having((e) => e.code, 'code', 'too_large')
              .having(
                (e) => e.message,
                'message',
                'Over 500 KB even at lowest quality — shorten the animation '
                    'or reduce detail',
              ),
        ),
      );

      expect(encoder.calls, hasLength(1));
      final pack = await dao.getPack(packId);
      expect(pack!.stickers.single.projectJson, isNull);
      expect(pack.stickers.single.emojis, emojis);
      expect(pack.stickers.single.sortOrder, sortOrder);
    });

    test(
      'EditorExportException from renderRgba is wrapped; encode is not called',
      () async {
        await seedSticker();
        staticExport.error = const EditorExportException(
          'empty_sticker',
          'This sticker is empty — restore some of the image first',
        );

        await expectLater(
          service.renderAndSave(
            packIdentifier: packId,
            stickerId: stickerId,
            project: _sampleProject(),
          ),
          throwsA(
            isA<AnimatedEditorExportException>()
                .having((e) => e.code, 'code', 'empty_sticker')
                .having(
                  (e) => e.message,
                  'message',
                  'This sticker is empty — restore some of the image first',
                ),
          ),
        );
        expect(encoder.calls, isEmpty);
      },
    );
  });
}
