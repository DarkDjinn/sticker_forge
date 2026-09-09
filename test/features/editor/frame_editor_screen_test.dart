// Widget tests for FrameEditorScreen: timeline, tool rail, adjust sliders,
// and Save. A handwritten fake AnimatedEditorController seeds AsyncData so
// no dart:ui decode happens under the widget-test clock.
//
// Bounded pumps only, never pumpAndSettle. Every test ends with _endTest.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/features/editor/animated_editor_project.dart';
import 'package:sticker_forge/features/editor/animated_editor_state.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/editor/editor_screen.dart'
    show
        editorAdjustBrightnessSlider,
        editorAdjustContrastSlider,
        editorAdjustSaturationSlider;
import 'package:sticker_forge/features/editor/editor_state.dart';
import 'package:sticker_forge/features/editor/frame_editor_screen.dart';
import 'package:sticker_forge/features/editor/mask_ops.dart';
import 'package:sticker_forge/features/editor/widgets/frame_editor_canvas.dart';

const String _packId = 'pack-1';
const String _stickerId = 'sticker-1';

const AnimatedEditorArgs _args = AnimatedEditorArgs(
  packIdentifier: _packId,
  stickerId: _stickerId,
);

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

AnimatedEditorSession _twoFrameSession({
  required ui.Image frameImage,
  bool isDirty = true,
  EditorTool tool = EditorTool.cutout,
}) {
  return AnimatedEditorSession(
    project: const AnimatedEditorProject(
      durationsMs: [100, 100],
      frames: [
        FrameEditState(sourceImageName: 'frame_000.png'),
        FrameEditState(sourceImageName: 'frame_001.png'),
      ],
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
    isDirty: isDirty,
    isSaving: false,
  );
}

class _FakeAnimatedEditorController extends AnimatedEditorController {
  _FakeAnimatedEditorController(super.arg, this._session);

  AnimatedEditorSession _session;
  final selectedFrames = <int>[];
  int saveCalls = 0;
  int togglePlaybackCalls = 0;
  final selectedTools = <EditorTool>[];
  final addedImageSubjects = <Uint8List>[];
  final selectedImageSubjectIds = <String?>[];
  final removedImageSubjectIds = <String>[];
  final subjectTransforms = <LayerTransform>[];
  final drawBrushKinds = <DrawBrushKind>[];
  final drawBrushWidths = <double>[];
  final drawColors = <int>[];
  final addedDrawStrokes = <DrawStroke>[];
  int clearDrawStrokesCalls = 0;
  int stopPlaybackCalls = 0;
  final applyTrimCalls = <({int startMs, int endMs})>[];

  void _emit(AnimatedEditorSession next) {
    _session = next;
    state = AsyncData(next);
  }

  AnimatedEditorSession _copy({
    AnimatedEditorProject? project,
    int? frameIndex,
    EditorTool? tool,
    BrushMode? brushMode,
    double? brushRadius,
    bool? canUndo,
    bool? canRedo,
    bool? isSegmenting,
    bool? isDirty,
    bool? isSaving,
    bool? isPlaying,
    List<ImageSubjectView>? extraSubjects,
    String? selectedImageSubjectId,
    bool updateSelectedImageSubjectId = false,
    DrawBrushKind? drawBrushKind,
    double? drawBrushWidth,
    int? drawColorArgb,
  }) {
    return AnimatedEditorSession(
      project: project ?? _session.project,
      frameIndex: frameIndex ?? _session.frameIndex,
      frameImage: _session.frameImage,
      maskImage: _session.maskImage,
      tool: tool ?? _session.tool,
      brushMode: brushMode ?? _session.brushMode,
      brushRadius: brushRadius ?? _session.brushRadius,
      canUndo: canUndo ?? _session.canUndo,
      canRedo: canRedo ?? _session.canRedo,
      isSegmenting: isSegmenting ?? _session.isSegmenting,
      isDirty: isDirty ?? _session.isDirty,
      isSaving: isSaving ?? _session.isSaving,
      lastError: _session.lastError,
      isPlaying: isPlaying ?? _session.isPlaying,
      extraSubjects: extraSubjects ?? _session.extraSubjects,
      selectedImageSubjectId: updateSelectedImageSubjectId
          ? selectedImageSubjectId
          : _session.selectedImageSubjectId,
      drawBrushKind: drawBrushKind ?? _session.drawBrushKind,
      drawBrushWidth: drawBrushWidth ?? _session.drawBrushWidth,
      drawColorArgb: drawColorArgb ?? _session.drawColorArgb,
    );
  }

  @override
  Future<AnimatedEditorSession> build() async {
    state = AsyncData(_session);
    return _session;
  }

  @override
  Future<void> selectFrame(int index) async {
    selectedFrames.add(index);
    _emit(_copy(frameIndex: index, isPlaying: false));
  }

  @override
  void selectTool(EditorTool tool) {
    selectedTools.add(tool);
    _emit(_copy(tool: tool, isPlaying: false));
  }

  @override
  Future<void> togglePlayback() async {
    togglePlaybackCalls++;
    _emit(_copy(isPlaying: !_session.isPlaying));
  }

  @override
  void stopPlayback() {
    stopPlaybackCalls++;
    _emit(_copy(isPlaying: false));
  }

  @override
  Future<String> addImageSubject(Uint8List bytes) async {
    addedImageSubjects.add(bytes);
    return 'extra-1';
  }

  @override
  void selectImageSubject(String? id) {
    selectedImageSubjectIds.add(id);
    _emit(
      _copy(selectedImageSubjectId: id, updateSelectedImageSubjectId: true),
    );
  }

  @override
  void removeImageSubject(String id) {
    removedImageSubjectIds.add(id);
    final clear = _session.selectedImageSubjectId == id;
    _emit(
      _copy(
        selectedImageSubjectId: clear ? null : _session.selectedImageSubjectId,
        updateSelectedImageSubjectId: clear,
      ),
    );
  }

  @override
  void setSubjectTransform(LayerTransform transform) {
    subjectTransforms.add(transform);
  }

  @override
  void setDrawBrushKind(DrawBrushKind kind) {
    drawBrushKinds.add(kind);
    _emit(_copy(drawBrushKind: kind));
  }

  @override
  void setDrawBrushWidth(double width) {
    drawBrushWidths.add(width);
    _emit(_copy(drawBrushWidth: width));
  }

  @override
  void setDrawColor(int colorArgb) {
    drawColors.add(colorArgb);
    _emit(_copy(drawColorArgb: colorArgb));
  }

  @override
  void addDrawStroke(DrawStroke stroke) {
    addedDrawStrokes.add(stroke);
    final frames = [..._session.project.frames];
    final current = frames[_session.frameIndex];
    frames[_session.frameIndex] = current.copyWith(
      drawStrokes: [...current.drawStrokes, stroke],
    );
    _emit(_copy(project: _session.project.copyWith(frames: frames)));
  }

  @override
  void clearDrawStrokes() {
    clearDrawStrokesCalls++;
    final frames = [..._session.project.frames];
    frames[_session.frameIndex] = frames[_session.frameIndex].copyWith(
      drawStrokes: const [],
    );
    _emit(_copy(project: _session.project.copyWith(frames: frames)));
  }

  @override
  void setBrushMode(BrushMode mode) => _emit(_copy(brushMode: mode));

  @override
  void setBrushRadius(double radius) => _emit(_copy(brushRadius: radius));

  @override
  void setSubjectAdjust(SubjectAdjust adjust) {
    final frames = [..._session.project.frames];
    frames[_session.frameIndex] = frames[_session.frameIndex].copyWith(
      adjust: adjust,
    );
    _emit(_copy(project: _session.project.copyWith(frames: frames)));
  }

  @override
  void setOutline(OutlineSettings outline) {
    _emit(_copy(project: _session.project.copyWith(outline: outline)));
  }

  @override
  Future<void> commitStroke(List<double> points) async {}

  @override
  Future<void> invertSelectedMask() async {}

  @override
  Future<void> featherSelectedMask() async {}

  @override
  Future<void> rerunSegmentation() async {}

  @override
  Future<void> clearMask() async {}

  @override
  void undo() {}

  @override
  void redo() {}

  @override
  Future<void> save() async {
    saveCalls++;
  }

  @override
  Future<void> applyTrim({required int startMs, required int endMs}) async {
    applyTrimCalls.add((startMs: startMs, endMs: endMs));
    if (endMs <= startMs) return;
    try {
      final trimmed = _session.project.trimmedToRange(
        startMs: startMs,
        endMs: endMs,
      );
      _emit(
        _copy(
          project: trimmed,
          frameIndex: 0,
          isDirty: true,
          isPlaying: false,
        ),
      );
    } on FormatException {
      // Record the call; leave frames in place when the range is invalid.
    }
  }
}

class _Harness {
  _Harness({required this.container, required this.controller});

  final ProviderContainer container;
  final _FakeAnimatedEditorController controller;
}

Future<_Harness> _pumpFrameEditor(
  WidgetTester tester, {
  required ui.Image frameImage,
  bool isDirty = true,
  EditorTool tool = EditorTool.cutout,
}) async {
  final session = _twoFrameSession(
    frameImage: frameImage,
    isDirty: isDirty,
    tool: tool,
  );
  final controller = _FakeAnimatedEditorController(_args, session);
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
      child: MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: const FrameEditorScreen(
          packIdentifier: _packId,
          stickerId: _stickerId,
        ),
      ),
    ),
  );
  await tester.pump();

  return _Harness(container: container, controller: controller);
}

void main() {
  late ui.Image frameImage;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    frameImage = await _tinyImage();
  });

  tearDownAll(() {
    frameImage.dispose();
  });

  testWidgets(
    'timeline finds frameEditorFrame_0 and frameEditorFrame_1 for a 2-frame session',
    (tester) async {
      await _pumpFrameEditor(tester, frameImage: frameImage);

      expect(find.byKey(frameEditorTimeline), findsOneWidget);
      expect(find.byKey(frameEditorFrameKey(0)), findsOneWidget);
      expect(find.byKey(frameEditorFrameKey(1)), findsOneWidget);
      expect(find.byType(FrameEditorCanvas), findsOneWidget);

      await _endTest(tester);
    },
  );

  testWidgets('tapping frame 1 calls selectFrame(1)', (tester) async {
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

    await tester.tap(find.byKey(frameEditorFrameKey(1)));
    await tester.pump();

    expect(harness.controller.selectedFrames, [1]);

    await _endTest(tester);
  });

  testWidgets(
    'Cutout and Outline tools exist; Text and Crop rail labels do not',
    (tester) async {
      await _pumpFrameEditor(tester, frameImage: frameImage);

      expect(find.byKey(frameEditorCutoutTool), findsOneWidget);
      expect(find.byKey(frameEditorOutlineTool), findsOneWidget);
      expect(find.text('Cutout'), findsOneWidget);
      expect(find.text('Outline'), findsWidgets);
      expect(find.text('Text'), findsNothing);
      expect(find.text('Crop'), findsNothing);

      await _endTest(tester);
    },
  );

  testWidgets('app bar play button toggles playback and shows pause', (
    tester,
  ) async {
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

    final play = find.byKey(frameEditorPlayButton);
    expect(play, findsOneWidget);
    expect(
      find.descendant(of: play, matching: find.byIcon(Icons.play_arrow)),
      findsOneWidget,
    );

    await tester.tap(play);
    await tester.pump();

    expect(harness.controller.togglePlaybackCalls, 1);
    expect(
      find.descendant(
        of: find.byKey(frameEditorPlayButton),
        matching: find.byIcon(Icons.pause),
      ),
      findsOneWidget,
    );

    await _endTest(tester);
  });

  testWidgets(
    'rail finds Transform Cutout Outline Draw; Draw shows slider, Transform shows hint',
    (tester) async {
      final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

      expect(find.byKey(frameEditorTransformTool), findsOneWidget);
      expect(find.byKey(frameEditorCutoutTool), findsOneWidget);
      expect(find.byKey(frameEditorOutlineTool), findsOneWidget);
      expect(find.byKey(frameEditorDrawTool), findsOneWidget);

      await tester.ensureVisible(find.byKey(frameEditorDrawTool));
      await tester.tap(find.byKey(frameEditorDrawTool));
      await tester.pump();

      expect(harness.controller.selectedTools, [EditorTool.draw]);
      expect(find.byKey(const Key('editorDrawWidthSlider')), findsOneWidget);

      await tester.ensureVisible(find.byKey(frameEditorTransformTool));
      await tester.tap(find.byKey(frameEditorTransformTool));
      await tester.pump();

      expect(harness.controller.selectedTools, [
        EditorTool.draw,
        EditorTool.transform,
      ]);
      expect(find.text('Add an image to move it.'), findsOneWidget);

      await _endTest(tester);
    },
  );

  testWidgets('editorAddImageButton is on screen', (tester) async {
    await _pumpFrameEditor(tester, frameImage: frameImage);

    expect(find.byKey(const Key('editorAddImageButton')), findsOneWidget);

    await _endTest(tester);
  });

  testWidgets('adjust sliders exist when Cutout is selected', (tester) async {
    await _pumpFrameEditor(tester, frameImage: frameImage);

    expect(find.byKey(editorAdjustBrightnessSlider), findsOneWidget);
    expect(find.byKey(editorAdjustContrastSlider), findsOneWidget);
    expect(find.byKey(editorAdjustSaturationSlider), findsOneWidget);

    await _endTest(tester);
  });

  testWidgets('Save button exists; tapping calls save() when dirty', (
    tester,
  ) async {
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

    final save = find.byKey(frameEditorSaveButton);
    expect(save, findsOneWidget);
    expect(tester.widget<TextButton>(save).onPressed, isNotNull);

    await tester.tap(save);
    await tester.pump();

    expect(harness.controller.saveCalls, 1);

    await _endTest(tester);
  });

  testWidgets(
    'trim bar sits under the timeline with full-range sliders and Apply',
    (tester) async {
      await _pumpFrameEditor(tester, frameImage: frameImage);

      expect(find.byKey(frameEditorTrimBar), findsOneWidget);
      expect(find.byKey(frameEditorTrimStartSlider), findsOneWidget);
      expect(find.byKey(frameEditorTrimEndSlider), findsOneWidget);
      expect(find.byKey(frameEditorTrimApplyButton), findsOneWidget);

      final startSlider = tester.widget<Slider>(
        find.byKey(frameEditorTrimStartSlider),
      );
      final endSlider = tester.widget<Slider>(
        find.byKey(frameEditorTrimEndSlider),
      );
      expect(startSlider.value, 0);
      expect(endSlider.value, 200);
      expect(startSlider.max, 200);
      expect(endSlider.max, 200);
      expect(find.text('0.0s'), findsOneWidget);
      expect(find.text('0.2s'), findsOneWidget);

      final timelineIndex = tester.getTopLeft(find.byKey(frameEditorTimeline)).dy;
      final trimIndex = tester.getTopLeft(find.byKey(frameEditorTrimBar)).dy;
      final addImageIndex = tester
          .getTopLeft(find.byKey(const Key('editorAddImageButton')))
          .dy;
      expect(timelineIndex, lessThan(trimIndex));
      expect(trimIndex, lessThan(addImageIndex));

      await _endTest(tester);
    },
  );

  testWidgets('Apply with a narrowed range calls applyTrim', (tester) async {
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

    final startSlider = tester.widget<Slider>(
      find.byKey(frameEditorTrimStartSlider),
    );
    startSlider.onChanged!(50);
    await tester.pump();

    await tester.tap(find.byKey(frameEditorTrimApplyButton));
    await tester.pump();

    expect(harness.controller.applyTrimCalls, hasLength(1));
    final call = harness.controller.applyTrimCalls.single;
    expect(call.startMs, 50);
    expect(call.endMs, 200);
    expect(call.endMs, greaterThan(call.startMs));

    await _endTest(tester);
  });

  testWidgets('timeline chips outside the pending trim range are dimmed', (
    tester,
  ) async {
    await _pumpFrameEditor(tester, frameImage: frameImage);

    final startSlider = tester.widget<Slider>(
      find.byKey(frameEditorTrimStartSlider),
    );
    startSlider.onChanged!(150);
    await tester.pump();

    final dimmed = tester.widget<Opacity>(
      find.ancestor(
        of: find.byKey(frameEditorFrameKey(0)),
        matching: find.byType(Opacity),
      ),
    );
    final kept = tester.widget<Opacity>(
      find.ancestor(
        of: find.byKey(frameEditorFrameKey(1)),
        matching: find.byType(Opacity),
      ),
    );
    expect(dimmed.opacity, 0.4);
    expect(kept.opacity, 1.0);

    await tester.tap(find.byKey(frameEditorFrameKey(0)));
    await tester.pump();

    await _endTest(tester);
  });
}
