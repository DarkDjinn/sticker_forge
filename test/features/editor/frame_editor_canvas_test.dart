// Widget tests for FrameEditorCanvas transform-release, cutout tap-dab,
// onion-skin session wiring, armed keep-component taps, and session text
// paint / hit-test. A handwritten fake AnimatedEditorController seeds
// AsyncData so no dart:ui decode happens under the widget-test clock.
//
// Bounded pumps only, never pumpAndSettle. Every test ends with _endTest.

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sticker_forge/features/editor/animated_editor_project.dart';
import 'package:sticker_forge/features/editor/animated_editor_state.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/editor/editor_state.dart';
import 'package:sticker_forge/features/editor/mask_ops.dart';
import 'package:sticker_forge/features/editor/subject_geometry.dart';
import 'package:sticker_forge/features/editor/widgets/frame_editor_canvas.dart';

const String _packId = 'pack-1';
const String _stickerId = 'sticker-1';

const AnimatedEditorArgs _args = AnimatedEditorArgs(
  packIdentifier: _packId,
  stickerId: _stickerId,
);

const Size _viewport = Size(512, 512);

/// Half of [kTouchSlop] so the tap candidate stays set after the drag.
const double _underSlop = 9.0;

/// Extra A is left of centre; extra B is right. Identity 4×4 extras
/// contain-fit the full 512 canvas, so scale 0.25 + offset keeps them apart.
const Offset _extraAOffset = Offset(-180, 0);
const Offset _extraBOffset = Offset(180, 0);
const double _extraScale = 0.25;

const Offset _onExtraA = Offset(76, 256);
const Offset _onExtraB = Offset(436, 256);
const Offset _onEmpty = Offset(256, 50);

/// Explicit box so hit-testing does not depend on font metrics.
const Offset _textCentre = Offset(256, 256);
const double _textBoxWidth = 200;
const double _textBoxHeight = 80;

const DrawStroke _heldDrawStroke = DrawStroke(
  id: 'draw-1',
  kind: DrawBrushKind.pen,
  colorArgb: 0xFFFFFFFF,
  width: 12,
  points: [10, 10, 20, 20],
);

TextLayer _heldTextLayer({
  String id = 'text-1',
  LayerTransform transform = const LayerTransform(offset: _textCentre),
}) {
  return TextLayer(
    id: id,
    text: 'Hello',
    fontFamily: EditorFonts.families.first,
    boxWidth: _textBoxWidth,
    boxHeight: _textBoxHeight,
    transform: transform,
  );
}

Future<ui.Image> _tinyImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 4, 4),
    Paint()..color = const Color(0xFF00AAFF),
  );
  return recorder.endRecording().toImage(4, 4);
}

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

ImageSubjectView _extra({
  required String id,
  required ui.Image source,
  required LayerTransform transform,
}) {
  return ImageSubjectView(
    subject: ImageSubject(
      id: id,
      sourceImageName: 'subject_$id.png',
      transform: transform,
    ),
    sourceImage: source,
    maskImage: null,
  );
}

Future<ui.Image> _sizedImage(int side) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
    Paint()..color = const Color(0xFF00AAFF),
  );
  return recorder.endRecording().toImage(side, side);
}

AnimatedEditorSession _session({
  required ui.Image frameImage,
  required List<ImageSubjectView> extraSubjects,
  required String? selectedImageSubjectId,
  required EditorTool tool,
  bool keepComponentArmed = false,
  bool onionSkinEnabled = false,
  ui.Image? onionPreviousImage,
  ui.Image? onionNextImage,
  List<TextLayer> textLayers = const [],
  String? selectedTextLayerId,
  List<DrawStroke> drawStrokes = const [],
  LayerTransform subjectTransform = const LayerTransform(),
  CropRect? cropRect,
}) {
  return AnimatedEditorSession(
    project: AnimatedEditorProject(
      durationsMs: const [100, 100],
      frames: const [
        FrameEditState(sourceImageName: 'frame_000.png'),
        FrameEditState(sourceImageName: 'frame_001.png'),
      ],
      imageSubjects: [
        for (final extra in extraSubjects) extra.subject,
      ],
      subjectTransform: subjectTransform,
      cropRect: cropRect,
    ),
    frameIndex: 0,
    frameImage: frameImage,
    maskImage: null,
    tool: tool,
    brushMode: BrushMode.erase,
    brushRadius: 24,
    canUndo: false,
    canRedo: false,
    isSegmenting: false,
    isDirty: true,
    isSaving: false,
    extraSubjects: extraSubjects,
    selectedImageSubjectId: selectedImageSubjectId,
    drawStrokes: drawStrokes,
    textLayers: textLayers,
    selectedTextLayerId: selectedTextLayerId,
    keepComponentArmed: keepComponentArmed,
    onionSkinEnabled: onionSkinEnabled,
    onionPreviousImage: onionPreviousImage,
    onionNextImage: onionNextImage,
  );
}

class _FakeAnimatedEditorController extends AnimatedEditorController {
  _FakeAnimatedEditorController(super.arg, this._session);

  AnimatedEditorSession _session;
  final selectedImageSubjectIds = <String?>[];
  final subjectTransforms = <LayerTransform>[];
  final cropRects = <CropRect?>[];
  final committedStrokes = <List<double>>[];
  final keptSeeds = <List<int>>[];
  final selectedTextLayerIds = <String?>[];
  final beginEditingTextLayerIds = <String>[];
  final updatedTextLayers = <TextLayer>[];

  void _emit(AnimatedEditorSession next) {
    _session = next;
    state = AsyncData(next);
  }

  AnimatedEditorSession _copySession({
    String? Function()? selectedImageSubjectId,
    String? Function()? selectedTextLayerId,
    String? Function()? editingTextLayerId,
  }) {
    return AnimatedEditorSession(
      project: _session.project,
      frameIndex: _session.frameIndex,
      frameImage: _session.frameImage,
      maskImage: _session.maskImage,
      tool: _session.tool,
      brushMode: _session.brushMode,
      brushRadius: _session.brushRadius,
      canUndo: _session.canUndo,
      canRedo: _session.canRedo,
      isSegmenting: _session.isSegmenting,
      isDirty: _session.isDirty,
      isSaving: _session.isSaving,
      lastError: _session.lastError,
      isPlaying: _session.isPlaying,
      extraSubjects: _session.extraSubjects,
      selectedImageSubjectId: selectedImageSubjectId != null
          ? selectedImageSubjectId()
          : _session.selectedImageSubjectId,
      drawStrokes: _session.drawStrokes,
      textLayers: _session.textLayers,
      selectedTextLayerId: selectedTextLayerId != null
          ? selectedTextLayerId()
          : _session.selectedTextLayerId,
      editingTextLayerId: editingTextLayerId != null
          ? editingTextLayerId()
          : _session.editingTextLayerId,
      drawBrushKind: _session.drawBrushKind,
      drawBrushWidth: _session.drawBrushWidth,
      drawColorArgb: _session.drawColorArgb,
      onionSkinEnabled: _session.onionSkinEnabled,
      keepComponentArmed: _session.keepComponentArmed,
      onionPreviousImage: _session.onionPreviousImage,
      onionNextImage: _session.onionNextImage,
    );
  }

  @override
  Future<AnimatedEditorSession> build() async {
    state = AsyncData(_session);
    return _session;
  }

  @override
  void selectImageSubject(String? id) {
    selectedImageSubjectIds.add(id);
    _emit(_copySession(selectedImageSubjectId: () => id));
  }

  @override
  void setSubjectTransform(LayerTransform transform) {
    subjectTransforms.add(transform);
  }

  @override
  void setCropRect(CropRect? rect) {
    cropRects.add(rect);
  }

  @override
  Future<void> commitStroke(List<double> points) async {
    committedStrokes.add(List<double>.from(points));
  }

  @override
  Future<void> keepSelectedMaskComponent(int seedX, int seedY) async {
    keptSeeds.add([seedX, seedY]);
  }

  @override
  void addDrawStroke(DrawStroke stroke) {}

  @override
  void selectTextLayer(String? id) {
    selectedTextLayerIds.add(id);
    _emit(_copySession(selectedTextLayerId: () => id));
  }

  @override
  void beginEditingTextLayer(String id) {
    beginEditingTextLayerIds.add(id);
    _emit(
      _copySession(
        selectedTextLayerId: () => id,
        editingTextLayerId: () => id,
      ),
    );
  }

  @override
  void updateTextLayer(TextLayer layer) {
    updatedTextLayers.add(layer);
  }
}

class _Harness {
  _Harness({required this.controller});

  final _FakeAnimatedEditorController controller;
}

Future<_Harness> _pumpCanvas(
  WidgetTester tester, {
  required ui.Image frameImage,
  required List<ImageSubjectView> extraSubjects,
  required String? selectedImageSubjectId,
  required EditorTool tool,
  bool keepComponentArmed = false,
  bool onionSkinEnabled = false,
  ui.Image? onionPreviousImage,
  ui.Image? onionNextImage,
  List<TextLayer> textLayers = const [],
  String? selectedTextLayerId,
  List<DrawStroke> drawStrokes = const [],
  LayerTransform subjectTransform = const LayerTransform(),
  CropRect? cropRect,
}) async {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = _FakeAnimatedEditorController(
    _args,
    _session(
      frameImage: frameImage,
      extraSubjects: extraSubjects,
      selectedImageSubjectId: selectedImageSubjectId,
      tool: tool,
      keepComponentArmed: keepComponentArmed,
      onionSkinEnabled: onionSkinEnabled,
      onionPreviousImage: onionPreviousImage,
      onionNextImage: onionNextImage,
      textLayers: textLayers,
      selectedTextLayerId: selectedTextLayerId,
      drawStrokes: drawStrokes,
      subjectTransform: subjectTransform,
      cropRect: cropRect,
    ),
  );
  final container = ProviderContainer(
    overrides: [
      animatedEditorControllerProvider(_args).overrideWith(() => controller),
    ],
  );
  addTearDown(container.dispose);

  container.listen(animatedEditorControllerProvider(_args), (_, _) {});
  await container.read(animatedEditorControllerProvider(_args).future);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: SizedBox(
          width: 512,
          height: 512,
          child: FrameEditorCanvas(args: _args),
        ),
      ),
    ),
  );
  await tester.pump();

  return _Harness(controller: controller);
}

Future<void> _dragUnderSlop(WidgetTester tester, Offset start) async {
  final gesture = await tester.startGesture(start);
  await tester.pump();
  await gesture.moveBy(const Offset(_underSlop, 0));
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

void main() {
  late ui.Image frameImage;
  late ui.Image extraImage;

  setUpAll(() async {
    frameImage = await _tinyImage();
    extraImage = await _tinyImage();
  });

  tearDownAll(() {
    frameImage.dispose();
    extraImage.dispose();
  });

  List<ImageSubjectView> twoExtras() => [
    _extra(
      id: 'extra-a',
      source: extraImage,
      transform: const LayerTransform(
        offset: _extraAOffset,
        scale: _extraScale,
      ),
    ),
    _extra(
      id: 'extra-b',
      source: extraImage,
      transform: const LayerTransform(
        offset: _extraBOffset,
        scale: _extraScale,
      ),
    ),
  ];

  testWidgets(
    'transform sub-slop drag on the selected extra commits setSubjectTransform',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: 'extra-a',
        tool: EditorTool.transform,
      );

      await _dragUnderSlop(tester, _onExtraA);

      expect(harness.controller.subjectTransforms, isNotEmpty);
      expect(
        harness.controller.subjectTransforms.single.offset.dx,
        isNot(0),
      );
      expect(harness.controller.selectedImageSubjectIds, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'transform sub-slop release on another extra discards and selects it',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: 'extra-a',
        tool: EditorTool.transform,
      );

      await _dragUnderSlop(tester, _onExtraB);

      expect(harness.controller.subjectTransforms, isEmpty);
      expect(harness.controller.selectedImageSubjectIds, ['extra-b']);

      await _endTest(tester);
    },
  );

  testWidgets(
    'transform sub-slop drag on empty canvas commits setSubjectTransform',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: 'extra-a',
        tool: EditorTool.transform,
      );

      await _dragUnderSlop(tester, _onEmpty);

      expect(harness.controller.subjectTransforms, isNotEmpty);
      expect(
        harness.controller.subjectTransforms.single.offset.dx,
        isNot(0),
      );
      expect(harness.controller.selectedImageSubjectIds, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'transform tap on empty canvas selects the primary',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: 'extra-a',
        tool: EditorTool.transform,
      );

      await tester.tapAt(_onEmpty);
      await tester.pump();

      expect(harness.controller.selectedImageSubjectIds, [null]);
      expect(harness.controller.subjectTransforms, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'cutout tap on the selected extra still reaches commitStroke',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: 'extra-a',
        tool: EditorTool.cutout,
      );

      await tester.tapAt(_onExtraA);
      await tester.pump();

      expect(harness.controller.committedStrokes, hasLength(1));
      expect(harness.controller.committedStrokes.single, hasLength(2));
      expect(harness.controller.selectedImageSubjectIds, isEmpty);
      expect(harness.controller.keptSeeds, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'unarmed cutout drag still commits a stroke',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: 'extra-a',
        tool: EditorTool.cutout,
      );

      final gesture = await tester.startGesture(_onExtraA);
      await tester.pump();
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(harness.controller.committedStrokes, hasLength(1));
      expect(harness.controller.committedStrokes.single.length, greaterThan(2));
      expect(harness.controller.keptSeeds, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'armed cutout tap keeps the mask component and does not commit a stroke',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: null,
        tool: EditorTool.cutout,
        keepComponentArmed: true,
        onionSkinEnabled: true,
        onionPreviousImage: extraImage,
        onionNextImage: extraImage,
      );

      const tap = Offset(256, 256);
      await tester.tapAt(tap);
      await tester.pump();

      final source = SubjectGeometry(
        sourceWidth: frameImage.width,
        sourceHeight: frameImage.height,
        cropRect: null,
        transform: const LayerTransform(),
      ).canvasToSource(tap);
      expect(harness.controller.keptSeeds, [
        [source.dx.round(), source.dy.round()],
      ]);
      expect(harness.controller.committedStrokes, isEmpty);
      expect(harness.controller.selectedImageSubjectIds, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'armed cutout tap on a selected extra maps through extra geometry',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: 'extra-a',
        tool: EditorTool.cutout,
        keepComponentArmed: true,
      );

      await tester.tapAt(_onExtraA);
      await tester.pump();

      final extra = twoExtras().first;
      final source = SubjectGeometry(
        sourceWidth: extra.sourceImage.width,
        sourceHeight: extra.sourceImage.height,
        cropRect: extra.subject.cropRect,
        transform: extra.subject.transform,
      ).canvasToSource(_onExtraA);
      expect(harness.controller.keptSeeds, [
        [source.dx.round(), source.dy.round()],
      ]);
      expect(harness.controller.committedStrokes, isEmpty);
      expect(harness.controller.selectedImageSubjectIds, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'armed cutout drag does not keep or commit a stroke',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: null,
        tool: EditorTool.cutout,
        keepComponentArmed: true,
      );

      final gesture = await tester.startGesture(const Offset(256, 256));
      await tester.pump();
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(harness.controller.keptSeeds, isEmpty);
      expect(harness.controller.committedStrokes, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'text tool tap on a session text layer records selectTextLayer',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: const [],
        selectedImageSubjectId: null,
        tool: EditorTool.text,
        textLayers: [_heldTextLayer()],
        drawStrokes: const [_heldDrawStroke],
      );

      await tester.tapAt(_textCentre);
      await tester.pump();

      expect(harness.controller.selectedTextLayerIds, ['text-1']);
      expect(harness.controller.beginEditingTextLayerIds, isEmpty);
      expect(harness.controller.updatedTextLayers, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'text tool second tap on a selected layer records beginEditingTextLayer',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: const [],
        selectedImageSubjectId: null,
        tool: EditorTool.text,
        textLayers: [_heldTextLayer()],
        selectedTextLayerId: 'text-1',
      );

      await tester.tapAt(_textCentre);
      await tester.pump();

      expect(harness.controller.beginEditingTextLayerIds, ['text-1']);
      expect(harness.controller.selectedTextLayerIds, isEmpty);
      expect(harness.controller.updatedTextLayers, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'transform tool tap on a session text layer records selectTextLayer',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: null,
        tool: EditorTool.transform,
        textLayers: [_heldTextLayer()],
      );

      await tester.tapAt(_textCentre);
      await tester.pump();

      expect(harness.controller.selectedTextLayerIds, ['text-1']);
      expect(harness.controller.beginEditingTextLayerIds, isEmpty);
      expect(harness.controller.selectedImageSubjectIds, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'transform drag on a selected text layer commits updateTextLayer',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: const [],
        selectedImageSubjectId: null,
        tool: EditorTool.transform,
        textLayers: [_heldTextLayer()],
        selectedTextLayerId: 'text-1',
      );

      await _dragUnderSlop(tester, _textCentre);

      expect(harness.controller.updatedTextLayers, isNotEmpty);
      expect(
        harness.controller.updatedTextLayers.single.transform.offset.dx,
        isNot(_textCentre.dx),
      );
      expect(harness.controller.selectedTextLayerIds, isEmpty);
      expect(harness.controller.beginEditingTextLayerIds, isEmpty);
      expect(harness.controller.subjectTransforms, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'transform drag with no extra selected commits setSubjectTransform',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: const [],
        selectedImageSubjectId: null,
        tool: EditorTool.transform,
      );

      await _dragUnderSlop(tester, _onEmpty);

      expect(harness.controller.subjectTransforms, isNotEmpty);
      expect(
        harness.controller.subjectTransforms.single.offset.dx,
        isNot(0),
      );
      expect(harness.controller.selectedImageSubjectIds, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'crop-tool drag on the primary commits a smaller setCropRect',
    (tester) async {
      final cropImage = await _sizedImage(64);
      addTearDown(cropImage.dispose);

      final harness = await _pumpCanvas(
        tester,
        frameImage: cropImage,
        extraSubjects: const [],
        selectedImageSubjectId: null,
        tool: EditorTool.crop,
      );

      final gesture = await tester.startGesture(const Offset(8, 8));
      await tester.pump();
      await gesture.moveBy(const Offset(160, 160));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(harness.controller.cropRects, hasLength(1));
      final crop = harness.controller.cropRects.single;
      expect(crop, isNotNull);
      expect(crop!.width, lessThan(64));
      expect(crop.height, lessThan(64));
      expect(harness.controller.selectedImageSubjectIds, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'crop tap on empty canvas selects the primary',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: twoExtras(),
        selectedImageSubjectId: 'extra-a',
        tool: EditorTool.crop,
      );

      await tester.tapAt(_onEmpty);
      await tester.pump();

      expect(harness.controller.selectedImageSubjectIds, [null]);
      expect(harness.controller.cropRects, isEmpty);

      await _endTest(tester);
    },
  );

  testWidgets(
    'armed cutout tap maps through project subject transform',
    (tester) async {
      const transform = LayerTransform(offset: Offset(40, 0), scale: 2);
      final harness = await _pumpCanvas(
        tester,
        frameImage: frameImage,
        extraSubjects: const [],
        selectedImageSubjectId: null,
        tool: EditorTool.cutout,
        keepComponentArmed: true,
        subjectTransform: transform,
      );

      const tap = Offset(256, 256);
      await tester.tapAt(tap);
      await tester.pump();

      final source = SubjectGeometry(
        sourceWidth: frameImage.width,
        sourceHeight: frameImage.height,
        cropRect: null,
        transform: transform,
      ).canvasToSource(tap);
      expect(harness.controller.keptSeeds, [
        [source.dx.round(), source.dy.round()],
      ]);
      expect(harness.controller.committedStrokes, isEmpty);

      await _endTest(tester);
    },
  );
}
