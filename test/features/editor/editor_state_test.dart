// Tests for EditorController: session bootstrap (new sticker + re-edit),
// auto-segmentation outcomes, mask mutations, bounded undo/redo and editor
// asset persistence.
//
// Plain test() bodies on purpose: decoding/encoding images goes through
// dart:ui codecs, which await real native callbacks and therefore hang under
// the fake-async clock inside testWidgets (same reason as
// segmentation_service_test.dart).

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
import 'package:sticker_forge/features/editor/editor_layer_summary.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/editor/editor_state.dart';
import 'package:sticker_forge/features/editor/mask_ops.dart';
import 'package:sticker_forge/features/editor/segmentation_service.dart';

/// Scriptable stand-in for the real engine: the host platform is neither
/// Android nor iOS, so the real service would always report unavailable.
class _FakeSegmentationService extends SegmentationService {
  _FakeSegmentationService({this.available = false, this.onSegment});

  bool available;
  Future<SegmentationResult?> Function(Uint8List rgba, int width, int height)?
  onSegment;
  int segmentCalls = 0;

  @override
  Future<bool> get isAvailable async => available;

  @override
  Future<SegmentationResult?> segmentSubject(
    Uint8List rgba,
    int width,
    int height,
  ) async {
    segmentCalls++;
    final handler = onSegment;
    if (handler == null) return null;
    return handler(rgba, width, height);
  }
}

const String _packId = 'pack-1';
const String _stickerId = 'sticker-1';
const int _sourceSide = 8;

/// Mask values with a 0 and plenty of intermediates, so a byte-for-byte
/// comparison would catch any lossy round trip.
Uint8List _patternMask(int pixelCount) {
  final mask = Uint8List(pixelCount);
  for (var i = 0; i < pixelCount; i++) {
    mask[i] = (i * 4) % 256;
  }
  return mask;
}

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

/// The controller exposes the live mask only as an image with the mask in its
/// alpha channel, so that is where tests read the bytes back from.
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
  late Uint8List sourcePng;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('sticker_forge_editor_');
    db = AppDatabase(NativeDatabase.memory());
    storage = FileStorageService(rootProvider: () async => tempDir);
    sourcePng = await _buildPngBytes(_sourceSide, _sourceSide);
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  ProviderContainer buildContainer(SegmentationService segmentation) {
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        fileStorageServiceProvider.overrideWithValue(storage),
        segmentationServiceProvider.overrideWithValue(segmentation),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  EditorArgs newStickerArgs() => EditorArgs(
    packIdentifier: _packId,
    stickerId: _stickerId,
    initialImageBytes: sourcePng,
  );

  EditorArgs reEditArgs() =>
      const EditorArgs(packIdentifier: _packId, stickerId: _stickerId);

  /// Reads the session, keeping the autoDispose provider alive for the rest
  /// of the test.
  EditorSession sessionOf(ProviderContainer container, EditorArgs args) {
    return container.read(editorControllerProvider(args)).requireValue;
  }

  Future<EditorController> openEditor(
    ProviderContainer container,
    EditorArgs args,
  ) async {
    final provider = editorControllerProvider(args);
    container.listen(provider, (_, _) {});
    await container.read(provider.future);
    return container.read(provider.notifier);
  }

  /// Bootstrap segmentation runs after [build] returns; pump until it lands.
  Future<EditorSession> settle(
    ProviderContainer container,
    EditorArgs args,
  ) async {
    for (var attempt = 0; attempt < 200; attempt++) {
      final session = sessionOf(container, args);
      if (!session.isSegmenting) return session;
      await pumpEventQueue(times: 1);
    }
    fail('segmentation never finished');
  }

  Future<String> editorAssetPath(String fileName) =>
      storage.editorAssetPath(_packId, _stickerId, fileName);

  group('build() — new sticker', () {
    test('bakes the auto-cutout in as the base state', () async {
      final expectedMask = _patternMask(_sourceSide * _sourceSide);
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async => SegmentationResult(
          mask: expectedMask,
          width: width,
          height: height,
        ),
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();

      final controller = await openEditor(container, args);
      expect(sessionOf(container, args).isSegmenting, isTrue);

      final session = await settle(container, args);

      expect(session.project.sourceImageName, 'source.png');
      expect(session.project.outline.enabled, isFalse);
      expect(session.project.outline.width, 8.0);
      expect(session.project.outline.colorArgb, 0xFFFFFFFF);
      expect(session.project.maskImageName, isNull);
      expect(session.sourceImage.width, _sourceSide);
      expect(session.maskImage, isNotNull);
      expect(await _maskBytesOf(session.maskImage!), expectedMask);
      expect(session.tool, EditorTool.transform);
      expect(session.brushMode, BrushMode.erase);
      expect(session.brushRadius, 24.0);
      expect(session.isDirty, isTrue);
      expect(segmentation.segmentCalls, 1);
      expect(controller.takeLastError(), isNull);

      // History entry 0 IS the post-segmentation state: nothing to undo past.
      expect(session.canUndo, isFalse);
      expect(session.canRedo, isFalse);
      await controller.undo();
      final afterUndo = sessionOf(container, args);
      expect(afterUndo.canUndo, isFalse);
      expect(await _maskBytesOf(afterUndo.maskImage!), expectedMask);

      expect(await File(await editorAssetPath('source.png')).exists(), isTrue);
    });

    test(
      'downscales an oversized source at bootstrap (OOM regression)',
      () async {
        // A 50MP camera photo used to reach segmentation at full resolution,
        // where ML Kit's ~600MB float tensor allocation killed the process.
        // 4096x1024 stands in for "over the 2048 cap"; expect an exact halve.
        final bigPng = await _buildPngBytes(4096, 1024);
        int? segmentedWidth;
        int? segmentedHeight;
        final segmentation = _FakeSegmentationService(
          available: true,
          onSegment: (rgba, width, height) async {
            segmentedWidth = width;
            segmentedHeight = height;
            return SegmentationResult(
              mask: Uint8List(width * height),
              width: width,
              height: height,
            );
          },
        );
        final container = buildContainer(segmentation);
        final args = EditorArgs(
          packIdentifier: _packId,
          stickerId: _stickerId,
          initialImageBytes: bigPng,
        );

        await openEditor(container, args);
        final session = await settle(container, args);

        expect(session.sourceImage.width, 2048);
        expect(session.sourceImage.height, 512);
        expect(segmentedWidth, 2048);
        expect(segmentedHeight, 512);

        // The persisted source.png must match the working image, so masks
        // and re-edits stay consistent.
        final savedBytes = await File(await editorAssetPath('source.png'))
            .readAsBytes();
        final decoded = await decodePngToRgba(savedBytes);
        expect(decoded.width, 2048);
        expect(decoded.height, 512);
      },
    );

    test('skips segmentation entirely when it is unavailable', () async {
      final segmentation = _FakeSegmentationService(available: false);
      final container = buildContainer(segmentation);
      final args = newStickerArgs();

      final controller = await openEditor(container, args);
      final session = sessionOf(container, args);

      expect(session.isSegmenting, isFalse);
      expect(session.maskImage, isNull);
      expect(session.isDirty, isTrue);
      expect(segmentation.segmentCalls, 0);
      expect(controller.takeLastError(), isNull);
    });

    test('surfaces a segmentation failure once, without a mask', () async {
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (_, _, _) async =>
            throw const SegmentationException('engine_failed', 'no engine'),
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();

      final controller = await openEditor(container, args);
      final session = await settle(container, args);

      expect(session.maskImage, isNull);
      expect(session.canUndo, isFalse);
      expect(controller.takeLastError(), 'no engine');
      expect(controller.takeLastError(), isNull);
    });

    test(
      'treats "no subject found" as no mask and a one-shot message',
      () async {
        final segmentation = _FakeSegmentationService(
          available: true,
          onSegment: (_, _, _) async => null,
        );
        final container = buildContainer(segmentation);
        final args = newStickerArgs();

        final controller = await openEditor(container, args);
        final session = await settle(container, args);

        expect(session.maskImage, isNull);
        expect(
          controller.takeLastError(),
          'Couldn\'t find a subject — erase the background yourself.',
        );
        expect(controller.takeLastError(), isNull);
      },
    );
  });

  group('commitStroke', () {
    test('erase without a mask starts from a fully kept mask', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      controller.setBrushRadius(128.0);
      await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);

      final session = sessionOf(container, args);
      expect(session.maskImage, isNotNull);
      expect(session.canUndo, isTrue);
      expect(session.isDirty, isTrue);

      // 512-space (256,256) is the centre of the contain-fitted source, so
      // the dab lands on source pixel (4,4) with a 2 px radius.
      final mask = await _maskBytesOf(session.maskImage!);
      expect(mask[4 * _sourceSide + 4], 0);
      expect(mask[0], 255);
    });

    test('restore without a mask is a no-op', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      controller.setBrushMode(BrushMode.restore);
      controller.setBrushRadius(128.0);
      await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);

      final session = sessionOf(container, args);
      expect(session.maskImage, isNull);
      expect(session.canUndo, isFalse);
    });

    test('maps 512-space points through the subject transform', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      controller.setBrushRadius(128.0);
      controller.setSubjectTransform(const LayerTransform(scale: 2.0));
      // At scale 2 the source pixel (5,4) sits at 512-space (384,256), and
      // the brush shrinks to a 1 px radius in source space.
      await controller.commitStroke([384.0, 256.0, 384.0, 256.0]);

      final mask = await _maskBytesOf(sessionOf(container, args).maskImage!);
      expect(mask[4 * _sourceSide + 5], 0);
      expect(mask[4 * _sourceSide + 4], 255);
    });

    test('rejects malformed point lists', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      expect(() => controller.commitStroke([1.0]), throwsArgumentError);
      expect(() => controller.commitStroke([]), throwsArgumentError);
      expect(
        () => controller.commitStroke([1.0, double.nan]),
        throwsArgumentError,
      );
    });
  });

  group('history', () {
    test('undo/redo restores mask bytes and project fields', () async {
      final baseMask = _patternMask(_sourceSide * _sourceSide);
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async =>
            SegmentationResult(mask: baseMask, width: width, height: height),
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      controller.setBrushRadius(128.0);
      await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);
      final strokedMask = await _maskBytesOf(
        sessionOf(container, args).maskImage!,
      );
      expect(strokedMask, isNot(baseMask));

      controller.setOutline(const OutlineSettings(width: 16.0));
      expect(sessionOf(container, args).project.outline.width, 16.0);

      await controller.undo();
      final afterOutlineUndo = sessionOf(container, args);
      expect(afterOutlineUndo.project.outline.width, 8.0);
      expect(await _maskBytesOf(afterOutlineUndo.maskImage!), strokedMask);
      expect(afterOutlineUndo.canRedo, isTrue);

      await controller.undo();
      final afterStrokeUndo = sessionOf(container, args);
      expect(await _maskBytesOf(afterStrokeUndo.maskImage!), baseMask);
      expect(afterStrokeUndo.canUndo, isFalse);
      expect(afterStrokeUndo.isDirty, isTrue);

      await controller.redo();
      expect(
        await _maskBytesOf(sessionOf(container, args).maskImage!),
        strokedMask,
      );

      await controller.redo();
      final afterRedoAll = sessionOf(container, args);
      expect(afterRedoAll.project.outline.width, 16.0);
      expect(afterRedoAll.canRedo, isFalse);
    });

    test('keeps at most 20 undo entries, dropping the oldest', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      for (var step = 1; step <= 25; step++) {
        controller.setOutline(OutlineSettings(width: step.toDouble()));
      }
      expect(sessionOf(container, args).project.outline.width, 25.0);

      for (var undone = 0; undone < 20; undone++) {
        expect(sessionOf(container, args).canUndo, isTrue);
        await controller.undo();
      }

      final bottom = sessionOf(container, args);
      expect(bottom.canUndo, isFalse);
      // The 25 pushed entries were widths 8 (the default) then 1..24; the
      // cap kept the newest 20, so undo bottoms out at width 5.
      expect(bottom.project.outline.width, 5.0);

      await controller.undo();
      expect(sessionOf(container, args).project.outline.width, 5.0);
    });

    test('a new mutation clears the redo stack', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      controller.setOutline(const OutlineSettings(width: 16.0));
      await controller.undo();
      expect(sessionOf(container, args).canRedo, isTrue);

      controller.setOutline(const OutlineSettings(width: 4.0));
      final session = sessionOf(container, args);
      expect(session.canRedo, isFalse);
      expect(session.project.outline.width, 4.0);
    });

    test('clearMask drops the cutout and is undoable', () async {
      final baseMask = _patternMask(_sourceSide * _sourceSide);
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async =>
            SegmentationResult(mask: baseMask, width: width, height: height),
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      await controller.clearMask();
      final cleared = sessionOf(container, args);
      expect(cleared.maskImage, isNull);
      expect(cleared.project.maskImageName, isNull);
      expect(cleared.canUndo, isTrue);

      await controller.undo();
      expect(
        await _maskBytesOf(sessionOf(container, args).maskImage!),
        baseMask,
      );
    });
  });

  group('preview gestures', () {
    test('five adjust preview ticks collapse into one undo entry', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      expect(sessionOf(container, args).canUndo, isFalse);

      for (var tick = 1; tick <= 5; tick++) {
        controller.previewSubjectAdjust(SubjectAdjust(brightness: tick * 0.1));
      }
      controller.endPreviewGesture();

      var session = sessionOf(container, args);
      expect(session.project.adjust.brightness, closeTo(0.5, 1e-9));
      expect(session.isDirty, isTrue);
      expect(session.canUndo, isTrue);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.adjust.isIdentity, isTrue);
      expect(session.canUndo, isFalse);

      await controller.redo();
      expect(
        sessionOf(container, args).project.adjust.brightness,
        closeTo(0.5, 1e-9),
      );
    });

    test('five outline preview ticks collapse into one undo entry', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      for (var width = 10; width <= 14; width++) {
        controller.previewOutline(
          OutlineSettings(enabled: true, width: width.toDouble()),
        );
      }
      controller.endPreviewGesture();

      var session = sessionOf(container, args);
      expect(session.project.outline.width, 14.0);
      expect(session.project.outline.enabled, isTrue);
      expect(session.canUndo, isTrue);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.outline.width, 8.0);
      expect(session.project.outline.enabled, isFalse);
      expect(session.canUndo, isFalse);
    });

    test('two gestures leave two undo entries', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      controller.previewSubjectAdjust(const SubjectAdjust(brightness: 0.2));
      controller.previewSubjectAdjust(const SubjectAdjust(brightness: 0.3));
      controller.endPreviewGesture();
      controller.previewSubjectAdjust(const SubjectAdjust(brightness: 0.7));
      controller.previewSubjectAdjust(const SubjectAdjust(brightness: 0.9));
      controller.endPreviewGesture();

      expect(sessionOf(container, args).project.adjust.brightness, 0.9);

      await controller.undo();
      var session = sessionOf(container, args);
      expect(session.project.adjust.brightness, 0.3);
      expect(session.canUndo, isTrue);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.adjust.isIdentity, isTrue);
      expect(session.canUndo, isFalse);
    });

    test(
      'an edit mid-gesture starts the next preview on a new entry',
      () async {
        final container = buildContainer(_FakeSegmentationService());
        final args = newStickerArgs();
        final controller = await openEditor(container, args);

        controller.previewSubjectAdjust(const SubjectAdjust(brightness: 0.2));
        // No endPreviewGesture: the outline edit itself has to close the drag.
        controller.setOutline(const OutlineSettings(enabled: true, width: 16));
        controller.previewSubjectAdjust(const SubjectAdjust(brightness: 0.4));
        controller.endPreviewGesture();

        await controller.undo();
        var session = sessionOf(container, args);
        expect(session.project.adjust.brightness, 0.2);
        expect(session.project.outline.width, 16.0);

        await controller.undo();
        session = sessionOf(container, args);
        expect(session.project.adjust.brightness, 0.2);
        expect(session.project.outline.width, 8.0);

        await controller.undo();
        session = sessionOf(container, args);
        expect(session.project.adjust.isIdentity, isTrue);
        expect(session.canUndo, isFalse);
      },
    );

    test('previewSubjectAdjust writes only the selected extra', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await controller.addImageSubject(
        await _buildPngBytes(_sourceSide, _sourceSide),
      );

      controller.previewSubjectAdjust(const SubjectAdjust(saturation: 1.4));
      controller.previewSubjectAdjust(const SubjectAdjust(saturation: 1.8));
      controller.endPreviewGesture();

      var session = sessionOf(container, args);
      expect(session.project.adjust.isIdentity, isTrue);
      expect(session.project.imageSubjects.single.adjust.saturation, 1.8);
      expect(session.extraSubjects.single.subject.adjust.saturation, 1.8);
      expect(session.editingAdjust.saturation, 1.8);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.imageSubjects.single.adjust.isIdentity, isTrue);
      expect(session.extraSubjects.single.subject.adjust.isIdentity, isTrue);
    });

    test('endPreviewGesture without an open gesture is a no-op', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      controller.endPreviewGesture();
      controller.endPreviewGesture();

      final session = sessionOf(container, args);
      expect(session.canUndo, isFalse);
      expect(session.project.adjust.isIdentity, isTrue);
    });
  });

  DrawStroke _sampleDrawStroke({String id = 'stroke-1'}) {
    return DrawStroke(
      id: id,
      kind: DrawBrushKind.pen,
      colorArgb: 0xFFFFFFFF,
      width: defaultDrawBrushWidth,
      points: const [100.0, 100.0, 200.0, 200.0],
    );
  }

  group('text layers', () {
    test('add selects the new layer, update and remove round-trip', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      final id = controller.addTextLayer();
      var session = sessionOf(container, args);
      expect(session.selectedTextLayerId, id);
      expect(session.editingTextLayerId, id);
      expect(session.project.textLayers.single.text, 'Tap to edit');
      expect(session.project.textLayers.single.transform.offset.dx, 256.0);
      expect(
        EditorFonts.families,
        contains(session.project.textLayers.single.fontFamily),
      );

      controller.updateTextLayer(
        session.project.textLayers.single.copyWith(text: 'Hello'),
      );
      session = sessionOf(container, args);
      expect(session.project.textLayers.single.text, 'Hello');

      controller.removeTextLayer(id);
      session = sessionOf(container, args);
      expect(session.project.textLayers, isEmpty);
      expect(session.selectedTextLayerId, isNull);
      expect(session.editingTextLayerId, isNull);

      expect(() => controller.removeTextLayer(id), throwsStateError);
    });

    test('editing lifecycle, selection, and tool changes', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      final id = controller.addTextLayer();
      var session = sessionOf(container, args);
      expect(session.selectedTextLayerId, id);
      expect(session.editingTextLayerId, id);

      controller.selectTextLayer(null);
      session = sessionOf(container, args);
      expect(session.selectedTextLayerId, isNull);
      expect(session.editingTextLayerId, isNull);

      final secondId = controller.addTextLayer();
      controller.endEditingTextLayer();
      controller.beginEditingTextLayer(secondId);
      session = sessionOf(container, args);
      expect(session.selectedTextLayerId, secondId);
      expect(session.editingTextLayerId, secondId);

      controller.selectTool(EditorTool.text);
      controller.selectTool(EditorTool.cutout);
      session = sessionOf(container, args);
      expect(session.editingTextLayerId, isNull);
      expect(session.selectedTextLayerId, secondId);

      expect(
        () => controller.beginEditingTextLayer('missing'),
        throwsStateError,
      );
    });
  });

  group('draw strokes', () {
    test('add, undo, redo, and clear round-trip', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      controller.addDrawStroke(_sampleDrawStroke());
      var session = sessionOf(container, args);
      expect(session.project.drawStrokes, hasLength(1));
      expect(session.canUndo, isTrue);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.drawStrokes, isEmpty);

      await controller.redo();
      session = sessionOf(container, args);
      expect(session.project.drawStrokes, hasLength(1));

      controller.clearDrawStrokes();
      session = sessionOf(container, args);
      expect(session.project.drawStrokes, isEmpty);
      expect(session.canUndo, isTrue);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.drawStrokes, hasLength(1));
      expect(session.project.drawStrokes.single.id, 'stroke-1');

      controller.clearDrawStrokes();
      session = sessionOf(container, args);
      expect(session.project.drawStrokes, isEmpty);

      final freshContainer = buildContainer(_FakeSegmentationService());
      final freshArgs = newStickerArgs();
      final freshController = await openEditor(freshContainer, freshArgs);
      var freshSession = sessionOf(freshContainer, freshArgs);
      expect(freshSession.canUndo, isFalse);
      expect(freshSession.project.drawStrokes, isEmpty);

      freshController.clearDrawStrokes();
      freshSession = sessionOf(freshContainer, freshArgs);
      expect(freshSession.project.drawStrokes, isEmpty);
      expect(freshSession.canUndo, isFalse);
    });

    test('brush setters update session without history', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      var session = sessionOf(container, args);
      expect(session.drawBrushKind, DrawBrushKind.pen);
      expect(session.drawBrushWidth, defaultDrawBrushWidth);
      expect(session.drawColorArgb, 0xFFFFFFFF);
      expect(session.canUndo, isFalse);

      controller.setDrawBrushKind(DrawBrushKind.marker);
      controller.setDrawBrushWidth(24);
      controller.setDrawColor(0xFF00FF00);
      session = sessionOf(container, args);
      expect(session.drawBrushKind, DrawBrushKind.marker);
      expect(session.drawBrushWidth, 24);
      expect(session.drawColorArgb, 0xFF00FF00);
      expect(session.canUndo, isFalse);

      expect(() => controller.setDrawBrushWidth(0), throwsArgumentError);
    });

    test('rejects malformed strokes', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      expect(
        () => controller.addDrawStroke(
          DrawStroke(
            id: 'bad-points',
            kind: DrawBrushKind.pen,
            colorArgb: 0xFFFFFFFF,
            width: defaultDrawBrushWidth,
            points: [1.0],
          ),
        ),
        throwsArgumentError,
      );
      expect(
        () => controller.addDrawStroke(
          DrawStroke(
            id: 'bad-width',
            kind: DrawBrushKind.pen,
            colorArgb: 0xFFFFFFFF,
            width: 0,
            points: const [1.0, 2.0],
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('image subjects', () {
    test('add cutouts, update, remove, and undo back to none', () async {
      final extraMask = _patternMask(_sourceSide * _sourceSide);
      var calls = 0;
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async {
          calls++;
          if (calls == 1) return null;
          return SegmentationResult(
            mask: extraMask,
            width: width,
            height: height,
          );
        },
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      final extraPng = await _buildPngBytes(_sourceSide, _sourceSide);
      final id = await controller.addImageSubject(extraPng);
      await settle(container, args);

      var session = sessionOf(container, args);
      expect(session.selectedImageSubjectId, id);
      expect(session.tool, EditorTool.transform);
      expect(session.extraSubjects, hasLength(1));
      expect(session.project.imageSubjects.single.id, id);
      expect(
        session.project.imageSubjects.single.sourceImageName,
        'subject_$id.png',
      );
      expect(
        session.project.imageSubjects.single.maskImageName,
        'subject_${id}_mask.png',
      );
      expect(session.extraSubjects.single.maskImage, isNotNull);
      expect(
        await File(await editorAssetPath('subject_$id.png')).exists(),
        isTrue,
      );

      controller.updateImageSubject(
        session.project.imageSubjects.single.copyWith(
          transform: const LayerTransform(scale: 1.25),
        ),
      );
      session = sessionOf(container, args);
      expect(session.project.imageSubjects.single.transform.scale, 1.25);

      controller.removeImageSubject(id);
      session = sessionOf(container, args);
      expect(session.project.imageSubjects, isEmpty);
      expect(session.extraSubjects, isEmpty);
      expect(session.selectedImageSubjectId, isNull);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.imageSubjects.single.transform.scale, 1.25);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.imageSubjects.single.transform.scale, 1.0);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.imageSubjects, isEmpty);
      expect(session.extraSubjects, isEmpty);
    });

    test('re-edit reloads extras from assets without re-segmenting', () async {
      final extraMask = Uint8List(_sourceSide * _sourceSide)
        ..fillRange(0, _sourceSide * _sourceSide, 180);
      var calls = 0;
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async {
          calls++;
          if (calls == 1) return null;
          return SegmentationResult(
            mask: extraMask,
            width: width,
            height: height,
          );
        },
      );
      final dao = PackDao(db);
      await dao.createPack(
        StickerPack(
          identifier: _packId,
          name: 'Pack',
          publisher: 'Me',
          trayImagePath: '${tempDir.path}/tray.png',
          isAnimated: false,
          imageDataVersion: 1,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
          stickers: const [],
        ),
      );

      final firstContainer = buildContainer(segmentation);
      final firstArgs = newStickerArgs();
      final controller = await openEditor(firstContainer, firstArgs);
      await settle(firstContainer, firstArgs);
      await controller.addImageSubject(
        await _buildPngBytes(_sourceSide, _sourceSide),
      );
      await settle(firstContainer, firstArgs);
      final persisted = await controller.persistWorkingState();
      expect(persisted.imageSubjects, hasLength(1));

      await dao.upsertSticker(
        _packId,
        Sticker(
          id: _stickerId,
          filePath: '${tempDir.path}/$_stickerId.webp',
          emojis: const [],
          sortOrder: 0,
          projectJson: persisted.encode(),
        ),
      );

      final secondContainer = buildContainer(
        _FakeSegmentationService(
          available: true,
          onSegment: (_, _, _) async => fail('re-edit must not re-segment'),
        ),
      );
      await openEditor(secondContainer, reEditArgs());
      final reopened = sessionOf(secondContainer, reEditArgs());
      expect(reopened.extraSubjects, hasLength(1));
      expect(reopened.extraSubjects.single.maskImage, isNotNull);
      expect(reopened.isSegmenting, isFalse);
    });

    test('selectImageSubject rejects unknown ids', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      expect(() => controller.selectImageSubject('missing'), throwsStateError);
    });

    test(
      'crop, transform, and outline write only the selected extra',
      () async {
        final container = buildContainer(_FakeSegmentationService());
        final args = newStickerArgs();
        final controller = await openEditor(container, args);
        final id = await controller.addImageSubject(
          await _buildPngBytes(_sourceSide, _sourceSide),
        );

        const extraCrop = CropRect(1, 1, 4, 4);
        const extraTransform = LayerTransform(scale: 1.5);
        const extraOutline = OutlineSettings(
          enabled: true,
          width: 10,
          colorArgb: 0xFF00FF00,
        );
        controller.setCropRect(extraCrop);
        controller.setSubjectTransform(extraTransform);
        controller.setOutline(extraOutline);

        var session = sessionOf(container, args);
        expect(session.project.cropRect, isNull);
        expect(session.project.subjectTransform.scale, 1.0);
        expect(session.project.outline.enabled, isFalse);
        expect(session.project.imageSubjects.single.cropRect, isNotNull);
        expect(
          session.project.imageSubjects.single.cropRect!.left,
          extraCrop.left,
        );
        expect(session.project.imageSubjects.single.transform.scale, 1.5);
        expect(session.project.imageSubjects.single.outline.enabled, isTrue);
        expect(session.project.imageSubjects.single.outline.width, 10);
        expect(session.editingCropRect!.left, extraCrop.left);
        expect(session.editingTransform.scale, 1.5);
        expect(session.editingOutline.enabled, isTrue);

        controller.selectImageSubject(null);
        controller.setCropRect(const CropRect(0, 0, 6, 6));
        controller.setSubjectTransform(const LayerTransform(scale: 0.8));
        controller.setOutline(const OutlineSettings(enabled: true, width: 4));
        session = sessionOf(container, args);
        expect(session.project.cropRect, isNotNull);
        expect(session.project.subjectTransform.scale, 0.8);
        expect(session.project.outline.width, 4);
        expect(session.project.imageSubjects.single.transform.scale, 1.5);
        expect(session.project.imageSubjects.single.outline.width, 10);
        expect(id, isNotEmpty);
      },
    );

    test(
      'a stroke on a selected extra does not change the primary mask',
      () async {
        final primaryMask = _patternMask(_sourceSide * _sourceSide);
        var calls = 0;
        final segmentation = _FakeSegmentationService(
          available: true,
          onSegment: (rgba, width, height) async {
            calls++;
            if (calls == 1) {
              return SegmentationResult(
                mask: primaryMask,
                width: width,
                height: height,
              );
            }
            return SegmentationResult(
              mask: Uint8List(_sourceSide * _sourceSide)
                ..fillRange(0, _sourceSide * _sourceSide, 255),
              width: width,
              height: height,
            );
          },
        );
        final container = buildContainer(segmentation);
        final args = newStickerArgs();
        final controller = await openEditor(container, args);
        await settle(container, args);
        await controller.addImageSubject(
          await _buildPngBytes(_sourceSide, _sourceSide),
        );
        await settle(container, args);

        controller.setBrushRadius(128.0);
        await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);

        final session = sessionOf(container, args);
        expect(await _maskBytesOf(session.maskImage!), primaryMask);
        final extraMask = await _maskBytesOf(
          session.extraSubjects.single.maskImage!,
        );
        expect(extraMask[4 * _sourceSide + 4], 0);
        expect(session.canUndo, isTrue);

        await controller.undo();
        final undone = sessionOf(container, args);
        expect(await _maskBytesOf(undone.maskImage!), primaryMask);
        expect(
          await _maskBytesOf(undone.extraSubjects.single.maskImage!),
          Uint8List(_sourceSide * _sourceSide)
            ..fillRange(0, _sourceSide * _sourceSide, 255),
        );
      },
    );

    test(
      'clearMask and rerunSegmentation on an extra leave the primary',
      () async {
        final primaryMask = _patternMask(_sourceSide * _sourceSide);
        final extraFirst = Uint8List(_sourceSide * _sourceSide)
          ..fillRange(0, _sourceSide * _sourceSide, 180);
        final extraSecond = Uint8List(_sourceSide * _sourceSide)
          ..fillRange(0, _sourceSide * _sourceSide, 90);
        var calls = 0;
        final segmentation = _FakeSegmentationService(
          available: true,
          onSegment: (rgba, width, height) async {
            calls++;
            if (calls == 1) {
              return SegmentationResult(
                mask: primaryMask,
                width: width,
                height: height,
              );
            }
            if (calls == 2) {
              return SegmentationResult(
                mask: extraFirst,
                width: width,
                height: height,
              );
            }
            return SegmentationResult(
              mask: extraSecond,
              width: width,
              height: height,
            );
          },
        );
        final container = buildContainer(segmentation);
        final args = newStickerArgs();
        final controller = await openEditor(container, args);
        await settle(container, args);
        await controller.addImageSubject(
          await _buildPngBytes(_sourceSide, _sourceSide),
        );
        await settle(container, args);

        await controller.clearMask();
        var session = sessionOf(container, args);
        expect(await _maskBytesOf(session.maskImage!), primaryMask);
        expect(session.extraSubjects.single.maskImage, isNull);

        await controller.rerunSegmentation();
        await settle(container, args);
        session = sessionOf(container, args);
        expect(await _maskBytesOf(session.maskImage!), primaryMask);
        expect(
          await _maskBytesOf(session.extraSubjects.single.maskImage!),
          extraSecond,
        );
      },
    );

    test(
      'persistWorkingState writes an extra stroke mask for re-edit',
      () async {
        final extraMask = Uint8List(_sourceSide * _sourceSide)
          ..fillRange(0, _sourceSide * _sourceSide, 255);
        var calls = 0;
        final segmentation = _FakeSegmentationService(
          available: true,
          onSegment: (rgba, width, height) async {
            calls++;
            if (calls == 1) return null;
            return SegmentationResult(
              mask: extraMask,
              width: width,
              height: height,
            );
          },
        );
        final dao = PackDao(db);
        await dao.createPack(
          StickerPack(
            identifier: _packId,
            name: 'Pack',
            publisher: 'Me',
            trayImagePath: '${tempDir.path}/tray.png',
            isAnimated: false,
            imageDataVersion: 1,
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
            stickers: const [],
          ),
        );

        final firstContainer = buildContainer(segmentation);
        final firstArgs = newStickerArgs();
        final controller = await openEditor(firstContainer, firstArgs);
        await settle(firstContainer, firstArgs);
        final id = await controller.addImageSubject(
          await _buildPngBytes(_sourceSide, _sourceSide),
        );
        await settle(firstContainer, firstArgs);
        controller.setBrushRadius(128.0);
        await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);
        final persisted = await controller.persistWorkingState();
        expect(
          persisted.imageSubjects.single.maskImageName,
          'subject_${id}_mask.png',
        );
        expect(
          await File(await editorAssetPath('subject_${id}_mask.png')).exists(),
          isTrue,
        );

        await dao.upsertSticker(
          _packId,
          Sticker(
            id: _stickerId,
            filePath: '${tempDir.path}/$_stickerId.webp',
            emojis: const [],
            sortOrder: 0,
            projectJson: persisted.encode(),
          ),
        );

        final secondContainer = buildContainer(
          _FakeSegmentationService(
            available: true,
            onSegment: (_, _, _) async => fail('re-edit must not re-segment'),
          ),
        );
        await openEditor(secondContainer, reEditArgs());
        final reopened = sessionOf(secondContainer, reEditArgs());
        final reopenedMask = await _maskBytesOf(
          reopened.extraSubjects.single.maskImage!,
        );
        expect(reopenedMask[4 * _sourceSide + 4], 0);
      },
    );
  });

  group('rerunSegmentation', () {
    test('replaces the mask and pushes one history entry', () async {
      final firstMask = _patternMask(_sourceSide * _sourceSide);
      final secondMask = Uint8List(_sourceSide * _sourceSide)
        ..fillRange(0, _sourceSide * _sourceSide, 200);
      var call = 0;
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async => SegmentationResult(
          mask: call++ == 0 ? firstMask : secondMask,
          width: width,
          height: height,
        ),
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      await controller.rerunSegmentation();
      final session = sessionOf(container, args);
      expect(await _maskBytesOf(session.maskImage!), secondMask);
      expect(session.isSegmenting, isFalse);
      expect(session.canUndo, isTrue);

      await controller.undo();
      expect(
        await _maskBytesOf(sessionOf(container, args).maskImage!),
        firstMask,
      );
    });

    test('a failure leaves the mask alone and reports once', () async {
      final firstMask = _patternMask(_sourceSide * _sourceSide);
      var call = 0;
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async {
          if (call++ == 0) {
            return SegmentationResult(
              mask: firstMask,
              width: width,
              height: height,
            );
          }
          throw const SegmentationException('model_download_failed', 'offline');
        },
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      await controller.rerunSegmentation();
      final session = sessionOf(container, args);

      expect(await _maskBytesOf(session.maskImage!), firstMask);
      expect(session.isSegmenting, isFalse);
      expect(session.canUndo, isFalse);
      expect(controller.takeLastError(), 'offline');
      expect(controller.takeLastError(), isNull);
    });

    test('no subject on rerun keeps the mask and reports once', () async {
      final firstMask = _patternMask(_sourceSide * _sourceSide);
      var call = 0;
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async {
          if (call++ == 0) {
            return SegmentationResult(
              mask: firstMask,
              width: width,
              height: height,
            );
          }
          return null;
        },
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      await controller.rerunSegmentation();
      final session = sessionOf(container, args);

      expect(await _maskBytesOf(session.maskImage!), firstMask);
      expect(session.canUndo, isFalse);
      expect(
        controller.takeLastError(),
        'Couldn\'t find a subject — erase the background yourself.',
      );
      expect(controller.takeLastError(), isNull);
    });
  });

  group('persistWorkingState', () {
    test('writes mask.png, names it in the project, and stays dirty until '
        'markSaved', () async {
      final baseMask = _patternMask(_sourceSide * _sourceSide);
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async =>
            SegmentationResult(mask: baseMask, width: width, height: height),
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      controller.setOutline(const OutlineSettings(enabled: true, width: 12));

      final project = await controller.persistWorkingState();

      expect(project.maskImageName, 'mask.png');
      expect(project.sourceImageName, 'source.png');
      expect(await File(await editorAssetPath('mask.png')).exists(), isTrue);

      var session = sessionOf(container, args);
      expect(session.project.maskImageName, 'mask.png');
      // The export still has to render and upsert: until it does, the work
      // is unsaved and closing the editor must ask before discarding it.
      expect(session.isDirty, isTrue);

      controller.markSaved();
      session = sessionOf(container, args);
      expect(session.isDirty, isFalse);
    });

    test('leaves the project mask-less when there is no cutout', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      final project = await controller.persistWorkingState();

      expect(project.maskImageName, isNull);
      expect(await File(await editorAssetPath('mask.png')).exists(), isFalse);
      expect(sessionOf(container, args).isDirty, isTrue);

      controller.markSaved();
      expect(sessionOf(container, args).isDirty, isFalse);
    });
  });

  group('build() — re-edit', () {
    test('restores the persisted project and mask byte-for-byte', () async {
      final baseMask = _patternMask(_sourceSide * _sourceSide);
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async =>
            SegmentationResult(mask: baseMask, width: width, height: height),
      );
      final dao = PackDao(db);
      await dao.createPack(
        StickerPack(
          identifier: _packId,
          name: 'Pack',
          publisher: 'Me',
          trayImagePath: '${tempDir.path}/tray.png',
          isAnimated: false,
          imageDataVersion: 1,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
          stickers: const [],
        ),
      );

      final firstContainer = buildContainer(segmentation);
      final firstArgs = newStickerArgs();
      final controller = await openEditor(firstContainer, firstArgs);
      await settle(firstContainer, firstArgs);

      controller.setBrushRadius(128.0);
      await controller.commitStroke([256.0, 256.0, 256.0, 256.0]);
      controller.setOutline(
        const OutlineSettings(width: 12.0, colorArgb: 0xFF00FF00),
      );
      controller.setSubjectTransform(
        const LayerTransform(scale: 1.5, rotationRad: 0.25, flipH: true),
      );
      final persisted = await controller.persistWorkingState();
      final persistedMask = await _maskBytesOf(
        firstContainer
            .read(editorControllerProvider(firstArgs))
            .requireValue
            .maskImage!,
      );

      await dao.upsertSticker(
        _packId,
        Sticker(
          id: _stickerId,
          filePath: '${tempDir.path}/$_stickerId.webp',
          emojis: const ['😀'],
          sortOrder: 0,
          projectJson: persisted.encode(),
        ),
      );

      // A fresh container: EditorArgs equality ignores initialImageBytes, so
      // the same container would hand back the cached session.
      final secondContainer = buildContainer(
        _FakeSegmentationService(
          available: true,
          onSegment: (_, _, _) async => fail('re-edit must not re-segment'),
        ),
      );
      final secondArgs = reEditArgs();
      await openEditor(secondContainer, secondArgs);
      final reopened = sessionOf(secondContainer, secondArgs);

      expect(reopened.project.encode(), persisted.encode());
      expect(reopened.sourceImage.width, _sourceSide);
      expect(reopened.sourceImage.height, _sourceSide);
      expect(await _maskBytesOf(reopened.maskImage!), persistedMask);
      expect(reopened.isDirty, isFalse);
      expect(reopened.canUndo, isFalse);
      expect(reopened.canRedo, isFalse);
      expect(reopened.isSegmenting, isFalse);
    });

    test('fails loudly when the sticker has no project to re-edit', () async {
      final importedPath = '${tempDir.path}/$_stickerId.webp';
      await File(importedPath)
          .writeAsBytes(await _buildPngBytes(_sourceSide, _sourceSide));

      final dao = PackDao(db);
      await dao.createPack(
        StickerPack(
          identifier: _packId,
          name: 'Pack',
          publisher: 'Me',
          trayImagePath: '${tempDir.path}/tray.png',
          isAnimated: false,
          imageDataVersion: 1,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
          stickers: [
            Sticker(
              id: _stickerId,
              filePath: importedPath,
              emojis: const ['😀'],
              sortOrder: 0,
            ),
          ],
        ),
      );
      final container = buildContainer(_FakeSegmentationService());
      final args = reEditArgs();
      await openEditor(container, args);
      final session = sessionOf(container, args);

      expect(session.project.sourceImageName, 'source.png');
      expect(session.project.outline.enabled, isFalse);
      expect(session.isDirty, isTrue);
      expect(session.maskImage, isNull);
      expect(session.sourceImage.width, _sourceSide);
      expect(session.sourceImage.height, _sourceSide);
    });

    test('fails loudly when the imported sticker image is missing', () async {
      final dao = PackDao(db);
      await dao.createPack(
        StickerPack(
          identifier: _packId,
          name: 'Pack',
          publisher: 'Me',
          trayImagePath: '${tempDir.path}/tray.png',
          isAnimated: false,
          imageDataVersion: 1,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
          stickers: [
            Sticker(
              id: _stickerId,
              filePath: '${tempDir.path}/$_stickerId.webp',
              emojis: const ['😀'],
              sortOrder: 0,
            ),
          ],
        ),
      );
      final container = buildContainer(_FakeSegmentationService());
      final provider = editorControllerProvider(reEditArgs());
      container.listen(provider, (_, _) {});

      await expectLater(
        container.read(provider.future),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            "This sticker's image is missing — re-import it to edit",
          ),
        ),
      );
    });

    test('fails loudly when the sticker row is missing', () async {
      final dao = PackDao(db);
      await dao.createPack(
        StickerPack(
          identifier: _packId,
          name: 'Pack',
          publisher: 'Me',
          trayImagePath: '${tempDir.path}/tray.png',
          isAnimated: false,
          imageDataVersion: 1,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
          stickers: const [],
        ),
      );
      final container = buildContainer(_FakeSegmentationService());
      final provider = editorControllerProvider(reEditArgs());
      container.listen(provider, (_, _) {});

      await expectLater(
        container.read(provider.future),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('adjust, z-order, duplicate, align, cutout refine', () {
    test('setSubjectAdjust on primary persists and undo restores', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      const graded = SubjectAdjust(brightness: 0.25, contrast: 1.2);
      controller.setSubjectAdjust(graded);

      var session = sessionOf(container, args);
      expect(session.project.adjust.brightness, 0.25);
      expect(session.project.adjust.contrast, 1.2);
      expect(session.canUndo, isTrue);

      await controller.undo();
      session = sessionOf(container, args);
      expect(session.project.adjust.isIdentity, isTrue);
    });

    test(
      'setSubjectAdjust on a selected extra persists extra.adjust',
      () async {
        final container = buildContainer(_FakeSegmentationService());
        final args = newStickerArgs();
        final controller = await openEditor(container, args);
        await controller.addImageSubject(
          await _buildPngBytes(_sourceSide, _sourceSide),
        );

        const graded = SubjectAdjust(saturation: 1.5);
        controller.setSubjectAdjust(graded);

        final session = sessionOf(container, args);
        expect(session.project.adjust.isIdentity, isTrue);
        expect(session.project.imageSubjects.single.adjust.saturation, 1.5);
      },
    );

    test(
      'setLayerOrder persists and resolvedLayerPaintOrder starts with t1',
      () async {
        final container = buildContainer(_FakeSegmentationService());
        final args = newStickerArgs();
        final controller = await openEditor(container, args);

        final t1 = controller.addTextLayer();
        controller.setLayerOrder([t1, 'primary']);

        final session = sessionOf(container, args);
        expect(session.project.layerOrder, [t1, 'primary']);
        expect(resolvedLayerPaintOrder(session.project).first, t1);
      },
    );

    test(
      'duplicateSelectedLayer on a text layer yields a new id and +1 count',
      () async {
        final container = buildContainer(_FakeSegmentationService());
        final args = newStickerArgs();
        final controller = await openEditor(container, args);

        final originalId = controller.addTextLayer();
        expect(sessionOf(container, args).project.textLayers, hasLength(1));

        final copyId = await controller.duplicateSelectedLayer();
        final session = sessionOf(container, args);
        expect(copyId, isNot(originalId));
        expect(session.project.textLayers, hasLength(2));
        expect(session.selectedTextLayerId, copyId);
        expect(session.project.textLayers.last.id, copyId);
        expect(session.project.textLayers.last.transform.offset.dx, 256.0 + 16);
        expect(session.project.textLayers.last.transform.offset.dy, 256.0 + 16);
      },
    );

    test('alignSelectedSubject(center) zeros the offset', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      controller.setSubjectTransform(
        const LayerTransform(offset: ui.Offset(40, -18)),
      );
      expect(sessionOf(container, args).project.subjectTransform.offset.dx, 40);

      controller.alignSelectedSubject(SubjectAlign.center);
      final offset = sessionOf(container, args).project.subjectTransform.offset;
      expect(offset.dx, closeTo(0, 0.001));
      expect(offset.dy, closeTo(0, 0.001));
    });

    test('featherSelectedMask softens a live mask', () async {
      final baseMask = Uint8List(_sourceSide * _sourceSide);
      for (var y = 0; y < _sourceSide; y++) {
        for (var x = 0; x < _sourceSide; x++) {
          baseMask[y * _sourceSide + x] = x < _sourceSide ~/ 2 ? 255 : 0;
        }
      }
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async =>
            SegmentationResult(mask: baseMask, width: width, height: height),
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      final before = await _maskBytesOf(sessionOf(container, args).maskImage!);
      await controller.featherSelectedMask();
      final after = await _maskBytesOf(sessionOf(container, args).maskImage!);

      expect(sessionOf(container, args).canUndo, isTrue);
      expect(before, isNot(equals(after)));
      expect(before[0], 255);
      final boundaryOn255Side = 4 * _sourceSide + 3;
      final boundaryOn0Side = 4 * _sourceSide + 4;
      expect(before[boundaryOn255Side], 255);
      expect(before[boundaryOn0Side], 0);
      expect(after[boundaryOn255Side], isNot(255));
      expect(after[boundaryOn0Side], isNot(0));
    });

    test('invertSelectedMask flips a live mask', () async {
      final baseMask = _patternMask(_sourceSide * _sourceSide);
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async =>
            SegmentationResult(mask: baseMask, width: width, height: height),
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      final before = await _maskBytesOf(sessionOf(container, args).maskImage!);
      await controller.invertSelectedMask();
      final after = await _maskBytesOf(sessionOf(container, args).maskImage!);
      expect(after[0], 255 - before[0]);
      expect(after[4 * _sourceSide + 4], 255 - before[4 * _sourceSide + 4]);
    });

    test(
      'invert of a full mask is empty; feather/keep no-op without a mask',
      () async {
        final container = buildContainer(_FakeSegmentationService());
        final args = newStickerArgs();
        final controller = await openEditor(container, args);

        await controller.featherSelectedMask();
        await controller.keepSelectedMaskComponent(0, 0);
        expect(sessionOf(container, args).canUndo, isFalse);
        expect(sessionOf(container, args).maskImage, isNull);

        await controller.invertSelectedMask();
        final inverted = await _maskBytesOf(
          sessionOf(container, args).maskImage!,
        );
        expect(maskIsEmpty(inverted), isTrue);
        expect(sessionOf(container, args).canUndo, isTrue);
      },
    );

    test('setKeepComponentArmed publishes without a history entry', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      expect(sessionOf(container, args).keepComponentArmed, isFalse);
      expect(sessionOf(container, args).canUndo, isFalse);

      controller.setKeepComponentArmed(true);
      var session = sessionOf(container, args);
      expect(session.keepComponentArmed, isTrue);
      expect(session.canUndo, isFalse);

      controller.setKeepComponentArmed(false);
      session = sessionOf(container, args);
      expect(session.keepComponentArmed, isFalse);
      expect(session.canUndo, isFalse);
    });

    test('rememberEncodedBytes publishes without a history entry', () async {
      final container = buildContainer(_FakeSegmentationService());
      final args = newStickerArgs();
      final controller = await openEditor(container, args);

      expect(sessionOf(container, args).lastEncodedBytes, isNull);

      controller.rememberEncodedBytes(1420);
      final session = sessionOf(container, args);
      expect(session.lastEncodedBytes, 1420);
      expect(session.canUndo, isFalse);
    });

    test('keepSelectedMaskComponent disarms keep-component', () async {
      final baseMask = _patternMask(_sourceSide * _sourceSide);
      final segmentation = _FakeSegmentationService(
        available: true,
        onSegment: (rgba, width, height) async =>
            SegmentationResult(mask: baseMask, width: width, height: height),
      );
      final container = buildContainer(segmentation);
      final args = newStickerArgs();
      final controller = await openEditor(container, args);
      await settle(container, args);

      controller.setKeepComponentArmed(true);
      expect(sessionOf(container, args).keepComponentArmed, isTrue);

      await controller.keepSelectedMaskComponent(0, 0);
      expect(sessionOf(container, args).keepComponentArmed, isFalse);
    });

    test(
      'duplicateSelectedLayer throws when only the primary is selected',
      () async {
        final container = buildContainer(_FakeSegmentationService());
        final args = newStickerArgs();
        final controller = await openEditor(container, args);

        await expectLater(
          controller.duplicateSelectedLayer(),
          throwsA(isA<StateError>()),
        );
      },
    );
  });
}
