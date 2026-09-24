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
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/features/editor/animated_editor_export_service.dart';
import 'package:sticker_forge/features/editor/animated_editor_project.dart';
import 'package:sticker_forge/features/editor/animated_editor_state.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/editor/editor_screen.dart'
    show
        editorAdjustBrightnessSlider,
        editorAdjustContrastSlider,
        editorAdjustSaturationSlider,
        editorAlignCenterButton;
import 'package:sticker_forge/features/editor/editor_state.dart';
import 'package:sticker_forge/features/editor/frame_editor_screen.dart';
import 'package:sticker_forge/features/editor/mask_ops.dart';
import 'package:sticker_forge/features/editor/playback_mode.dart';
import 'package:sticker_forge/features/editor/subject_geometry.dart';
import 'package:sticker_forge/features/editor/widgets/export_size_meter.dart';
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

AnimatedEditorSession _session({
  required ui.Image frameImage,
  bool isDirty = true,
  EditorTool tool = EditorTool.cutout,
  List<int> durationsMs = const [100, 100],
  List<FrameEditState>? frames,
  int trimStartMs = 0,
  int? trimEndMs,
  List<ImageSubject> imageSubjects = const [],
  String? selectedImageSubjectId,
  int? lastEncodedBytes,
  bool onionSkinEnabled = false,
  bool keepComponentArmed = false,
  PlaybackMode playbackMode = PlaybackMode.forward,
  double playbackSpeed = 1.0,
  List<TextLayer> textLayers = const [],
  String? selectedTextLayerId,
  bool isPlaying = false,
  bool isSaving = false,
  CropRect? cropRect,
}) {
  return AnimatedEditorSession(
    project: AnimatedEditorProject(
      durationsMs: durationsMs,
      frames:
          frames ??
          [
            for (var i = 0; i < durationsMs.length; i++)
              FrameEditState(sourceImageName: animatedFrameAssetName(i)),
          ],
      trimStartMs: trimStartMs,
      trimEndMs: trimEndMs,
      imageSubjects: imageSubjects,
      cropRect: cropRect,
      playbackMode: playbackMode,
      playbackSpeed: playbackSpeed,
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
    isSaving: isSaving,
    isPlaying: isPlaying,
    selectedImageSubjectId: selectedImageSubjectId,
    textLayers: textLayers,
    selectedTextLayerId: selectedTextLayerId,
    lastEncodedBytes: lastEncodedBytes,
    onionSkinEnabled: onionSkinEnabled,
    keepComponentArmed: keepComponentArmed,
  );
}

AnimatedEditorSession _twoFrameSession({
  required ui.Image frameImage,
  bool isDirty = true,
  EditorTool tool = EditorTool.cutout,
}) {
  return _session(frameImage: frameImage, isDirty: isDirty, tool: tool);
}

class _FakeAnimatedEditorController extends AnimatedEditorController {
  _FakeAnimatedEditorController(super.arg, this._session);

  AnimatedEditorSession _session;
  final selectedFrames = <int>[];
  int saveCalls = 0;

  /// Thrown by [save] when set, so the screen's failure sheet can be driven.
  Object? saveFailure;
  final previewedAdjusts = <SubjectAdjust>[];
  final previewedOutlines = <OutlineSettings>[];
  final setAdjusts = <SubjectAdjust>[];
  final setOutlines = <OutlineSettings>[];
  int endPreviewGestureCalls = 0;
  int togglePlaybackCalls = 0;
  final selectedTools = <EditorTool>[];
  final addedImageSubjects = <Uint8List>[];
  final selectedImageSubjectIds = <String?>[];
  final removedImageSubjectIds = <String>[];
  final subjectTransforms = <LayerTransform>[];
  final cropRects = <CropRect?>[];
  final alignedSubjects = <SubjectAlign>[];
  final drawBrushKinds = <DrawBrushKind>[];
  final drawBrushWidths = <double>[];
  final drawColors = <int>[];
  final addedDrawStrokes = <DrawStroke>[];
  int clearDrawStrokesCalls = 0;
  int stopPlaybackCalls = 0;
  final setTrimRangeCalls = <({int startMs, int endMs})>[];
  int resetTrimCalls = 0;
  final extraVisibleOnCurrentFrameCalls = <bool>[];
  final playbackModes = <PlaybackMode>[];
  final playbackSpeeds = <double>[];
  final onionSkinEnabledCalls = <bool>[];
  final keepComponentArmedCalls = <bool>[];
  final addedTextLayerIds = <String>[];
  final updatedTextLayers = <TextLayer>[];
  final removedTextLayerIds = <String>[];
  final selectedTextLayerIds = <String?>[];
  final beginEditingTextLayerIds = <String>[];
  int endEditingTextLayerCalls = 0;
  int _textLayerSeq = 0;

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
    int? lastEncodedBytes,
    bool updateLastEncodedBytes = false,
    bool? onionSkinEnabled,
    bool? keepComponentArmed,
    String? selectedTextLayerId,
    bool updateSelectedTextLayerId = false,
    String? editingTextLayerId,
    bool updateEditingTextLayerId = false,
  }) {
    final nextProject = project ?? _session.project;
    final nextFrameIndex = frameIndex ?? _session.frameIndex;
    return AnimatedEditorSession(
      project: nextProject,
      frameIndex: nextFrameIndex,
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
      drawStrokes: nextProject.drawStrokesOnFrame(nextFrameIndex),
      textLayers: nextProject.textLayersOnFrame(nextFrameIndex),
      selectedTextLayerId: updateSelectedTextLayerId
          ? selectedTextLayerId
          : _session.selectedTextLayerId,
      editingTextLayerId: updateEditingTextLayerId
          ? editingTextLayerId
          : _session.editingTextLayerId,
      drawBrushKind: drawBrushKind ?? _session.drawBrushKind,
      drawBrushWidth: drawBrushWidth ?? _session.drawBrushWidth,
      drawColorArgb: drawColorArgb ?? _session.drawColorArgb,
      lastEncodedBytes: updateLastEncodedBytes
          ? lastEncodedBytes
          : _session.lastEncodedBytes,
      onionSkinEnabled: onionSkinEnabled ?? _session.onionSkinEnabled,
      keepComponentArmed: keepComponentArmed ?? _session.keepComponentArmed,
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
  void setCropRect(CropRect? rect) {
    cropRects.add(rect);
  }

  @override
  void alignSelectedSubject(SubjectAlign align) {
    alignedSubjects.add(align);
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
      drawStrokes: () => [..._session.drawStrokes, stroke],
    );
    _emit(_copy(project: _session.project.copyWith(frames: frames)));
  }

  @override
  void clearDrawStrokes() {
    clearDrawStrokesCalls++;
    final frames = [..._session.project.frames];
    frames[_session.frameIndex] = frames[_session.frameIndex].copyWith(
      drawStrokes: () => const [],
    );
    _emit(_copy(project: _session.project.copyWith(frames: frames)));
  }

  @override
  void setBrushMode(BrushMode mode) => _emit(_copy(brushMode: mode));

  @override
  void setBrushRadius(double radius) => _emit(_copy(brushRadius: radius));

  @override
  void setSubjectAdjust(SubjectAdjust adjust) {
    setAdjusts.add(adjust);
    _writeAdjust(adjust);
  }

  @override
  void previewSubjectAdjust(SubjectAdjust adjust) {
    previewedAdjusts.add(adjust);
    _writeAdjust(adjust);
  }

  void _writeAdjust(SubjectAdjust adjust) {
    final frames = [..._session.project.frames];
    frames[_session.frameIndex] = frames[_session.frameIndex].copyWith(
      adjust: adjust,
    );
    _emit(_copy(project: _session.project.copyWith(frames: frames)));
  }

  @override
  void setOutline(OutlineSettings outline) {
    setOutlines.add(outline);
    _emit(_copy(project: _session.project.copyWith(outline: outline)));
  }

  @override
  void previewOutline(OutlineSettings outline) {
    previewedOutlines.add(outline);
    _emit(_copy(project: _session.project.copyWith(outline: outline)));
  }

  @override
  void endPreviewGesture() {
    endPreviewGestureCalls++;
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
    final failure = saveFailure;
    if (failure != null) throw failure;
  }

  @override
  void setTrimRange({required int startMs, required int endMs}) {
    setTrimRangeCalls.add((startMs: startMs, endMs: endMs));
    final total = _session.project.totalDurationMs;
    final isFullRange = startMs == 0 && endMs == total;
    _emit(
      _copy(
        project: _session.project.copyWith(
          trimStartMs: isFullRange ? 0 : startMs,
          trimEndMs: isFullRange ? () => null : () => endMs,
        ),
        isDirty: true,
      ),
    );
  }

  @override
  void resetTrim() {
    resetTrimCalls++;
    _emit(
      _copy(
        project: _session.project.copyWith(
          trimStartMs: 0,
          trimEndMs: () => null,
        ),
        isDirty: true,
      ),
    );
  }

  @override
  void setPlaybackMode(PlaybackMode mode) {
    playbackModes.add(mode);
    _emit(_copy(project: _session.project.copyWith(playbackMode: mode)));
  }

  @override
  void setPlaybackSpeed(double speed) {
    playbackSpeeds.add(speed);
    _emit(_copy(project: _session.project.copyWith(playbackSpeed: speed)));
  }

  @override
  void setOnionSkinEnabled(bool enabled) {
    onionSkinEnabledCalls.add(enabled);
    _emit(_copy(onionSkinEnabled: enabled));
  }

  @override
  void setKeepComponentArmed(bool armed) {
    keepComponentArmedCalls.add(armed);
    _emit(_copy(keepComponentArmed: armed));
  }

  @override
  String addTextLayer() {
    _textLayerSeq++;
    final id = 'text-$_textLayerSeq';
    addedTextLayerIds.add(id);
    final layer = TextLayer(
      id: id,
      text: 'Tap to edit',
      fontFamily: EditorFonts.families.first,
      transform: const LayerTransform(
        offset: Offset(
          SubjectGeometry.canvasCentre,
          SubjectGeometry.canvasCentre,
        ),
      ),
    );
    final frames = [..._session.project.frames];
    final current = frames[_session.frameIndex];
    frames[_session.frameIndex] = current.copyWith(
      textLayers: () => [..._session.textLayers, layer],
    );
    _emit(
      _copy(
        project: _session.project.copyWith(frames: frames),
        selectedTextLayerId: id,
        updateSelectedTextLayerId: true,
        editingTextLayerId: id,
        updateEditingTextLayerId: true,
      ),
    );
    return id;
  }

  @override
  void updateTextLayer(TextLayer layer) {
    updatedTextLayers.add(layer);
    final frames = [..._session.project.frames];
    final current = frames[_session.frameIndex];
    final layers = [..._session.textLayers];
    final index = layers.indexWhere((item) => item.id == layer.id);
    if (index >= 0) {
      layers[index] = layer;
    }
    frames[_session.frameIndex] = current.copyWith(textLayers: () => layers);
    _emit(_copy(project: _session.project.copyWith(frames: frames)));
  }

  @override
  void removeTextLayer(String id) {
    removedTextLayerIds.add(id);
    final frames = [..._session.project.frames];
    final current = frames[_session.frameIndex];
    frames[_session.frameIndex] = current.copyWith(
      textLayers: () =>
          _session.textLayers.where((layer) => layer.id != id).toList(),
    );
    final clearSelected = _session.selectedTextLayerId == id;
    final clearEditing = _session.editingTextLayerId == id;
    _emit(
      _copy(
        project: _session.project.copyWith(frames: frames),
        selectedTextLayerId: clearSelected
            ? null
            : _session.selectedTextLayerId,
        updateSelectedTextLayerId: clearSelected,
        editingTextLayerId: clearEditing ? null : _session.editingTextLayerId,
        updateEditingTextLayerId: clearEditing,
      ),
    );
  }

  @override
  void selectTextLayer(String? id) {
    selectedTextLayerIds.add(id);
    _emit(_copy(selectedTextLayerId: id, updateSelectedTextLayerId: true));
  }

  @override
  void beginEditingTextLayer(String id) {
    beginEditingTextLayerIds.add(id);
    _emit(
      _copy(
        selectedTextLayerId: id,
        updateSelectedTextLayerId: true,
        editingTextLayerId: id,
        updateEditingTextLayerId: true,
      ),
    );
  }

  @override
  void endEditingTextLayer() {
    endEditingTextLayerCalls++;
    _emit(_copy(editingTextLayerId: null, updateEditingTextLayerId: true));
  }

  @override
  void setExtraVisibleOnCurrentFrame(bool visible) {
    extraVisibleOnCurrentFrameCalls.add(visible);
    final id = _session.selectedImageSubjectId;
    if (id == null) return;
    final frames = [..._session.project.frames];
    final current = frames[_session.frameIndex];
    final existing = current.extraPlacements[id];
    final placements = Map<String, ExtraFramePlacement>.from(
      current.extraPlacements,
    );
    placements[id] = ExtraFramePlacement(
      transform: existing?.transform ?? const LayerTransform(),
      visible: visible,
    );
    frames[_session.frameIndex] = current.copyWith(extraPlacements: placements);
    _emit(
      _copy(project: _session.project.copyWith(frames: frames), isDirty: true),
    );
  }
}

class _Harness {
  _Harness({
    required this.container,
    required this.controller,
    required this.popped,
  });

  final ProviderContainer container;
  final _FakeAnimatedEditorController controller;
  final List<Object?> popped;
}

Future<_Harness> _pumpFrameEditor(
  WidgetTester tester, {
  required ui.Image frameImage,
  bool isDirty = true,
  EditorTool tool = EditorTool.cutout,
  AnimatedEditorSession? session,
  double textScale = 1,
}) async {
  final resolvedSession =
      session ??
      _twoFrameSession(frameImage: frameImage, isDirty: isDirty, tool: tool);
  final controller = _FakeAnimatedEditorController(_args, resolvedSession);
  final container = ProviderContainer(
    overrides: [
      animatedEditorControllerProvider(_args).overrideWith(() => controller),
    ],
  );
  addTearDown(container.dispose);

  container.listen(animatedEditorControllerProvider(_args), (_, _) {});
  await container.read(animatedEditorControllerProvider(_args).future);

  final popped = <Object?>[];
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (context, state) => const SizedBox.shrink()),
      GoRoute(
        path: '/editor',
        builder: (context, state) => const FrameEditorScreen(
          packIdentifier: _packId,
          stickerId: _stickerId,
        ),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: buildAppTheme(Brightness.light),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pump();

  router.push<bool>('/editor').then(popped.add);
  await tester.pump();

  return _Harness(container: container, controller: controller, popped: popped);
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

  for (final size in [
    const Size(320, 420),
    const Size(844, 390),
    const Size(320, 740),
    const Size(390, 844),
    const Size(768, 1024),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'responsive animated workspace $size retains controls at large text',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final harness = await _pumpFrameEditor(
          tester,
          frameImage: frameImage,
          textScale: 2,
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
        final canvas = tester.getRect(
          find.byKey(const Key('frameEditorCanvasWorkspace')),
        );
        final inspector = tester.getRect(
          find.byKey(const Key('frameEditorInspector')),
        );
        if (size.width >= 1000 || (size.width >= 700 && size.height < 604)) {
          expect(inspector.width, 340);
          expect(inspector.left, greaterThanOrEqualTo(canvas.right));
        } else {
          expect(inspector.top, greaterThanOrEqualTo(canvas.bottom));
        }
        expect(
          tester.getRect(find.byKey(frameEditorSaveButton)).right,
          lessThanOrEqualTo(size.width),
        );
        for (final tool in [
          EditorTool.transform,
          EditorTool.cutout,
          EditorTool.crop,
          EditorTool.outline,
          EditorTool.text,
          EditorTool.draw,
        ]) {
          harness.controller.selectTool(tool);
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$tool at $size');
        }
        await _endTest(tester);
      },
    );
  }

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
    'Cutout, Crop, Outline, and Text tools exist on the six-tool rail',
    (tester) async {
      await _pumpFrameEditor(tester, frameImage: frameImage);

      expect(find.byKey(frameEditorCutoutTool), findsOneWidget);
      expect(find.byKey(frameEditorCropTool), findsOneWidget);
      expect(find.byKey(frameEditorOutlineTool), findsOneWidget);
      expect(find.byKey(frameEditorTextTool), findsOneWidget);
      expect(find.text('Cutout'), findsOneWidget);
      expect(find.text('Crop'), findsOneWidget);
      expect(find.text('Outline'), findsWidgets);
      expect(find.text('Text'), findsOneWidget);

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
    'rail finds Transform Cutout Crop Outline Draw; Draw shows slider, Transform shows flip',
    (tester) async {
      final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

      expect(find.byKey(frameEditorTransformTool), findsOneWidget);
      expect(find.byKey(frameEditorCutoutTool), findsOneWidget);
      expect(find.byKey(frameEditorCropTool), findsOneWidget);
      expect(find.byKey(frameEditorOutlineTool), findsOneWidget);
      expect(find.byKey(frameEditorDrawTool), findsOneWidget);
      expect(find.byKey(frameEditorTextTool), findsOneWidget);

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
      expect(find.text('Add an image to move it.'), findsNothing);
      expect(find.text('Flip horizontal'), findsOneWidget);
      expect(
        find.byKey(const Key('editorResetTransformButton')),
        findsOneWidget,
      );
      expect(find.byKey(editorAlignCenterButton), findsOneWidget);

      await _endTest(tester);
    },
  );

  testWidgets(
    'Crop sits between Cutout and Outline; tapping it selects crop and shows Reset crop',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

      expect(find.byKey(frameEditorCropTool), findsOneWidget);
      expect(find.text('Crop'), findsOneWidget);

      final cutoutX = tester.getTopLeft(find.byKey(frameEditorCutoutTool)).dx;
      final cropX = tester.getTopLeft(find.byKey(frameEditorCropTool)).dx;
      final outlineX = tester.getTopLeft(find.byKey(frameEditorOutlineTool)).dx;
      expect(cutoutX, lessThan(cropX));
      expect(cropX, lessThan(outlineX));

      await tester.ensureVisible(find.byKey(frameEditorCropTool));
      await tester.tap(find.byKey(frameEditorCropTool));
      await tester.pump();

      expect(harness.controller.selectedTools, [EditorTool.crop]);
      expect(find.byKey(const Key('editorResetCropButton')), findsOneWidget);
      expect(find.text('Reset crop'), findsOneWidget);
      expect(
        find.text('Drag the corners to crop. Two fingers move the view.'),
        findsOneWidget,
      );

      await _endTest(tester);
    },
  );

  testWidgets(
    'Align center invokes alignSelectedSubject(SubjectAlign.center)',
    (tester) async {
      final harness = await _pumpFrameEditor(
        tester,
        frameImage: frameImage,
        tool: EditorTool.transform,
      );

      await tester.ensureVisible(find.byKey(editorAlignCenterButton));
      await tester.tap(find.byKey(editorAlignCenterButton));
      await tester.pump();

      expect(harness.controller.alignedSubjects, [SubjectAlign.center]);

      await _endTest(tester);
    },
  );

  testWidgets('Reset crop invokes setCropRect(null) when a crop is set', (
    tester,
  ) async {
    final harness = await _pumpFrameEditor(
      tester,
      frameImage: frameImage,
      session: _session(
        frameImage: frameImage,
        tool: EditorTool.crop,
        cropRect: const CropRect(8, 8, 32, 32),
      ),
    );

    final reset = find.byKey(const Key('editorResetCropButton'));
    expect(tester.widget<OutlinedButton>(reset).onPressed, isNotNull);

    await tester.tap(reset);
    await tester.pump();

    expect(harness.controller.cropRects, [null]);

    await _endTest(tester);
  });

  testWidgets(
    'frameEditorPrimaryChip selects the primary via selectImageSubject(null)',
    (tester) async {
      const extra = ImageSubject(
        id: 'extra-a',
        sourceImageName: 'subject_extra-a.png',
      );
      final harness = await _pumpFrameEditor(
        tester,
        frameImage: frameImage,
        session: _session(
          frameImage: frameImage,
          imageSubjects: const [extra],
          selectedImageSubjectId: extra.id,
        ),
      );

      final primary = find.byKey(frameEditorPrimaryChip);
      expect(primary, findsOneWidget);
      expect(find.text('Animation'), findsOneWidget);
      expect(tester.widget<ChoiceChip>(primary).selected, isFalse);

      await tester.tap(primary);
      await tester.pump();

      expect(harness.controller.selectedImageSubjectIds, [null]);

      await _endTest(tester);
    },
  );

  testWidgets('tapping Text selects the text tool and shows Add text', (
    tester,
  ) async {
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

    await tester.ensureVisible(find.byKey(frameEditorTextTool));
    await tester.tap(find.byKey(frameEditorTextTool));
    await tester.pump();

    expect(harness.controller.selectedTools, [EditorTool.text]);
    expect(find.byKey(frameEditorAddTextButton), findsOneWidget);
    expect(find.text('Add text'), findsOneWidget);

    await _endTest(tester);
  });

  testWidgets('tapping Add text calls addTextLayer once', (tester) async {
    final harness = await _pumpFrameEditor(
      tester,
      frameImage: frameImage,
      tool: EditorTool.text,
    );

    expect(find.byKey(frameEditorAddTextButton), findsOneWidget);
    await tester.tap(find.byKey(frameEditorAddTextButton));
    await tester.pump();

    expect(harness.controller.addedTextLayerIds, hasLength(1));

    await _endTest(tester);
  });

  testWidgets('Add text is disabled while playing or saving', (tester) async {
    await _pumpFrameEditor(
      tester,
      frameImage: frameImage,
      session: _session(
        frameImage: frameImage,
        tool: EditorTool.text,
        isPlaying: true,
      ),
    );

    expect(
      tester
          .widget<OutlinedButton>(find.byKey(frameEditorAddTextButton))
          .onPressed,
      isNull,
    );

    await _endTest(tester);
  });

  testWidgets('selected text layer shows font chips, color, and delete', (
    tester,
  ) async {
    const layer = TextLayer(
      id: 't1',
      text: 'Hello',
      fontFamily: 'Bricolage Grotesque',
    );
    await _pumpFrameEditor(
      tester,
      frameImage: frameImage,
      session: _session(
        frameImage: frameImage,
        tool: EditorTool.text,
        frames: [
          FrameEditState(
            sourceImageName: animatedFrameAssetName(0),
            textLayers: [layer],
          ),
          FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        ],
        textLayers: const [layer],
        selectedTextLayerId: layer.id,
      ),
    );

    expect(
      find.byKey(const Key('frameEditorFontChoice_Bricolage Grotesque')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('frameEditorDeleteTextButton')),
      findsOneWidget,
    );
    expect(find.text('Color'), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget);

    await _endTest(tester);
  });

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
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

    await tester.tap(save);
    await tester.pump();

    expect(harness.controller.saveCalls, 1);
    expect(harness.popped, [true]);

    await _endTest(tester);
  });

  testWidgets('Save stays disabled when not dirty', (tester) async {
    await _pumpFrameEditor(tester, frameImage: frameImage, isDirty: false);

    final save = find.byKey(frameEditorSaveButton);
    expect(save, findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    await _endTest(tester);
  });

  testWidgets('trim bar sits under the timeline with RangeSlider and Reset', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpFrameEditor(tester, frameImage: frameImage);

    expect(find.byKey(frameEditorTrimBar), findsOneWidget);
    expect(find.byKey(frameEditorTrimRangeSlider), findsOneWidget);
    expect(find.byKey(frameEditorTrimResetButton), findsOneWidget);
    expect(find.byKey(frameEditorTrimStartSlider), findsNothing);
    expect(find.byKey(frameEditorTrimEndSlider), findsNothing);
    expect(find.byKey(frameEditorTrimApplyButton), findsNothing);

    final rangeSlider = tester.widget<RangeSlider>(
      find.byKey(frameEditorTrimRangeSlider),
    );
    expect(rangeSlider.values.start, 0);
    expect(rangeSlider.values.end, 200);
    expect(rangeSlider.max, 200);
    expect(find.text('0.0s'), findsOneWidget);
    expect(find.text('0.2s'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.byKey(frameEditorTrimResetButton))
          .onPressed,
      isNull,
    );

    final timelineIndex = tester.getTopLeft(find.byKey(frameEditorTimeline)).dy;
    final trimIndex = tester.getTopLeft(find.byKey(frameEditorTrimBar)).dy;
    final addImageIndex = tester
        .getTopLeft(find.byKey(const Key('editorAddImageButton')))
        .dy;
    expect(timelineIndex, lessThan(trimIndex));
    expect(trimIndex, lessThan(addImageIndex));

    await _endTest(tester);
  });

  testWidgets(
    'session trim window dims chips, enables Reset, and Reset calls resetTrim',
    (tester) async {
      final harness = await _pumpFrameEditor(
        tester,
        frameImage: frameImage,
        session: _session(
          frameImage: frameImage,
          durationsMs: const [100, 100, 100, 100],
          trimStartMs: 100,
          trimEndMs: 300,
        ),
      );

      expect(find.byKey(frameEditorTrimStartSlider), findsNothing);
      expect(find.byKey(frameEditorTrimEndSlider), findsNothing);
      expect(find.byKey(frameEditorTrimApplyButton), findsNothing);

      final rangeSlider = tester.widget<RangeSlider>(
        find.byKey(frameEditorTrimRangeSlider),
      );
      expect(rangeSlider.values.start, 100);
      expect(rangeSlider.values.end, 300);
      expect(rangeSlider.max, 400);

      Opacity opacityOf(int index) {
        return tester.widget<Opacity>(
          find.ancestor(
            of: find.byKey(frameEditorFrameKey(index)),
            matching: find.byType(Opacity),
          ),
        );
      }

      expect(opacityOf(0).opacity, 0.4);
      expect(opacityOf(1).opacity, 1.0);
      expect(opacityOf(2).opacity, 1.0);
      expect(opacityOf(3).opacity, 0.4);

      final reset = find.byKey(frameEditorTrimResetButton);
      expect(tester.widget<TextButton>(reset).onPressed, isNotNull);

      await tester.tap(reset);
      await tester.pump();

      expect(harness.controller.resetTrimCalls, 1);

      await _endTest(tester);
    },
  );

  testWidgets(
    'RangeSlider onChangeEnd calls setTrimRange with a narrowed window',
    (tester) async {
      final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

      final rangeSlider = tester.widget<RangeSlider>(
        find.byKey(frameEditorTrimRangeSlider),
      );
      rangeSlider.onChangeEnd!(const RangeValues(50, 150));
      await tester.pump();

      expect(harness.controller.setTrimRangeCalls, hasLength(1));
      final call = harness.controller.setTrimRangeCalls.single;
      expect(call.startMs, 50);
      expect(call.endMs, 150);
      expect(call.endMs, greaterThan(call.startMs));

      final updated = tester.widget<RangeSlider>(
        find.byKey(frameEditorTrimRangeSlider),
      );
      expect(updated.values.start, 50);
      expect(updated.values.end, 150);

      await _endTest(tester);
    },
  );

  testWidgets(
    'Hide on this frame records setExtraVisibleOnCurrentFrame(false)',
    (tester) async {
      const extra = ImageSubject(
        id: 'extra-a',
        sourceImageName: 'subject_extra-a.png',
      );
      final harness = await _pumpFrameEditor(
        tester,
        frameImage: frameImage,
        session: _session(
          frameImage: frameImage,
          imageSubjects: const [extra],
          selectedImageSubjectId: extra.id,
        ),
      );

      expect(find.byKey(frameEditorHideExtraOnFrameButton), findsOneWidget);
      expect(find.byKey(frameEditorShowExtraOnFrameButton), findsNothing);

      await tester.tap(find.byKey(frameEditorHideExtraOnFrameButton));
      await tester.pump();

      expect(harness.controller.extraVisibleOnCurrentFrameCalls, [false]);

      await _endTest(tester);
    },
  );

  testWidgets('hidden extra shows Show button and a dimmed chip, not Hide', (
    tester,
  ) async {
    const extra = ImageSubject(
      id: 'extra-a',
      sourceImageName: 'subject_extra-a.png',
    );
    await _pumpFrameEditor(
      tester,
      frameImage: frameImage,
      session: _session(
        frameImage: frameImage,
        frames: const [
          FrameEditState(
            sourceImageName: 'frame_000.png',
            extraPlacements: {
              'extra-a': ExtraFramePlacement(
                transform: LayerTransform(),
                visible: false,
              ),
            },
          ),
          FrameEditState(sourceImageName: 'frame_001.png'),
        ],
        imageSubjects: const [extra],
        selectedImageSubjectId: extra.id,
      ),
    );

    expect(find.byKey(frameEditorShowExtraOnFrameButton), findsOneWidget);
    expect(find.byKey(frameEditorHideExtraOnFrameButton), findsNothing);
    expect(find.byKey(frameEditorExtraChip(extra.id)), findsOneWidget);

    final dimmed = tester.widget<Opacity>(
      find.ancestor(
        of: find.byKey(frameEditorExtraChip(extra.id)),
        matching: find.byType(Opacity),
      ),
    );
    expect(dimmed.opacity, 0.4);

    await _endTest(tester);
  });

  testWidgets(
    'extra chips exist for every imageSubject and tap selects that id',
    (tester) async {
      const extras = [
        ImageSubject(id: 'extra-a', sourceImageName: 'subject_extra-a.png'),
        ImageSubject(id: 'extra-b', sourceImageName: 'subject_extra-b.png'),
      ];
      final harness = await _pumpFrameEditor(
        tester,
        frameImage: frameImage,
        session: _session(frameImage: frameImage, imageSubjects: extras),
      );

      expect(find.byKey(frameEditorExtraChip('extra-a')), findsOneWidget);
      expect(find.byKey(frameEditorExtraChip('extra-b')), findsOneWidget);
      expect(find.text('Image 1'), findsOneWidget);
      expect(find.text('Image 2'), findsOneWidget);

      await tester.tap(find.byKey(frameEditorExtraChip('extra-b')));
      await tester.pump();

      expect(harness.controller.selectedImageSubjectIds, ['extra-b']);

      await _endTest(tester);
    },
  );

  testWidgets(
    'playback mode, speed, onion, and keep keys are in a loaded session',
    (tester) async {
      await _pumpFrameEditor(tester, frameImage: frameImage);

      expect(find.byKey(frameEditorPlaybackMode), findsOneWidget);
      expect(find.byKey(frameEditorPlaybackSpeed), findsOneWidget);
      expect(find.byKey(frameEditorOnionSkinToggle), findsOneWidget);
      expect(find.byKey(frameEditorKeepComponentButton), findsOneWidget);
      expect(find.text('Forward'), findsOneWidget);
      expect(find.text('Reverse'), findsOneWidget);
      expect(find.text('Boomerang'), findsOneWidget);
      expect(find.text('0.5×'), findsOneWidget);
      expect(find.text('1×'), findsOneWidget);
      expect(find.text('1.5×'), findsOneWidget);
      expect(find.text('2×'), findsOneWidget);
      expect(find.text('Keep area'), findsOneWidget);

      await _endTest(tester);
    },
  );

  testWidgets(
    'export size meter shows 142 / 500 KB when lastEncodedBytes is set',
    (tester) async {
      await _pumpFrameEditor(
        tester,
        frameImage: frameImage,
        session: _session(frameImage: frameImage, lastEncodedBytes: 142 * 1024),
      );

      expect(find.byKey(exportSizeMeterKey), findsOneWidget);
      expect(find.text('142 / 500 KB'), findsOneWidget);

      await _endTest(tester);
    },
  );

  testWidgets('playback, onion, and keep controls record controller calls', (
    tester,
  ) async {
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

    await tester.tap(find.text('Reverse'));
    await tester.pump();
    expect(harness.controller.playbackModes, [PlaybackMode.reverse]);

    await tester.ensureVisible(find.text('2×'));
    await tester.tap(find.text('2×'));
    await tester.pump();
    expect(harness.controller.playbackSpeeds, [2.0]);

    await tester.tap(find.byKey(frameEditorOnionSkinToggle));
    await tester.pump();
    expect(harness.controller.onionSkinEnabledCalls, [true]);

    await tester.ensureVisible(find.byKey(frameEditorKeepComponentButton));
    await tester.tap(find.byKey(frameEditorKeepComponentButton));
    await tester.pump();
    expect(harness.controller.keepComponentArmedCalls, [true]);
    expect(find.text('Tap the part to keep'), findsOneWidget);

    await _endTest(tester);
  });

  testWidgets('Close on a dirty editor asks before discarding', (tester) async {
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

    await tester.tap(find.byKey(frameEditorCloseButton));
    await tester.pump();
    // The sheet's enter transition (~250ms) has to finish before its buttons
    // sit at their final, hit-testable offsets.
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Discard changes?'), findsOneWidget);

    await tester.tap(find.byKey(const Key('editorKeepEditingButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(FrameEditorCanvas), findsOneWidget);
    expect(harness.popped, isEmpty);

    await tester.tap(find.byKey(frameEditorCloseButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('editorDiscardButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(FrameEditorCanvas), findsNothing);
    expect(harness.popped, [null]);

    await _endTest(tester);
  });

  testWidgets('Close on a clean editor pops without asking', (tester) async {
    final harness = await _pumpFrameEditor(
      tester,
      frameImage: frameImage,
      isDirty: false,
    );

    await tester.tap(find.byKey(frameEditorCloseButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(FrameEditorCanvas), findsNothing);
    expect(harness.popped, [null]);

    await _endTest(tester);
  });

  testWidgets('a failed save shows the reason with Close and Try again', (
    tester,
  ) async {
    const failureMessage = 'Over 500 KB — trim it';
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);
    harness.controller.saveFailure = const AnimatedEditorExportException(
      'too_large',
      failureMessage,
    );

    await tester.tap(find.byKey(frameEditorSaveButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('This sticker did not save'), findsOneWidget);
    expect(find.text(failureMessage), findsOneWidget);
    expect(harness.controller.saveCalls, 1);

    await tester.tap(find.byKey(frameEditorSaveFailureClose));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('This sticker did not save'), findsNothing);
    expect(find.byType(FrameEditorCanvas), findsOneWidget);
    expect(harness.popped, isEmpty);
    // Still dirty, so Save is still offered.
    expect(
      tester.widget<FilledButton>(find.byKey(frameEditorSaveButton)).onPressed,
      isNotNull,
    );

    await tester.tap(find.byKey(frameEditorSaveButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.controller.saveCalls, 2);

    // Let the retry succeed: it saves again and pops the editor.
    harness.controller.saveFailure = null;
    await tester.tap(find.byKey(frameEditorSaveFailureRetry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(harness.controller.saveCalls, 3);
    expect(find.byType(FrameEditorCanvas), findsNothing);
    expect(harness.popped, [true]);

    await _endTest(tester);
  });

  testWidgets('an unnamed save failure falls back to generic copy', (
    tester,
  ) async {
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);
    harness.controller.saveFailure = StateError('disk gone');

    await tester.tap(find.byKey(frameEditorSaveButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.text('Something went wrong while saving — try again'),
      findsOneWidget,
    );
    expect(harness.popped, isEmpty);

    await tester.tap(find.byKey(frameEditorSaveFailureClose));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(FrameEditorCanvas), findsOneWidget);

    await _endTest(tester);
  });

  testWidgets('dragging an adjust slider previews and ends one gesture', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final harness = await _pumpFrameEditor(tester, frameImage: frameImage);

    final slider = find.byKey(editorAdjustBrightnessSlider);
    await tester.ensureVisible(slider);
    await tester.pump();
    await tester.drag(slider, const Offset(40, 0));
    await tester.pump();

    expect(harness.controller.previewedAdjusts, isNotEmpty);
    expect(harness.controller.setAdjusts, isEmpty);
    expect(harness.controller.endPreviewGestureCalls, 1);

    await _endTest(tester);
  });

  testWidgets('dragging the outline width slider previews one gesture', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final harness = await _pumpFrameEditor(
      tester,
      frameImage: frameImage,
      tool: EditorTool.outline,
    );

    // The animated project starts with the outline off, which disables the
    // width slider.
    await tester.tap(find.byKey(const Key('editorOutlineEnabledSwitch')));
    await tester.pump();
    harness.controller.setOutlines.clear();

    final slider = find.byKey(const Key('editorOutlineWidthSlider'));
    await tester.ensureVisible(slider);
    await tester.pump();
    await tester.drag(slider, const Offset(40, 0));
    await tester.pump();

    expect(harness.controller.previewedOutlines, isNotEmpty);
    expect(harness.controller.setOutlines, isEmpty);
    expect(harness.controller.endPreviewGestureCalls, 1);

    await _endTest(tester);
  });
}
