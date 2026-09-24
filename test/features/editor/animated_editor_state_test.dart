// Tests for AnimatedEditorController: bootstrap, per-frame adjust, frame
// switch, mask refine, and save via the export service.
//
// Plain test() bodies on purpose: decoding images goes through dart:ui
// codecs, which await real native callbacks and hang under testWidgets.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/app/di.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/features/editor/animated_editor_bootstrap.dart';
import 'package:sticker_forge/features/editor/animated_editor_export_service.dart';
import 'package:sticker_forge/features/editor/animated_editor_project.dart';
import 'package:sticker_forge/features/editor/animated_editor_state.dart';
import 'package:sticker_forge/features/editor/editor_export_service.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/editor/editor_state.dart';
import 'package:sticker_forge/features/editor/mask_ops.dart';
import 'package:sticker_forge/features/editor/playback_mode.dart';
import 'package:sticker_forge/features/editor/segmentation_service.dart';
import 'package:sticker_forge/features/editor/subject_geometry.dart';
import 'package:sticker_forge/features/export/animated_frame_extractor.dart';
import 'package:sticker_forge/features/export/animated_webp_encoder.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';

class _FakeSegmentationService extends SegmentationService {
  @override
  Future<bool> get isAvailable async => false;
}

class _FakeBootstrap extends AnimatedEditorBootstrap {
  _FakeBootstrap({
    required super.storage,
    required super.dao,
    required this.project,
  }) : super(extractor: const AnimatedFrameExtractor());

  AnimatedEditorProject project;
  int loadOrCreateCalls = 0;
  String? lastExistingProjectJson;

  @override
  Future<AnimatedEditorProject> loadOrCreate({
    required String packIdentifier,
    required String stickerId,
    required Uint8List imageBytes,
    String? existingProjectJson,
    bool persistProjectJson = false,
  }) async {
    loadOrCreateCalls++;
    lastExistingProjectJson = existingProjectJson;
    return project;
  }
}

class _FakeExport extends AnimatedEditorExportService {
  _FakeExport({required FileStorageService storage, required PackDao dao})
    : this._(
        storage: storage,
        dao: dao,
        staticExport: EditorExportService(
          encoder: WebPEncoder(),
          storage: storage,
          dao: dao,
        ),
      );

  _FakeExport._({
    required FileStorageService storage,
    required PackDao dao,
    required EditorExportService staticExport,
  }) : _disk = storage,
       super(
         storage: storage,
         dao: dao,
         staticExport: staticExport,
         encoder: AnimatedWebPEncoder(),
       );

  final FileStorageService _disk;

  final calls =
      <
        ({
          String packIdentifier,
          String stickerId,
          AnimatedEditorProject project,
        })
      >[];

  static const encodedPayload = [9, 8, 7, 6, 5];

  /// Set to make the next render fail, like a too-large encode would.
  AnimatedEditorExportException? exceptionToThrow;

  @override
  Future<Sticker> renderAndSave({
    required String packIdentifier,
    required String stickerId,
    required AnimatedEditorProject project,
  }) async {
    calls.add((
      packIdentifier: packIdentifier,
      stickerId: stickerId,
      project: project,
    ));
    final failure = exceptionToThrow;
    if (failure != null) throw failure;
    final filePath = await _disk.saveStickerBytes(
      packIdentifier,
      stickerId,
      Uint8List.fromList(encodedPayload),
    );
    return Sticker(
      id: stickerId,
      filePath: filePath,
      emojis: const [],
      sortOrder: 0,
    );
  }
}

const String _packId = 'pack-1';
const String _stickerId = 'sticker-1';
const int _frameSide = 8;

Future<Uint8List> _buildPngBytes(int width, int height) {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    rgba[i * 4] = (i * 7) % 256;
    rgba[i * 4 + 1] = (i * 13) % 256;
    rgba[i * 4 + 2] = (i * 29) % 256;
    rgba[i * 4 + 3] = 255;
  }
  return encodeRgbaToPng(rgba, width, height);
}

Future<Uint8List> _maskBytesOf(ui.Image image) async {
  final byteData = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  final rgba = byteData!.buffer.asUint8List();
  final mask = Uint8List(rgba.length ~/ 4);
  for (var i = 0; i < mask.length; i++) {
    mask[i] = rgba[i * 4 + 3];
  }
  return mask;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late FileStorageService storage;
  late PackDao dao;
  late Uint8List framePng;
  late _FakeBootstrap bootstrap;
  late _FakeExport exportService;
  late AnimatedEditorProject twoFrameProject;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('sticker_forge_anim_editor_');
    db = AppDatabase(NativeDatabase.memory());
    storage = FileStorageService(rootProvider: () async => tempDir);
    dao = PackDao(db);
    framePng = await _buildPngBytes(_frameSide, _frameSide);

    twoFrameProject = AnimatedEditorProject(
      durationsMs: const [100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
      ],
    );
    bootstrap = _FakeBootstrap(
      storage: storage,
      dao: dao,
      project: twoFrameProject,
    );
    exportService = _FakeExport(storage: storage, dao: dao);

    await storage.saveEditorAssetBytes(
      _packId,
      _stickerId,
      animatedFrameAssetName(0),
      framePng,
    );
    await storage.saveEditorAssetBytes(
      _packId,
      _stickerId,
      animatedFrameAssetName(1),
      framePng,
    );

    final stickerPath = '${tempDir.path}/$_stickerId.webp';
    await File(stickerPath).writeAsBytes(const [1, 2, 3, 4]);
    await dao.createPack(
      StickerPack(
        identifier: _packId,
        name: 'Pack',
        publisher: 'Me',
        trayImagePath: '${tempDir.path}/tray.png',
        isAnimated: true,
        imageDataVersion: 1,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
        stickers: [
          Sticker(
            id: _stickerId,
            filePath: stickerPath,
            emojis: const ['😀'],
            sortOrder: 0,
          ),
        ],
      ),
    );
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  ProviderContainer buildContainer({SegmentationService? segmentation}) {
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        fileStorageServiceProvider.overrideWithValue(storage),
        segmentationServiceProvider.overrideWithValue(
          segmentation ?? _FakeSegmentationService(),
        ),
        animatedEditorBootstrapProvider.overrideWithValue(bootstrap),
        animatedEditorExportServiceProvider.overrideWithValue(exportService),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  const args = AnimatedEditorArgs(
    packIdentifier: _packId,
    stickerId: _stickerId,
  );

  AnimatedEditorSession sessionOf(ProviderContainer container) {
    return container.read(animatedEditorControllerProvider(args)).requireValue;
  }

  Future<AnimatedEditorController> openEditor(
    ProviderContainer container,
  ) async {
    final provider = animatedEditorControllerProvider(args);
    container.listen(provider, (_, _) {});
    await container.read(provider.future);
    return container.read(provider.notifier);
  }

  Future<void> seedFourFrameProject() async {
    await storage.saveEditorAssetBytes(
      _packId,
      _stickerId,
      animatedFrameAssetName(2),
      framePng,
    );
    await storage.saveEditorAssetBytes(
      _packId,
      _stickerId,
      animatedFrameAssetName(3),
      framePng,
    );
    bootstrap.project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
        FrameEditState(sourceImageName: animatedFrameAssetName(3)),
      ],
    );
  }

  Future<void> seedThreeFrameProject() async {
    await storage.saveEditorAssetBytes(
      _packId,
      _stickerId,
      animatedFrameAssetName(2),
      framePng,
    );
    bootstrap.project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
      ],
    );
  }

  Future<Uint8List> twoBlobMaskPng() async {
    final pixelCount = _frameSide * _frameSide;
    final rgba = Uint8List(pixelCount * 4);
    for (var i = 0; i < pixelCount; i++) {
      rgba[i * 4] = 255;
      rgba[i * 4 + 1] = 255;
      rgba[i * 4 + 2] = 255;
    }
    rgba[3] = 255;
    rgba[7 * 4 + 3] = 255;
    return encodeRgbaToPng(rgba, _frameSide, _frameSide);
  }

  test(
    'build with no projectJson calls loadOrCreate at frame 0 cutout',
    () async {
      final container = buildContainer();
      await openEditor(container);
      final session = sessionOf(container);

      expect(bootstrap.loadOrCreateCalls, 1);
      expect(bootstrap.lastExistingProjectJson, isNull);
      expect(session.frameIndex, 0);
      expect(session.tool, EditorTool.cutout);
      expect(session.brushMode, BrushMode.erase);
      expect(session.brushRadius, 24.0);
      expect(session.maskImage, isNull);
      expect(session.isSegmenting, isFalse);
      expect(session.project.frames, hasLength(2));
      expect(session.lastEncodedBytes, 4);
    },
  );

  test(
    'setSubjectAdjust is per-frame, undoable, and restores identity',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);

      const graded = SubjectAdjust(brightness: 0.25, contrast: 1.2);
      controller.setSubjectAdjust(graded);

      var session = sessionOf(container);
      expect(session.project.frames[0].adjust.brightness, 0.25);
      expect(session.project.frames[0].adjust.contrast, 1.2);
      expect(session.project.frames[1].adjust.isIdentity, isTrue);
      expect(session.canUndo, isTrue);

      controller.undo();
      session = sessionOf(container);
      expect(session.project.frames[0].adjust.isIdentity, isTrue);
      expect(session.project.frames[1].adjust.isIdentity, isTrue);
      expect(session.canUndo, isFalse);
      expect(session.canRedo, isTrue);
    },
  );

  test('a preview drag is one undo step; two drags are two', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    for (final brightness in [0.1, 0.2, 0.3, 0.4, 0.5]) {
      controller.previewSubjectAdjust(SubjectAdjust(brightness: brightness));
    }
    controller.endPreviewGesture();

    var session = sessionOf(container);
    expect(session.project.frames[0].adjust.brightness, 0.5);
    expect(session.isDirty, isTrue);
    expect(session.canUndo, isTrue);

    controller.previewSubjectAdjust(const SubjectAdjust(brightness: 0.9));
    controller.previewSubjectAdjust(const SubjectAdjust(brightness: 0.8));
    controller.endPreviewGesture();
    expect(sessionOf(container).project.frames[0].adjust.brightness, 0.8);

    controller.undo();
    await pumpEventQueue(times: 5);
    session = sessionOf(container);
    expect(session.project.frames[0].adjust.brightness, 0.5);
    expect(session.canUndo, isTrue);

    controller.undo();
    await pumpEventQueue(times: 5);
    session = sessionOf(container);
    expect(session.project.frames[0].adjust.isIdentity, isTrue);
    expect(session.canUndo, isFalse);
  });

  test('a preview outline drag is one undo step; two drags are two', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    final start = sessionOf(container).project.outline;
    for (final width in [10.0, 12.0, 14.0]) {
      controller.previewOutline(start.copyWith(width: width));
    }
    controller.endPreviewGesture();
    expect(sessionOf(container).project.outline.width, 14.0);

    controller.previewOutline(start.copyWith(width: 20));
    controller.endPreviewGesture();
    expect(sessionOf(container).project.outline.width, 20.0);

    controller.undo();
    await pumpEventQueue(times: 5);
    expect(sessionOf(container).project.outline.width, 14.0);

    controller.undo();
    await pumpEventQueue(times: 5);
    final session = sessionOf(container);
    expect(session.project.outline.width, start.width);
    expect(session.canUndo, isFalse);
  });

  test('a preview gesture left open does not span frames', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    controller.previewSubjectAdjust(const SubjectAdjust(brightness: 0.5));
    // No endPreviewGesture: the frame switch has to close the gesture.
    await controller.selectFrame(1);
    expect(sessionOf(container).canUndo, isFalse);

    controller.previewSubjectAdjust(const SubjectAdjust(contrast: 1.5));
    var session = sessionOf(container);
    expect(session.project.frames[1].adjust.contrast, 1.5);
    expect(session.canUndo, isTrue);

    controller.undo();
    await pumpEventQueue(times: 5);
    session = sessionOf(container);
    expect(session.project.frames[1].adjust.isIdentity, isTrue);
    expect(session.project.frames[0].adjust.brightness, 0.5);
    expect(session.canUndo, isFalse);
  });

  test('undo past an added text layer drops the stale selection', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    final id = controller.addTextLayer();
    controller.selectTextLayer(id);
    var session = sessionOf(container);
    expect(session.selectedTextLayerId, id);

    controller.undo();
    await pumpEventQueue(times: 5);
    session = sessionOf(container);
    expect(session.textLayers, isEmpty);
    expect(session.selectedTextLayerId, isNull);
    expect(session.editingTextLayerId, isNull);
  });

  test('undo on one frame does not revert other frames', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    controller.setSubjectAdjust(const SubjectAdjust(brightness: 1));
    await controller.selectFrame(1);
    controller.setSubjectAdjust(const SubjectAdjust(brightness: -1));
    await controller.selectFrame(0);
    controller.undo();

    final session = sessionOf(container);
    expect(session.project.frames[0].adjust.isIdentity, isTrue);
    expect(session.project.frames[1].adjust.brightness, -1);
  });

  test('selectFrame round-trip keeps frame 0 adjust', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    controller.setSubjectAdjust(const SubjectAdjust(saturation: 1.5));
    expect(sessionOf(container).project.frames[0].adjust.saturation, 1.5);

    await controller.selectFrame(1);
    var session = sessionOf(container);
    expect(session.frameIndex, 1);
    expect(session.project.frames[0].adjust.saturation, 1.5);
    expect(session.project.frames[1].adjust.isIdentity, isTrue);

    await controller.selectFrame(0);
    session = sessionOf(container);
    expect(session.frameIndex, 0);
    expect(session.project.frames[0].adjust.saturation, 1.5);
    expect(session.editingAdjust.saturation, 1.5);
  });

  test(
    'feather is a no-op without a mask; invert then feather is undoable',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);

      await controller.featherSelectedMask();
      var session = sessionOf(container);
      expect(session.maskImage, isNull);
      expect(session.canUndo, isFalse);

      await controller.invertSelectedMask();
      session = sessionOf(container);
      expect(session.maskImage, isNotNull);
      expect(session.canUndo, isTrue);
      final inverted = await _maskBytesOf(session.maskImage!);
      expect(inverted.every((value) => value == 0), isTrue);

      await controller.featherSelectedMask();
      session = sessionOf(container);
      expect(session.maskImage, isNotNull);
      expect(session.canUndo, isTrue);

      controller.undo();
      await pumpEventQueue(times: 5);
      session = sessionOf(container);
      expect(session.maskImage, isNotNull);
      expect(session.canUndo, isTrue);

      controller.undo();
      await pumpEventQueue(times: 5);
      session = sessionOf(container);
      expect(session.maskImage, isNull);
      expect(session.canUndo, isFalse);
    },
  );

  test('save calls renderAndSave with the current project', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    controller.setSubjectAdjust(const SubjectAdjust(brightness: 0.4));
    expect(sessionOf(container).isDirty, isTrue);

    await controller.save();

    expect(exportService.calls, hasLength(1));
    final call = exportService.calls.single;
    expect(call.packIdentifier, _packId);
    expect(call.stickerId, _stickerId);
    expect(call.project.frames[0].adjust.brightness, 0.4);
    expect(call.project.frames[1].adjust.isIdentity, isTrue);
    expect(sessionOf(container).isDirty, isFalse);
    expect(sessionOf(container).isSaving, isFalse);
    expect(sessionOf(container).lastEncodedBytes, greaterThan(0));
  });

  test('a failed save rethrows the export failure and stays dirty', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    exportService.exceptionToThrow = const AnimatedEditorExportException(
      'too_large',
      'Over 500 KB — trim it',
    );
    controller.setSubjectAdjust(const SubjectAdjust(brightness: 0.4));

    await expectLater(
      controller.save(),
      throwsA(
        isA<AnimatedEditorExportException>()
            .having((error) => error.code, 'code', 'too_large')
            .having(
              (error) => error.message,
              'message',
              'Over 500 KB — trim it',
            ),
      ),
    );

    final session = sessionOf(container);
    expect(session.isDirty, isTrue);
    expect(session.isSaving, isFalse);
    expect(exportService.calls, hasLength(1));
  });

  test(
    'togglePlayback advances after the first duration then stops in place',
    () async {
      const firstDurationMs = 50;
      bootstrap.project = AnimatedEditorProject(
        durationsMs: const [firstDurationMs, 50],
        frames: [
          FrameEditState(sourceImageName: animatedFrameAssetName(0)),
          FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        ],
      );
      final container = buildContainer();
      final controller = await openEditor(container);

      await controller.togglePlayback();
      expect(sessionOf(container).isPlaying, isTrue);
      expect(sessionOf(container).frameIndex, 0);

      await Future<void>.delayed(
        const Duration(milliseconds: firstDurationMs + 20),
      );
      await pumpEventQueue(times: 20);

      expect(sessionOf(container).isPlaying, isTrue);
      expect(sessionOf(container).frameIndex, 1);

      await controller.togglePlayback();
      expect(sessionOf(container).isPlaying, isFalse);
      expect(sessionOf(container).frameIndex, 1);
    },
  );

  test('addImageSubject appends an extra that undo removes', () async {
    final container = buildContainer();
    final controller = await openEditor(container);
    final png = await _buildPngBytes(4, 4);

    final id = await controller.addImageSubject(png);
    var session = sessionOf(container);
    expect(session.project.imageSubjects, hasLength(1));
    expect(session.project.imageSubjects.single.id, id);
    expect(
      session.project.imageSubjects.single.sourceImageName,
      'subject_$id.png',
    );
    expect(session.selectedImageSubjectId, id);
    expect(session.tool, EditorTool.transform);
    expect(session.isDirty, isTrue);
    expect(session.extraSubjects, hasLength(1));

    controller.undo();
    session = sessionOf(container);
    expect(session.project.imageSubjects, isEmpty);
    expect(session.extraSubjects, isEmpty);
    expect(session.selectedImageSubjectId, isNull);
  });

  test('setSubjectTransform on frame 0 writes the inherited default', () async {
    final container = buildContainer();
    final controller = await openEditor(container);
    final png = await _buildPngBytes(4, 4);
    final id = await controller.addImageSubject(png);

    controller.selectImageSubject(null);
    final canUndoBefore = sessionOf(container).canUndo;
    controller.setSubjectTransform(const LayerTransform(scale: 2));
    var session = sessionOf(container);
    expect(session.canUndo, canUndoBefore);
    expect(session.project.imageSubjects.single.transform.scale, 1.0);
    expect(session.project.imageSubjects.single.id, id);

    controller.selectImageSubject(id);
    const moved = LayerTransform(scale: 2, offset: ui.Offset(10, 20));
    controller.setSubjectTransform(moved);
    session = sessionOf(container);
    expect(session.project.imageSubjects.single.transform, moved);
    expect(session.project.frames[0].extraPlacements.containsKey(id), isFalse);
    expect(session.project.frames[1].extraPlacements.containsKey(id), isFalse);
    expect(session.extraSubjects.single.subject.transform, moved);

    await controller.selectFrame(1);
    session = sessionOf(container);
    expect(session.extraSubjects.single.subject.transform, moved);
    expect(session.project.imageSubjects.single.transform, moved);
    expect(session.project.frames[1].extraPlacements.containsKey(id), isFalse);

    await controller.selectFrame(0);
    session = sessionOf(container);
    expect(session.extraSubjects.single.subject.transform, moved);

    controller.undo();
    session = sessionOf(container);
    expect(session.project.imageSubjects.single.transform.scale, 1.0);
    expect(session.extraSubjects.single.subject.transform.scale, 1.0);
    expect(session.project.frames[0].extraPlacements.containsKey(id), isFalse);
    expect(session.project.imageSubjects, hasLength(1));
    expect(session.project.frames[1].extraPlacements.containsKey(id), isFalse);
  });

  test(
    'setSubjectTransform on a later frame does not change the default',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);
      final png = await _buildPngBytes(4, 4);
      final id = await controller.addImageSubject(png);
      const moved = LayerTransform(scale: 2, offset: ui.Offset(10, 20));
      controller.setSubjectTransform(moved);

      await controller.selectFrame(1);
      const local = LayerTransform(scale: 3, offset: ui.Offset(1, 2));
      controller.setSubjectTransform(local);

      var session = sessionOf(container);
      expect(session.project.frames[1].extraPlacements[id]!.transform, local);
      expect(session.project.frames[1].extraPlacements[id]!.visible, isTrue);
      expect(
        session.project.frames[1].extraPlacements[id]!.maskOverridden,
        isFalse,
      );
      expect(session.project.imageSubjects.single.transform, moved);
      expect(
        session.project.frames[0].extraPlacements.containsKey(id),
        isFalse,
      );
      expect(session.extraSubjects.single.subject.transform, local);

      await controller.selectFrame(0);
      session = sessionOf(container);
      expect(session.extraSubjects.single.subject.transform, moved);
      expect(session.project.imageSubjects.single.transform, moved);
      expect(session.project.frames[1].extraPlacements[id]!.transform, local);
    },
  );

  test('addDrawStroke writes onto the current frame only', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    controller.clearDrawStrokes();
    expect(sessionOf(container).canUndo, isFalse);
    expect(sessionOf(container).project.frames[0].drawStrokes, isNull);

    const stroke = DrawStroke(
      id: 's1',
      kind: DrawBrushKind.pen,
      colorArgb: 0xFFFF0000,
      width: 4,
      points: [10.0, 10.0, 20.0, 20.0],
    );
    controller.addDrawStroke(stroke);

    var session = sessionOf(container);
    expect(session.project.frames[0].drawStrokes, hasLength(1));
    expect(session.project.frames[0].drawStrokes!.single.id, 's1');
    expect(session.project.frames[1].drawStrokes, isNull);
    expect(session.project.drawStrokesOnFrame(1), hasLength(1));
    expect(session.project.drawStrokesOnFrame(1).single.id, 's1');
    expect(session.drawStrokes, hasLength(1));
    expect(session.canUndo, isTrue);

    controller.undo();
    session = sessionOf(container);
    expect(session.project.frames[0].drawStrokes, isNull);
    expect(session.project.frames[1].drawStrokes, isNull);

    controller.addDrawStroke(stroke);
    await controller.selectFrame(1);
    session = sessionOf(container);
    expect(session.drawStrokes, hasLength(1));
    expect(session.drawStrokes.single.id, 's1');
    expect(session.project.frames[1].drawStrokes, isNull);

    const second = DrawStroke(
      id: 's2',
      kind: DrawBrushKind.pen,
      colorArgb: 0xFF00FF00,
      width: 4,
      points: [30.0, 30.0, 40.0, 40.0],
    );
    controller.addDrawStroke(second);
    session = sessionOf(container);
    expect(session.project.frames[1].drawStrokes, hasLength(2));
    expect(session.project.frames[1].drawStrokes!.map((row) => row.id), [
      's1',
      's2',
    ]);
    expect(session.project.frames[0].drawStrokes, hasLength(1));
    expect(session.project.frames[0].drawStrokes!.single.id, 's1');
    expect(session.drawStrokes.map((row) => row.id), ['s1', 's2']);
  });

  test(
    'clearDrawStrokes on a later frame writes an explicit empty hold',
    () async {
      await seedThreeFrameProject();
      final container = buildContainer();
      final controller = await openEditor(container);

      const stroke = DrawStroke(
        id: 's1',
        kind: DrawBrushKind.pen,
        colorArgb: 0xFFFF0000,
        width: 4,
        points: [10.0, 10.0, 20.0, 20.0],
      );
      controller.addDrawStroke(stroke);

      await controller.selectFrame(1);
      controller.clearDrawStrokes();

      var session = sessionOf(container);
      expect(session.project.frames[1].drawStrokes, isEmpty);
      expect(session.drawStrokes, isEmpty);
      expect(session.project.drawStrokesOnFrame(2), isEmpty);
      expect(session.project.frames[2].drawStrokes, isNull);
      expect(session.project.frames[0].drawStrokes, hasLength(1));
      expect(session.project.frames[0].drawStrokes!.single.id, 's1');

      await controller.selectFrame(2);
      session = sessionOf(container);
      expect(session.drawStrokes, isEmpty);

      await controller.selectFrame(0);
      session = sessionOf(container);
      expect(session.drawStrokes, hasLength(1));
      expect(session.drawStrokes.single.id, 's1');
    },
  );

  test(
    'addTextLayer holds onto later frames; updateTextLayer copy-on-writes',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);

      final id = controller.addTextLayer();
      var session = sessionOf(container);
      expect(session.selectedTextLayerId, id);
      expect(session.editingTextLayerId, id);
      expect(session.textLayers, hasLength(1));
      expect(session.textLayers.single.id, id);
      expect(session.textLayers.single.text, 'Tap to edit');
      expect(session.textLayers.single.fontFamily, EditorFonts.families.first);
      expect(
        session.textLayers.single.transform.offset,
        const ui.Offset(
          SubjectGeometry.canvasCentre,
          SubjectGeometry.canvasCentre,
        ),
      );
      expect(session.project.frames[0].textLayers, hasLength(1));
      expect(session.project.frames[1].textLayers, isNull);
      expect(session.project.textLayersOnFrame(1).single.id, id);
      expect(session.canUndo, isTrue);

      await controller.selectFrame(1);
      session = sessionOf(container);
      expect(session.textLayers, hasLength(1));
      expect(session.textLayers.single.id, id);
      expect(session.textLayers.single.text, 'Tap to edit');
      expect(session.project.frames[1].textLayers, isNull);

      controller.updateTextLayer(
        session.textLayers.single.copyWith(text: 'Hello'),
      );
      session = sessionOf(container);
      expect(session.project.frames[1].textLayers, hasLength(1));
      expect(session.project.frames[1].textLayers!.single.text, 'Hello');
      expect(session.project.frames[0].textLayers!.single.text, 'Tap to edit');
      expect(session.textLayers.single.text, 'Hello');
      expect(session.canUndo, isTrue);
    },
  );

  test('removeTextLayer, selectTextLayer, and endEditingTextLayer match still editor', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    final id = controller.addTextLayer();
    var session = sessionOf(container);
    expect(session.selectedTextLayerId, id);
    expect(session.editingTextLayerId, id);
    expect(session.canUndo, isTrue);

    controller.selectTextLayer(null);
    session = sessionOf(container);
    expect(session.selectedTextLayerId, isNull);
    expect(session.editingTextLayerId, isNull);
    expect(session.canUndo, isTrue);

    controller.endEditingTextLayer();
    expect(sessionOf(container).editingTextLayerId, isNull);

    controller.selectTextLayer(id);
    controller.beginEditingTextLayer(id);
    session = sessionOf(container);
    expect(session.selectedTextLayerId, id);
    expect(session.editingTextLayerId, id);

    await controller.selectFrame(1);
    controller.removeTextLayer(id);
    session = sessionOf(container);
    expect(session.project.frames[1].textLayers, isEmpty);
    expect(session.project.frames[0].textLayers, hasLength(1));
    expect(session.project.frames[0].textLayers!.single.id, id);
    expect(session.textLayers, isEmpty);
    expect(session.selectedTextLayerId, isNull);
    expect(session.editingTextLayerId, isNull);

    expect(() => controller.removeTextLayer(id), throwsStateError);
    expect(() => controller.selectTextLayer(id), throwsStateError);
    expect(() => controller.beginEditingTextLayer('missing'), throwsStateError);
    expect(
      () => controller.updateTextLayer(
        TextLayer(
          id: 'missing',
          text: 'x',
          fontFamily: EditorFonts.families.first,
        ),
      ),
      throwsStateError,
    );
  });

  test('a stroke on a selected extra does not change the frame mask', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    await controller.invertSelectedMask();
    final invertedFrame = await _maskBytesOf(sessionOf(container).maskImage!);

    final png = await _buildPngBytes(4, 4);
    await controller.addImageSubject(png);
    expect(sessionOf(container).selectedImageSubjectId, isNotNull);

    controller.setBrushRadius(128);
    await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);

    var session = sessionOf(container);
    expect(await _maskBytesOf(session.maskImage!), invertedFrame);
    expect(session.extraSubjects.single.maskImage, isNotNull);

    controller.undo();
    await pumpEventQueue(times: 5);
    session = sessionOf(container);
    expect(session.extraSubjects.single.maskImage, isNull);
    expect(await _maskBytesOf(session.maskImage!), invertedFrame);
  });

  test(
    'stroke extra on a later frame does not change the default mask',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);
      final id = await controller.addImageSubject(await _buildPngBytes(4, 4));

      controller.setBrushRadius(128);
      await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);
      final defaultMask = await _maskBytesOf(
        sessionOf(container).extraSubjects.single.maskImage!,
      );
      expect(
        sessionOf(container).project.imageSubjects.single.maskImageName,
        'subject_${id}_mask.png',
      );

      await controller.selectFrame(1);
      await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);

      var session = sessionOf(container);
      expect(
        session.project.frames[1].extraPlacements[id]!.maskOverridden,
        isTrue,
      );
      expect(
        session.project.frames[1].extraPlacements[id]!.maskImageName,
        animatedExtraFrameMaskAssetName(id, 1),
      );
      expect(
        session.project.imageSubjects.single.maskImageName,
        'subject_${id}_mask.png',
      );
      expect(session.extraSubjects.single.maskImage, isNotNull);

      await controller.selectFrame(0);
      session = sessionOf(container);
      expect(
        await _maskBytesOf(session.extraSubjects.single.maskImage!),
        defaultMask,
      );
      expect(
        session.project.frames[0].extraPlacements.containsKey(id),
        isFalse,
      );
      expect(
        session.project.imageSubjects.single.maskImageName,
        'subject_${id}_mask.png',
      );
    },
  );

  test(
    'stroke extra on frame 0 is inherited until a later frame overrides',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);
      final id = await controller.addImageSubject(await _buildPngBytes(4, 4));

      controller.setBrushRadius(128);
      await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);
      final defaultMask = await _maskBytesOf(
        sessionOf(container).extraSubjects.single.maskImage!,
      );

      await controller.selectFrame(1);
      final session = sessionOf(container);
      expect(
        session.project.frames[1].extraPlacements.containsKey(id),
        isFalse,
      );
      expect(session.extraSubjects.single.maskImage, isNotNull);
      expect(
        await _maskBytesOf(session.extraSubjects.single.maskImage!),
        defaultMask,
      );
      expect(
        session.extraSubjects.single.subject.maskImageName,
        session.project.imageSubjects.single.maskImageName,
      );
    },
  );

  test('clearMask on extra on a later frame leaves the default', () async {
    final container = buildContainer();
    final controller = await openEditor(container);
    final id = await controller.addImageSubject(await _buildPngBytes(4, 4));

    controller.setBrushRadius(128);
    await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);
    final defaultMask = await _maskBytesOf(
      sessionOf(container).extraSubjects.single.maskImage!,
    );

    await controller.selectFrame(1);
    await controller.clearMask();

    var session = sessionOf(container);
    expect(
      session.project.frames[1].extraPlacements[id]!.maskOverridden,
      isTrue,
    );
    expect(
      session.project.frames[1].extraPlacements[id]!.maskImageName,
      isNull,
    );
    expect(session.extraSubjects.single.maskImage, isNull);
    expect(
      session.project.imageSubjects.single.maskImageName,
      'subject_${id}_mask.png',
    );

    await controller.selectFrame(0);
    session = sessionOf(container);
    expect(session.extraSubjects.single.maskImage, isNotNull);
    expect(
      await _maskBytesOf(session.extraSubjects.single.maskImage!),
      defaultMask,
    );
    expect(
      session.project.imageSubjects.single.maskImageName,
      'subject_${id}_mask.png',
    );
  });

  test(
    'clearMask on extra on frame 0 clears inherit when there is no override',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);
      final id = await controller.addImageSubject(await _buildPngBytes(4, 4));

      controller.setBrushRadius(128);
      await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);
      expect(sessionOf(container).extraSubjects.single.maskImage, isNotNull);

      await controller.selectFrame(1);
      expect(sessionOf(container).extraSubjects.single.maskImage, isNotNull);

      await controller.selectFrame(0);
      await controller.clearMask();
      expect(sessionOf(container).extraSubjects.single.maskImage, isNull);
      expect(
        sessionOf(container).project.imageSubjects.single.maskImageName,
        isNull,
      );

      await controller.selectFrame(1);
      final session = sessionOf(container);
      expect(session.extraSubjects.single.maskImage, isNull);
      expect(
        session.project.frames[1].extraPlacements.containsKey(id),
        isFalse,
      );
      expect(session.project.imageSubjects.single.maskImageName, isNull);
    },
  );

  test('clearMask on a selected extra leaves the frame mask', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    await controller.invertSelectedMask();
    expect(sessionOf(container).maskImage, isNotNull);

    await controller.addImageSubject(await _buildPngBytes(4, 4));
    await controller.clearMask();
    expect(sessionOf(container).maskImage, isNotNull);

    controller.selectImageSubject(null);
    await controller.clearMask();
    expect(sessionOf(container).maskImage, isNull);
  });

  test(
    'setTrimRange stores a live window without slicing frames or history',
    () async {
      await seedFourFrameProject();

      final container = buildContainer();
      final controller = await openEditor(container);
      controller.setSubjectAdjust(const SubjectAdjust(brightness: 0.5));
      expect(sessionOf(container).canUndo, isTrue);

      controller.setTrimRange(startMs: 100, endMs: 300);

      final session = sessionOf(container);
      expect(session.project.frames, hasLength(4));
      expect(session.project.frames.map((frame) => frame.sourceImageName), [
        animatedFrameAssetName(0),
        animatedFrameAssetName(1),
        animatedFrameAssetName(2),
        animatedFrameAssetName(3),
      ]);
      expect(session.project.durationsMs, const [100, 100, 100, 100]);
      expect(session.project.trimStartMs, 100);
      expect(session.project.trimEndMs, 300);
      expect(session.isTrimmed, isTrue);
      expect(session.frameIndex, 0);
      expect(session.isDirty, isTrue);
      expect(session.canUndo, isTrue);
      expect(session.lastError, isNull);
    },
  );

  test('resetTrim restores the full timeline and keeps frames', () async {
    await seedFourFrameProject();

    final container = buildContainer();
    final controller = await openEditor(container);
    controller.setTrimRange(startMs: 100, endMs: 300);
    expect(sessionOf(container).isTrimmed, isTrue);

    controller.resetTrim();

    final session = sessionOf(container);
    expect(session.project.trimStartMs, 0);
    expect(session.project.trimEndMs, isNull);
    expect(session.isTrimmed, isFalse);
    expect(session.project.frames, hasLength(4));
    expect(session.project.durationsMs, const [100, 100, 100, 100]);
  });

  test(
    'setTrimRange on an empty range sets lastError and keeps frames',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);
      controller.setSubjectAdjust(const SubjectAdjust(brightness: 0.5));

      controller.setTrimRange(startMs: 0, endMs: 0);

      final session = sessionOf(container);
      expect(session.lastError, contains('Pick a start'));
      expect(session.project.isTrimmed, isFalse);
      expect(session.project.trimStartMs, 0);
      expect(session.project.trimEndMs, isNull);
      expect(session.project.frames, hasLength(2));
      expect(
        session.project.frames[0].sourceImageName,
        animatedFrameAssetName(0),
      );
      expect(
        session.project.frames[1].sourceImageName,
        animatedFrameAssetName(1),
      );
      expect(session.project.frames[0].adjust.brightness, 0.5);
      expect(session.canUndo, isTrue);
      expect(session.frameIndex, 0);
    },
  );

  test(
    'setTrimRange on the full timeline stores an untrimmed project',
    () async {
      await seedFourFrameProject();

      final container = buildContainer();
      final controller = await openEditor(container);
      final total = sessionOf(container).project.totalDurationMs;
      controller.setTrimRange(startMs: 100, endMs: 300);
      expect(sessionOf(container).isTrimmed, isTrue);

      controller.setTrimRange(startMs: 0, endMs: total);

      final session = sessionOf(container);
      expect(session.isTrimmed, isFalse);
      expect(session.project.trimStartMs, 0);
      expect(session.project.trimEndMs, isNull);
      expect(session.project.frames, hasLength(4));
    },
  );

  test('setExtraVisibleOnCurrentFrame hides on this frame only', () async {
    final container = buildContainer();
    final controller = await openEditor(container);
    final png = await _buildPngBytes(4, 4);
    final id = await controller.addImageSubject(png);
    const moved = LayerTransform(scale: 2, offset: ui.Offset(8, 4));
    controller.setSubjectTransform(moved);

    await controller.selectFrame(1);
    controller.selectImageSubject(id);
    controller.setExtraVisibleOnCurrentFrame(false);
    var session = sessionOf(container);
    expect(session.extraSubjects, isEmpty);
    expect(session.isExtraVisibleOnCurrentFrame(id), isFalse);
    expect(session.project.isExtraVisibleOnFrame(id, 1), isFalse);
    expect(session.selectedImageSubjectId, id);

    await controller.selectFrame(0);
    session = sessionOf(container);
    expect(session.extraSubjects, hasLength(1));
    expect(session.extraSubjects.single.subject.id, id);
    expect(session.project.isExtraVisibleOnFrame(id, 0), isTrue);
    expect(session.extraSubjects.single.subject.transform, moved);

    await controller.selectFrame(1);
    controller.selectImageSubject(id);
    controller.setExtraVisibleOnCurrentFrame(true);
    session = sessionOf(container);
    expect(session.extraSubjects, hasLength(1));
    expect(session.extraSubjects.single.subject.transform, moved);
    expect(session.isExtraVisibleOnCurrentFrame(id), isTrue);

    controller.undo();
    session = sessionOf(container);
    expect(session.extraSubjects, isEmpty);
    expect(session.project.isExtraVisibleOnFrame(id, 1), isFalse);
    expect(session.project.frames[1].extraPlacements[id]!.transform, moved);

    controller.selectImageSubject(id);
    controller.setSubjectTransform(const LayerTransform(scale: 3));
    controller.removeImageSubject(id);
    session = sessionOf(container);
    expect(session.project.imageSubjects, isEmpty);
    expect(session.project.frames[0].extraPlacements.containsKey(id), isFalse);
    expect(session.project.frames[1].extraPlacements.containsKey(id), isFalse);
  });

  test('a newly added extra appears on every frame', () async {
    final container = buildContainer();
    final controller = await openEditor(container);
    final png = await _buildPngBytes(4, 4);
    final id = await controller.addImageSubject(png);

    var session = sessionOf(container);
    expect(session.extraSubjects, hasLength(1));
    expect(session.extraSubjects.single.subject.id, id);
    expect(session.project.frames[0].extraPlacements, isEmpty);

    await controller.selectFrame(1);
    session = sessionOf(container);
    expect(session.extraSubjects, hasLength(1));
    expect(session.extraSubjects.single.subject.id, id);
    expect(session.extraSubjects.single.subject.transform.scale, 1.0);
    expect(session.project.frames[1].extraPlacements, isEmpty);
  });

  test('reverse playback tick goes to the previous playable index', () async {
    await seedThreeFrameProject();
    final container = buildContainer();
    final controller = await openEditor(container);

    await controller.selectFrame(1);
    controller.setPlaybackMode(PlaybackMode.reverse);
    expect(sessionOf(container).frameIndex, 1);

    await controller.togglePlayback();
    expect(sessionOf(container).isPlaying, isTrue);
    expect(sessionOf(container).frameIndex, 1);

    await Future<void>.delayed(const Duration(milliseconds: 120));
    await pumpEventQueue(times: 20);

    expect(sessionOf(container).isPlaying, isTrue);
    expect(sessionOf(container).frameIndex, 0);

    await controller.togglePlayback();
  });

  test('playback speed 2.0 uses the scaled frame duration', () async {
    bootstrap.project = AnimatedEditorProject(
      durationsMs: const [100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
      ],
    );
    final container = buildContainer();
    final controller = await openEditor(container);

    controller.setPlaybackSpeed(2.0);
    expect(sessionOf(container).project.playbackSpeed, 2.0);

    await controller.togglePlayback();
    expect(sessionOf(container).frameIndex, 0);

    await Future<void>.delayed(const Duration(milliseconds: 25));
    await pumpEventQueue(times: 5);
    expect(sessionOf(container).frameIndex, 0);

    await Future<void>.delayed(const Duration(milliseconds: 55));
    await pumpEventQueue(times: 20);
    expect(sessionOf(container).isPlaying, isTrue);
    expect(sessionOf(container).frameIndex, 1);

    await controller.togglePlayback();
  });

  test(
    'keepSelectedMaskComponent no-ops without a mask; keeps a seeded blob',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);

      controller.setKeepComponentArmed(true);
      expect(sessionOf(container).keepComponentArmed, isTrue);
      expect(sessionOf(container).canUndo, isFalse);

      await controller.keepSelectedMaskComponent(0, 0);
      var session = sessionOf(container);
      expect(session.maskImage, isNull);
      expect(session.canUndo, isFalse);
      expect(session.keepComponentArmed, isFalse);

      await storage.saveEditorAssetBytes(
        _packId,
        _stickerId,
        animatedFrameMaskAssetName(0),
        await twoBlobMaskPng(),
      );
      bootstrap.project = AnimatedEditorProject(
        durationsMs: const [100, 100],
        frames: [
          FrameEditState(
            sourceImageName: animatedFrameAssetName(0),
            maskImageName: animatedFrameMaskAssetName(0),
          ),
          FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        ],
      );
      final maskedContainer = buildContainer();
      final masked = await openEditor(maskedContainer);
      masked.setKeepComponentArmed(true);
      expect(sessionOf(maskedContainer).maskImage, isNotNull);
      expect(sessionOf(maskedContainer).keepComponentArmed, isTrue);

      await masked.keepSelectedMaskComponent(0, 0);
      session = sessionOf(maskedContainer);
      expect(session.keepComponentArmed, isFalse);
      expect(session.canUndo, isTrue);
      final kept = await _maskBytesOf(session.maskImage!);
      expect(kept[0], 255);
      expect(kept[7], 0);
    },
  );

  test('setOnionSkinEnabled on frame 1 of 3 loads both neighbors', () async {
    await seedThreeFrameProject();
    final container = buildContainer();
    final controller = await openEditor(container);

    await controller.selectFrame(1);
    expect(sessionOf(container).frameIndex, 1);
    expect(sessionOf(container).onionSkinEnabled, isFalse);
    expect(sessionOf(container).canUndo, isFalse);

    controller.setOnionSkinEnabled(true);
    expect(sessionOf(container).onionSkinEnabled, isTrue);
    expect(sessionOf(container).canUndo, isFalse);

    await pumpEventQueue(times: 20);

    final session = sessionOf(container);
    expect(session.onionPreviousImage, isNotNull);
    expect(session.onionNextImage, isNotNull);
    expect(session.canUndo, isFalse);
  });

  test(
    'setPlaybackMode and snapped speed are undoable no-ops when unchanged',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);

      controller.setPlaybackMode(PlaybackMode.forward);
      controller.setPlaybackSpeed(1.0);
      expect(sessionOf(container).canUndo, isFalse);

      controller.setPlaybackMode(PlaybackMode.reverse);
      expect(sessionOf(container).project.playbackMode, PlaybackMode.reverse);
      expect(sessionOf(container).canUndo, isTrue);

      controller.setPlaybackSpeed(1.9);
      expect(sessionOf(container).project.playbackSpeed, 2.0);

      controller.setPlaybackSpeed(2.0);
      expect(sessionOf(container).project.playbackSpeed, 2.0);

      controller.undo();
      await pumpEventQueue(times: 5);
      var session = sessionOf(container);
      expect(session.project.playbackSpeed, 1.0);
      expect(session.project.playbackMode, PlaybackMode.reverse);

      controller.undo();
      await pumpEventQueue(times: 5);
      session = sessionOf(container);
      expect(session.project.playbackMode, PlaybackMode.forward);
      expect(session.project.playbackSpeed, 1.0);
      expect(session.canUndo, isFalse);
    },
  );

  test(
    'setSubjectTransform with no extra writes primary and is undoable',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);

      const moved = LayerTransform(scale: 2, offset: ui.Offset(10, 20));
      controller.setSubjectTransform(moved);

      var session = sessionOf(container);
      expect(session.project.subjectTransform, moved);
      expect(session.editingTransform, moved);
      expect(session.canUndo, isTrue);
      expect(session.project.frames[0].extraPlacements, isEmpty);
      expect(session.project.frames[1].extraPlacements, isEmpty);

      controller.undo();
      session = sessionOf(container);
      expect(session.project.subjectTransform.scale, 1.0);
      expect(session.project.subjectTransform.offset, ui.Offset.zero);
      expect(session.editingTransform.scale, 1.0);
      expect(session.canUndo, isFalse);
      expect(session.canRedo, isTrue);
    },
  );

  test(
    'setCropRect writes primary or extra crop, null clears, invalid throws',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);
      const primaryCrop = CropRect(0, 0, 6, 6);

      controller.setCropRect(primaryCrop);
      var session = sessionOf(container);
      expect(session.project.cropRect, isNotNull);
      expect(session.project.cropRect!.left, primaryCrop.left);
      expect(session.project.cropRect!.top, primaryCrop.top);
      expect(session.project.cropRect!.width, primaryCrop.width);
      expect(session.project.cropRect!.height, primaryCrop.height);
      expect(session.editingCropRect!.left, primaryCrop.left);
      expect(session.canUndo, isTrue);

      controller.setCropRect(null);
      session = sessionOf(container);
      expect(session.project.cropRect, isNull);
      expect(session.editingCropRect, isNull);

      final id = await controller.addImageSubject(await _buildPngBytes(4, 4));
      const extraCrop = CropRect(1, 1, 2, 2);
      controller.setCropRect(extraCrop);
      session = sessionOf(container);
      expect(session.selectedImageSubjectId, id);
      expect(session.project.cropRect, isNull);
      expect(session.project.imageSubjects.single.cropRect, isNotNull);
      expect(
        session.project.imageSubjects.single.cropRect!.left,
        extraCrop.left,
      );
      expect(
        session.project.imageSubjects.single.cropRect!.width,
        extraCrop.width,
      );
      expect(session.editingCropRect!.left, extraCrop.left);

      controller.setCropRect(null);
      session = sessionOf(container);
      expect(session.project.imageSubjects.single.cropRect, isNull);
      expect(session.editingCropRect, isNull);

      expect(
        () => controller.setCropRect(const CropRect(double.nan, 0, 4, 4)),
        throwsArgumentError,
      );
      expect(
        () => controller.setCropRect(const CropRect(0, 0, 0, 4)),
        throwsArgumentError,
      );
      expect(
        () => controller.setCropRect(const CropRect(0, 0, -2, 4)),
        throwsArgumentError,
      );
    },
  );

  test('alignSelectedSubject(center) zeros a translated primary; already-centered is a no-op', () async {
    final container = buildContainer();
    final controller = await openEditor(container);

    controller.setSubjectTransform(
      const LayerTransform(offset: ui.Offset(40, -18)),
    );
    expect(sessionOf(container).project.subjectTransform.offset.dx, 40);

    controller.alignSelectedSubject(SubjectAlign.center);
    var offset = sessionOf(container).project.subjectTransform.offset;
    expect(offset.dx, closeTo(0, 0.001));
    expect(offset.dy, closeTo(0, 0.001));
    expect(sessionOf(container).canUndo, isTrue);

    final canUndoAfterAlign = sessionOf(container).canUndo;
    controller.alignSelectedSubject(SubjectAlign.center);
    offset = sessionOf(container).project.subjectTransform.offset;
    expect(offset.dx, closeTo(0, 0.001));
    expect(offset.dy, closeTo(0, 0.001));
    expect(sessionOf(container).canUndo, canUndoAfterAlign);

    controller.undo();
    offset = sessionOf(container).project.subjectTransform.offset;
    expect(offset.dx, 40);
    expect(offset.dy, -18);
  });

  test(
    'editingTransform and editingCropRect follow primary vs selected extra',
    () async {
      final container = buildContainer();
      final controller = await openEditor(container);
      const primaryTransform = LayerTransform(
        scale: 0.8,
        offset: ui.Offset(4, 5),
      );
      const primaryCrop = CropRect(0, 0, 6, 6);

      controller.setSubjectTransform(primaryTransform);
      controller.setCropRect(primaryCrop);
      var session = sessionOf(container);
      expect(session.selectedImageSubjectId, isNull);
      expect(session.editingTransform, primaryTransform);
      expect(session.editingCropRect!.left, primaryCrop.left);
      expect(session.editingCropRect!.width, primaryCrop.width);
      expect(session.project.subjectTransform, primaryTransform);

      final id = await controller.addImageSubject(await _buildPngBytes(4, 4));
      const extraTransform = LayerTransform(
        scale: 1.5,
        offset: ui.Offset(10, 20),
      );
      const extraCrop = CropRect(1, 1, 2, 2);
      controller.setSubjectTransform(extraTransform);
      controller.setCropRect(extraCrop);
      session = sessionOf(container);
      expect(session.selectedImageSubjectId, id);
      expect(session.editingTransform, extraTransform);
      expect(session.editingCropRect!.left, extraCrop.left);
      expect(session.editingCropRect!.width, extraCrop.width);
      expect(session.project.subjectTransform, primaryTransform);
      expect(session.project.cropRect!.left, primaryCrop.left);
      expect(session.project.imageSubjects.single.transform, extraTransform);

      controller.selectImageSubject(null);
      session = sessionOf(container);
      expect(session.editingTransform, primaryTransform);
      expect(session.editingCropRect!.left, primaryCrop.left);
      expect(session.project.imageSubjects.single.transform, extraTransform);
    },
  );
}
