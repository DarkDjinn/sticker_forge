// Widget tests for FrameEditorScreen: timeline, tool rail, adjust sliders,
// and Save. A handwritten fake AnimatedEditorController seeds AsyncData so
// no dart:ui decode happens under the widget-test clock.
//
// Bounded pumps only, never pumpAndSettle. Every test ends with _endTest.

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
    _emit(_copy(frameIndex: index));
  }

  @override
  void selectTool(EditorTool tool) => _emit(_copy(tool: tool));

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

  testWidgets('Cutout and Outline tools exist; Text and Draw rail labels do not', (
    tester,
  ) async {
    await _pumpFrameEditor(tester, frameImage: frameImage);

    expect(find.byKey(frameEditorCutoutTool), findsOneWidget);
    expect(find.byKey(frameEditorOutlineTool), findsOneWidget);
    expect(find.text('Cutout'), findsOneWidget);
    expect(find.text('Outline'), findsWidgets);
    expect(find.text('Text'), findsNothing);
    expect(find.text('Draw'), findsNothing);
    expect(find.text('Transform'), findsNothing);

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
}
