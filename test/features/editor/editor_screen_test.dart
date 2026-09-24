// Widget tests for EditorScreen: the loading/data/error states, tool rail +
// panel switching, brush slider wiring, undo/redo enablement, the save flow
// (happy path, failure + retry, double-tap guard), and the dirty-close
// confirmation.
//
// HARD RULES followed here (see .architect/m5-editor-0826/tasks/T8.md):
// - Bounded pumps only, never pumpAndSettle.
// - ProviderScope overrides mirror editor_state_test.dart's buildContainer
//   (appDatabaseProvider/fileStorageServiceProvider/segmentationServiceProvider),
//   plus a fake EditorExportService overriding editorExportServiceProvider.
// - dart:ui image decode (the source bootstrap inside EditorController.build)
//   is only ever awaited inside tester.runAsync, never directly inside a
//   testWidgets body — see editor_state_test.dart's header comment for why
//   (real native callbacks hang under the fake-async clock). Every test but
//   the loading-state one pre-resolves the controller's `build()` future via
//   tester.runAsync before pumping the widget, using an already-built
//   ProviderContainer handed to the tree via UncontrolledProviderScope.
//   Segmentation stays unavailable and no brush stroke is ever committed, so
//   no other dart:ui codec call happens once the widget is mounted (masks
//   stay null: persistWorkingState() then skips its own PNG encode too).
// - EditorScreen requires a GoRouter ancestor (`context.pop`/`context.pop`),
//   so every test pumps a minimal two-route GoRouter under MaterialApp.router
//   rather than a bare MaterialApp, and reads the popped result off the
//   `push` future instead of a bespoke navigator observer.
// - The fake export service's `renderAndSave` uses a real (Timer-backed)
//   delay, safely advanced by `tester.pump(duration)`, so the "Saving
//   sticker" dialog has a chance to be observed — see fakes.dart's
//   `importDelay` for the same reasoning; a zero-delay Future resolves
//   entirely on microtasks and would be gone before the first post-tap pump.
// - Tests never depend on T7's editor_canvas.dart internals: only its
//   presence (the EditorCanvas widget) is asserted.
// - Every test ends by pumping a SizedBox to flush zero-duration cleanup
//   timers before the framework's pending-timer leak check.
// - EditorController._mutations (the undo/redo/persist serialization queue)
//   is first assigned inside the runAsync warmup above, so it is a Future
//   whose completion is scheduled on the *real* zone forever after (every
//   later `_serialize` call chains off it, and each replacement Future is
//   itself created inside that same real-zone continuation). A plain
//   `tester.pump(duration)` never sees those continuations run — only real
//   event-loop turns do. So any tap that reaches undo(), redo() or
//   persistWorkingState() (the save flow) is settled with `_settle` below
//   (real-event-loop turns interleaved with pumps, bounded and
//   condition-checked) instead of a fixed `pump(duration)`. Tool selection,
//   the brush slider and the bottom-sheet buttons are plain synchronous
//   setters/Navigator.pop calls with no such queue, so a bounded
//   `pump(duration)` is enough for those.

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/di.dart';
import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/common/widgets/chat_sticker_preview.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/features/editor/editor_export_service.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/editor/editor_screen.dart';
import 'package:sticker_forge/features/editor/editor_state.dart';
import 'package:sticker_forge/features/editor/segmentation_service.dart';
import 'package:sticker_forge/features/editor/widgets/editor_canvas.dart';
import 'package:sticker_forge/features/editor/widgets/editor_color_picker.dart';
import 'package:sticker_forge/features/editor/widgets/export_size_meter.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';

import '../packs/fakes.dart';

const String _packId = 'pack-1';
const String _stickerId = 'sticker-1';
const int _sourceSide = 8;

/// Always reports unavailable by default: the host running these tests is
/// neither Android nor iOS, so the real service would too, but tests that
/// care about the "Auto cutout" affordance can opt in explicitly.
class _FakeSegmentationService extends SegmentationService {
  _FakeSegmentationService({this.available = false});

  bool available;

  @override
  Future<bool> get isAvailable async => available;

  @override
  Future<SegmentationResult?> segmentSubject(
    Uint8List rgba,
    int width,
    int height,
  ) async => null;
}

typedef _RenderAndSaveCall = ({
  String packIdentifier,
  String stickerId,
  EditorProject project,
});

/// Scriptable stand-in for the real export service: records every call and
/// optionally throws [exceptionToThrow] (settable between calls so a test
/// can fail once then let a retry succeed) after [renderDelay].
class _FakeEditorExportService extends EditorExportService {
  _FakeEditorExportService({
    this.exceptionToThrow,
    this.renderDelay = Duration.zero,
  }) : super(
         encoder: WebPEncoder(),
         storage: FileStorageService(
           rootProvider: () async => Directory.systemTemp,
         ),
         dao: PackDao(AppDatabase(NativeDatabase.memory())),
       );

  EditorExportException? exceptionToThrow;
  Duration renderDelay;

  final List<_RenderAndSaveCall> calls = [];

  @override
  Future<Sticker> renderAndSave({
    required String packIdentifier,
    required String stickerId,
    required EditorProject project,
  }) async {
    calls.add((
      packIdentifier: packIdentifier,
      stickerId: stickerId,
      project: project,
    ));
    if (renderDelay > Duration.zero) {
      await Future<void>.delayed(renderDelay);
    }
    final error = exceptionToThrow;
    if (error != null) throw error;
    final file = File(
      '${Directory.systemTemp.path}/sticker_forge_test/$stickerId.webp',
    );
    await file.parent.create(recursive: true);
    await file.writeAsBytes(Uint8List.fromList(List<int>.filled(64, 1)));
    return Sticker(
      id: stickerId,
      filePath: file.path,
      emojis: const [],
      sortOrder: 0,
    );
  }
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

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

/// Real-event-loop turns interleaved with pumps until [ready] holds — see
/// the file header for why anything touching `EditorController._mutations`
/// needs this instead of a fixed `pump(duration)`.
Future<void> _settle(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100 && !ready(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    // A duration (not a bare pump()) so fake-clock-driven UI transitions
    // (the saving dialog's dismiss animation, etc.) advance alongside the
    // real-zone continuation each turn unblocks.
    await tester.pump(const Duration(milliseconds: 16));
  }
  if (!ready()) {
    fail('editor screen never reached the state this test waits for');
  }
}

EditorArgs _args() =>
    const EditorArgs(packIdentifier: _packId, stickerId: _stickerId);

/// Records every call sent over the platform method channel (haptics,
/// clipboard, etc.) — used to assert the peel-to-save animation's
/// `HapticFeedback.mediumImpact`/`lightImpact` calls fire in order. Reset in
/// an `addTearDown` so a later test's default handler isn't left clobbered.
List<MethodCall> _capturePlatformCalls() {
  final calls = <MethodCall>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        calls.add(call);
        return null;
      });
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });
  return calls;
}

/// The `HapticFeedbackType.*` argument of every recorded
/// `HapticFeedback.vibrate` platform call, in call order.
List<Object?> _hapticTypes(List<MethodCall> calls) => calls
    .where((call) => call.method == 'HapticFeedback.vibrate')
    .map((call) => call.arguments)
    .toList();

/// Everything a test needs after the screen is on screen: the resolved
/// container (for session/notifier assertions), the fake export service
/// (for call assertions), and the in-flight `push` future so a test can
/// assert what the screen popped with.
class _Harness {
  _Harness({
    required this.container,
    required this.exportService,
    required this.pushResult,
  });

  final ProviderContainer container;
  final _FakeEditorExportService exportService;
  final Future<bool?> pushResult;

  EditorSession session() =>
      container.read(editorControllerProvider(_args())).requireValue;
}

/// Builds a fully-resolved controller (via [WidgetTester.runAsync], so the
/// source image's real dart:ui decode never touches the fake-async clock),
/// then pumps [EditorScreen] behind a minimal GoRouter that can pop it.
Future<_Harness> _pumpEditor(
  WidgetTester tester, {
  required Directory tempDir,
  required AppDatabase db,
  required Uint8List sourcePng,
  bool segmentationAvailable = false,
  EditorExportException? exportFailure,
  Duration renderDelay = Duration.zero,
  bool reducedMotion = false,
  double textScaleFactor = 1.0,
  Uint8List? imagePickBytes,
}) async {
  final storage = FileStorageService(rootProvider: () async => tempDir);
  final exportService = _FakeEditorExportService(
    exceptionToThrow: exportFailure,
    renderDelay: renderDelay,
  );

  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      fileStorageServiceProvider.overrideWithValue(storage),
      segmentationServiceProvider.overrideWithValue(
        _FakeSegmentationService(available: segmentationAvailable),
      ),
      editorExportServiceProvider.overrideWithValue(exportService),
      imagePickServiceProvider.overrideWithValue(
        FakeImagePickService(bytesToReturn: imagePickBytes),
      ),
    ],
  );
  addTearDown(container.dispose);

  final args = EditorArgs(
    packIdentifier: _packId,
    stickerId: _stickerId,
    initialImageBytes: sourcePng,
  );

  await tester.runAsync(() async {
    final provider = editorControllerProvider(args);
    // Never closed: keeps this autoDispose provider alive for the rest of
    // the test, exactly like editor_state_test.dart's sessionOf helper.
    container.listen(provider, (_, _) {});
    await container.read(provider.future);
  });

  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (context, state) => const SizedBox.shrink()),
      GoRoute(
        path: '/editor',
        builder: (context, state) =>
            const EditorScreen(packIdentifier: _packId, stickerId: _stickerId),
      ),
    ],
  );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      // WidgetsApp/MaterialApp don't wrap their own MediaQuery — they rely
      // on the ambient one — so this reaches EditorScreen's
      // MediaQuery.disableAnimationsOf check untouched.
      child: MediaQuery(
        data: MediaQueryData.fromView(tester.view).copyWith(
          disableAnimations: reducedMotion,
          textScaler: TextScaler.linear(textScaleFactor),
        ),
        child: MaterialApp.router(
          theme: buildAppTheme(Brightness.light),
          routerConfig: router,
        ),
      ),
    ),
  );

  final pushResult = router.push<bool>('/editor');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));

  return _Harness(
    container: container,
    exportService: exportService,
    pushResult: pushResult,
  );
}

void main() {
  late Uint8List sourcePng;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    // Encoded once, outside any test body: PNG encoding goes through a
    // dart:ui codec, which the fake-async clock inside testWidgets would
    // never complete (see editor_canvas_test.dart's setUpAll for the same
    // reasoning).
    sourcePng = await _buildPngBytes(_sourceSide, _sourceSide);
  });

  late Directory tempDir;
  late AppDatabase db;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync(
      'sticker_forge_editor_screen_',
    );
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  testWidgets(
    'loading shows a spinner, then renders the tool rail and canvas shell',
    (tester) async {
      final storage = FileStorageService(rootProvider: () async => tempDir);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          fileStorageServiceProvider.overrideWithValue(storage),
          segmentationServiceProvider.overrideWithValue(
            _FakeSegmentationService(),
          ),
          editorExportServiceProvider.overrideWithValue(
            _FakeEditorExportService(),
          ),
        ],
      );
      addTearDown(container.dispose);

      final args = EditorArgs(
        packIdentifier: _packId,
        stickerId: _stickerId,
        initialImageBytes: sourcePng,
      );
      final provider = editorControllerProvider(args);
      // Kicked off inside runAsync (but not awaited here): build() has to
      // start on the real zone so its dart:ui decode's continuation isn't
      // bound to the fake-async clock — see the file header for why. Not
      // awaiting lets the widget mount while the decode is still pending,
      // so the loading state below is real rather than skipped over.
      await tester.runAsync(() async {
        container.listen(provider, (_, _) {});
      });

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const SizedBox.shrink(),
          ),
          GoRoute(
            path: '/editor',
            builder: (context, state) => const EditorScreen(
              packIdentifier: _packId,
              stickerId: _stickerId,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: buildAppTheme(Brightness.light),
            routerConfig: router,
          ),
        ),
      );
      router.push('/editor');
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byKey(const Key('editorToolRail')), findsNothing);

      // The decode is a real dart:ui codec call: let it finish for real
      // rather than inside the widget test's fake-async pump.
      await tester.runAsync(() => container.read(provider.future));
      await tester.pump();

      expect(find.byType(EditorCanvas), findsOneWidget);
      expect(find.byKey(const Key('editorToolRail')), findsOneWidget);

      await _endTest(tester);
    },
  );

  testWidgets(
    'switching tools updates the visible panel and the controller tool',
    (tester) async {
      final harness = await _pumpEditor(
        tester,
        tempDir: tempDir,
        db: db,
        sourcePng: sourcePng,
      );

      expect(harness.session().tool, EditorTool.cutout);
      expect(find.byKey(const Key('editorBrushModeSelector')), findsOneWidget);
      expect(find.text('Flip horizontal'), findsNothing);

      await tester.tap(find.text('Transform'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(harness.session().tool, EditorTool.transform);
      expect(find.text('Flip horizontal'), findsOneWidget);
      expect(find.byKey(const Key('editorBrushModeSelector')), findsNothing);

      await _endTest(tester);
    },
  );

  testWidgets('dragging the brush radius slider updates the session', (
    tester,
  ) async {
    final harness = await _pumpEditor(
      tester,
      tempDir: tempDir,
      db: db,
      sourcePng: sourcePng,
    );

    final sliderFinder = find.byKey(const Key('editorBrushRadiusSlider'));
    expect(sliderFinder, findsOneWidget);
    final slider = tester.widget<Slider>(sliderFinder);
    slider.onChanged!(64.0);
    await tester.pump();

    expect(harness.session().brushRadius, 64.0);

    await _endTest(tester);
  });

  testWidgets('undo and redo enable/disable as history changes', (
    tester,
  ) async {
    final harness = await _pumpEditor(
      tester,
      tempDir: tempDir,
      db: db,
      sourcePng: sourcePng,
    );
    final undoButton = find.byKey(const Key('editorUndoButton'));
    final redoButton = find.byKey(const Key('editorRedoButton'));

    expect(find.byKey(editorLayersButton), findsOneWidget);
    expect(tester.widget<IconButton>(undoButton).onPressed, isNull);
    expect(tester.widget<IconButton>(redoButton).onPressed, isNull);

    await tester.tap(find.text('Transform'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('editorFlipHorizontalButton')));
    await tester.pump();

    expect(harness.session().canUndo, isTrue);
    expect(tester.widget<IconButton>(undoButton).onPressed, isNotNull);
    expect(tester.widget<IconButton>(redoButton).onPressed, isNull);

    await tester.tap(undoButton);
    await tester.pump();
    await _settle(tester, () => !harness.session().canUndo);

    expect(harness.session().canUndo, isFalse);
    expect(harness.session().canRedo, isTrue);
    expect(tester.widget<IconButton>(undoButton).onPressed, isNull);
    expect(tester.widget<IconButton>(redoButton).onPressed, isNotNull);

    await _endTest(tester);
  });

  group('crop tool', () {
    testWidgets(
      'the rail offers six tools in the frozen order and selecting Crop '
      'shows the crop panel',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );

        final rail = find.byKey(const Key('editorToolRail'));
        expect(rail, findsOneWidget);
        const labels = [
          'Transform',
          'Cutout',
          'Crop',
          'Outline',
          'Text',
          'Draw',
        ];
        final labelXs = [
          for (final label in labels)
            tester
                .getTopLeft(
                  find.descendant(of: rail, matching: find.text(label)),
                )
                .dx,
        ];
        for (var i = 1; i < labelXs.length; i++) {
          expect(
            labelXs[i],
            greaterThan(labelXs[i - 1]),
            reason: '${labels[i]} should sit to the right of ${labels[i - 1]}',
          );
        }

        await tester.tap(find.text('Crop'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(harness.session().tool, EditorTool.crop);
        expect(
          find.text('Drag the corners to crop. Two fingers move the view.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('editorResetCropButton')), findsOneWidget);

        await _endTest(tester);
      },
    );

    testWidgets('does not overflow when pumped at a narrow (400px) width', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pumpEditor(tester, tempDir: tempDir, db: db, sourcePng: sourcePng);

      expect(tester.takeException(), isNull);

      await _endTest(tester);
    });

    testWidgets(
      "'Reset crop' is disabled without a crop, enabled once one exists, and "
      'clears it via setCropRect(null) when tapped',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );
        final controller = harness.container.read(
          editorControllerProvider(_args()).notifier,
        );

        await tester.tap(find.text('Crop'));
        await tester.pump();

        final resetButtonFinder = find.byKey(
          const Key('editorResetCropButton'),
        );
        expect(
          tester.widget<OutlinedButton>(resetButtonFinder).onPressed,
          isNull,
        );

        controller.setCropRect(const CropRect(0, 0, 4, 4));
        await tester.pump();

        expect(harness.session().project.cropRect, isNotNull);
        expect(
          tester.widget<OutlinedButton>(resetButtonFinder).onPressed,
          isNotNull,
        );

        await tester.tap(resetButtonFinder);
        await tester.pump();

        expect(harness.session().project.cropRect, isNull);

        await _endTest(tester);
      },
    );
  });

  group('draw tool', () {
    testWidgets(
      'tapping Draw sets the tool and shows brush chips plus the width slider',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );

        await tester.ensureVisible(find.text('Draw'));
        await tester.tap(find.text('Draw'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(harness.session().tool, EditorTool.draw);
        expect(find.byKey(const Key('editorDrawBrushPen')), findsOneWidget);
        expect(find.byKey(const Key('editorDrawBrushMarker')), findsOneWidget);
        expect(find.byKey(const Key('editorDrawBrushEraser')), findsOneWidget);
        expect(find.byKey(const Key('editorDrawWidthSlider')), findsOneWidget);

        await _endTest(tester);
      },
    );

    testWidgets(
      'tapping Marker sets drawBrushKind and does not create a history entry',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );

        await tester.ensureVisible(find.text('Draw'));
        await tester.tap(find.text('Draw'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(harness.session().canUndo, isFalse);
        expect(harness.session().drawBrushKind, DrawBrushKind.pen);

        await tester.tap(find.byKey(const Key('editorDrawBrushMarker')));
        await tester.pump();

        expect(harness.session().drawBrushKind, DrawBrushKind.marker);
        expect(harness.session().canUndo, isFalse);

        await _endTest(tester);
      },
    );
  });

  group('text panel', () {
    testWidgets(
      'a selected layer shows backgrounds, fill swatches, and a color picker',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );
        final controller = harness.container.read(
          editorControllerProvider(_args()).notifier,
        );

        controller.selectTool(EditorTool.text);
        controller.addTextLayer();
        await tester.pump();

        expect(
          find.byKey(const Key('editorTextBackgroundNone')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('editorTextBackgroundWhite')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('editorTextBackgroundDark')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('editorTextBackgroundTextColor')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('editorTextBackgroundCustom')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('editorColorPickerButton')),
          findsAtLeastNWidgets(1),
        );

        await tester.ensureVisible(
          find.byKey(const Key('editorTextBackgroundWhite')),
        );
        await tester.tap(find.byKey(const Key('editorTextBackgroundWhite')));
        await tester.pump();

        expect(
          harness.session().project.textLayers.single.backgroundKind,
          TextBackgroundKind.white,
        );

        const blackArgb = 0xFF000000;
        final blackSwatch = find.byKey(
          Key('editorColorSwatch_${blackArgb.toRadixString(16)}'),
        );
        await tester.ensureVisible(blackSwatch);
        await tester.tap(blackSwatch);
        await tester.pump();

        expect(
          harness.session().project.textLayers.single.colorArgb,
          blackArgb,
        );

        await _endTest(tester);
      },
    );
  });

  group('layers sheet', () {
    Future<void> _openLayersSheet(WidgetTester tester) async {
      await tester.tap(find.byKey(editorLayersButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets(
      'a new sticker lists a single Photo row keyed editorLayerRow_primary',
      (tester) async {
        await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );

        expect(find.byKey(editorLayersButton), findsOneWidget);
        await _openLayersSheet(tester);

        expect(find.byKey(editorLayersSheet), findsOneWidget);
        expect(find.text('Layers'), findsOneWidget);
        expect(find.byType(ReorderableListView), findsOneWidget);
        expect(find.byKey(const Key('editorLayerRow_primary')), findsOneWidget);

        final tiles = tester.widgetList<ListTile>(find.byType(ListTile));
        expect(tiles, hasLength(1));
        expect((tiles.single.title! as Text).data, 'Photo');
        expect(tiles.single.selected, isTrue);

        await _endTest(tester);
      },
    );

    testWidgets(
      'after addTextLayer the text row sits above Photo; tapping it selects '
      'the layer, switches to the text tool, and closes the sheet',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );
        final controller = harness.container.read(
          editorControllerProvider(_args()).notifier,
        );

        final textId = controller.addTextLayer();
        await tester.pump();
        expect(harness.session().tool, isNot(EditorTool.text));

        await _openLayersSheet(tester);

        final textRow = find.byKey(Key('editorLayerRow_$textId'));
        final photoRow = find.byKey(const Key('editorLayerRow_primary'));
        expect(textRow, findsOneWidget);
        expect(photoRow, findsOneWidget);
        expect(
          tester.getTopLeft(textRow).dy,
          lessThan(tester.getTopLeft(photoRow).dy),
        );

        await tester.tap(textRow);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(harness.session().selectedTextLayerId, textId);
        expect(harness.session().tool, EditorTool.text);
        expect(find.byKey(editorLayersSheet), findsNothing);

        await _endTest(tester);
      },
    );
  });

  group('editor chrome', () {
    testWidgets('tapping Chat preview wraps the canvas in ChatStickerPreview', (
      tester,
    ) async {
      await _pumpEditor(tester, tempDir: tempDir, db: db, sourcePng: sourcePng);

      expect(find.byKey(editorChatPreviewButton), findsOneWidget);
      expect(find.byKey(chatStickerPreview), findsNothing);
      expect(find.byKey(editorLayersButton), findsOneWidget);
      expect(find.byKey(const Key('editorUndoButton')), findsOneWidget);
      expect(find.byKey(const Key('editorSaveButton')), findsOneWidget);

      await tester.tap(find.byKey(editorChatPreviewButton));
      await tester.pump();

      expect(find.byKey(chatStickerPreview), findsOneWidget);
      expect(find.byType(EditorCanvas), findsOneWidget);

      await _endTest(tester);
    });

    testWidgets(
      'the Transform panel exposes align-center and the three adjust sliders',
      (tester) async {
        await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );

        await tester.tap(find.text('Transform'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byKey(editorAlignCenterButton), findsOneWidget);
        expect(find.byKey(editorAdjustBrightnessSlider), findsOneWidget);
        expect(find.byKey(editorAdjustContrastSlider), findsOneWidget);
        expect(find.byKey(editorAdjustSaturationSlider), findsOneWidget);
        expect(find.text('Flip horizontal'), findsOneWidget);
        expect(
          find.byKey(const Key('editorResetTransformButton')),
          findsOneWidget,
        );

        await _endTest(tester);
      },
    );

    testWidgets(
      'one brightness drag previews live and leaves exactly one undo step',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );

        await tester.tap(find.text('Transform'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final slider = find.byKey(editorAdjustBrightnessSlider);
        await tester.ensureVisible(slider);
        await tester.pump();

        expect(harness.session().project.adjust.brightness, 0);
        expect(harness.session().canUndo, isFalse);

        // Hand-driven so the drag emits several onChanged ticks, the way a
        // real finger does — one tester.drag would prove nothing about
        // coalescing.
        final gesture = await tester.startGesture(tester.getCenter(slider));
        await gesture.moveBy(const Offset(24, 0));
        await tester.pump();
        final afterFirstTick = harness.session().project.adjust.brightness;
        await gesture.moveBy(const Offset(24, 0));
        await tester.pump();
        final afterSecondTick = harness.session().project.adjust.brightness;
        await gesture.up();
        await tester.pump();

        expect(afterFirstTick, greaterThan(0));
        expect(
          afterSecondTick,
          greaterThan(afterFirstTick),
          reason: 'the drag must emit more than one preview tick',
        );
        expect(harness.session().canUndo, isTrue);

        await tester.tap(find.byKey(const Key('editorUndoButton')));
        await tester.pump();
        await _settle(
          tester,
          () => harness.session().project.adjust.brightness == 0,
        );

        // One undo undid the whole drag, and there is nothing left to undo.
        expect(harness.session().project.adjust.brightness, 0);
        expect(harness.session().canUndo, isFalse);

        await _endTest(tester);
      },
    );

    testWidgets(
      'Duplicate is disabled with only the primary selected and enabled '
      'after addTextLayer',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );
        final controller = harness.container.read(
          editorControllerProvider(_args()).notifier,
        );

        await tester.tap(find.text('Transform'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final duplicate = find.byKey(editorDuplicateLayerButton);
        expect(duplicate, findsOneWidget);
        expect(tester.widget<OutlinedButton>(duplicate).onPressed, isNull);

        controller.addTextLayer();
        await tester.pump();

        expect(tester.widget<OutlinedButton>(duplicate).onPressed, isNotNull);

        await _endTest(tester);
      },
    );

    testWidgets('the Outline panel includes EditorColorPickerButton', (
      tester,
    ) async {
      await _pumpEditor(tester, tempDir: tempDir, db: db, sourcePng: sourcePng);

      await tester.tap(find.text('Outline'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(EditorColorPickerButton), findsOneWidget);
      expect(
        find.byKey(const Key('editorOutlineEnabledSwitch')),
        findsOneWidget,
      );

      await _endTest(tester);
    });

    testWidgets('the Cutout panel has Invert and Feather buttons', (
      tester,
    ) async {
      await _pumpEditor(tester, tempDir: tempDir, db: db, sourcePng: sourcePng);

      expect(find.byKey(editorInvertMaskButton), findsOneWidget);
      expect(find.byKey(editorFeatherMaskButton), findsOneWidget);

      await _endTest(tester);
    });

    testWidgets(
      'Keep area arms tap-to-keep without a history entry and relabels',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );

        final keepButton = find.byKey(editorKeepComponentButton);
        await tester.ensureVisible(keepButton);
        expect(keepButton, findsOneWidget);
        expect(find.text('Keep area'), findsOneWidget);
        expect(harness.session().keepComponentArmed, isFalse);
        expect(harness.session().canUndo, isFalse);

        await tester.tap(keepButton);
        await tester.pump();

        expect(harness.session().keepComponentArmed, isTrue);
        expect(harness.session().canUndo, isFalse);
        expect(find.text('Tap the part to keep'), findsOneWidget);

        await tester.tap(keepButton);
        await tester.pump();

        expect(harness.session().keepComponentArmed, isFalse);
        expect(harness.session().canUndo, isFalse);
        expect(find.text('Keep area'), findsOneWidget);

        await _endTest(tester);
      },
    );
  });

  group('image chrome', () {
    testWidgets('Add image picks bytes and Remove deletes the extra', (
      tester,
    ) async {
      final harness = await _pumpEditor(
        tester,
        tempDir: tempDir,
        db: db,
        sourcePng: sourcePng,
        imagePickBytes: sourcePng,
      );

      expect(find.byKey(const Key('editorAddImageButton')), findsOneWidget);
      expect(find.text('Image'), findsNothing);

      await tester.tap(find.byKey(const Key('editorAddImageButton')));
      await _settle(tester, () => harness.session().extraSubjects.length == 1);
      expect(harness.session().extraSubjects, hasLength(1));
      expect(harness.session().tool, EditorTool.transform);
      expect(find.text('Flip horizontal'), findsOneWidget);
      expect(find.byKey(const Key('editorRemoveImageButton')), findsOneWidget);

      await tester.tap(find.byKey(const Key('editorRemoveImageButton')));
      await tester.pump();
      expect(harness.session().extraSubjects, isEmpty);

      await _endTest(tester);
    });

    testWidgets('a cancelled pick does not add an extra', (tester) async {
      final harness = await _pumpEditor(
        tester,
        tempDir: tempDir,
        db: db,
        sourcePng: sourcePng,
        imagePickBytes: null,
      );

      await tester.tap(find.byKey(const Key('editorAddImageButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(harness.session().extraSubjects, isEmpty);

      await _endTest(tester);
    });
  });

  group('responsive layout', () {
    testWidgets(
      'lays out cleanly at a short/narrow viewport (384x832) with a 1.3x '
      'text scale while cycling through every tool',
      (tester) async {
        tester.view.physicalSize = const Size(384, 832);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
          textScaleFactor: 1.3,
        );
        expect(tester.takeException(), isNull);

        for (final label in [
          'Crop',
          'Transform',
          'Outline',
          'Text',
          'Draw',
          'Cutout',
        ]) {
          await tester.ensureVisible(find.text(label));
          await tester.tap(find.text(label));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.takeException(), isNull);
        }

        await _endTest(tester);
      },
    );

    for (final size in [
      const Size(320, 640),
      const Size(768, 1024),
      const Size(1440, 900),
      const Size(844, 390),
      const Size(320, 420),
    ]) {
      testWidgets('responsive workspace at $size preserves accessible tools', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
          textScaleFactor: 1.5,
        );
        final usesInspector =
            size.width >= 1000 || (size.width >= 700 && size.height < 556);
        expect(
          find.byKey(const Key('editorSideInspector')),
          usesInspector ? findsOneWidget : findsNothing,
        );
        if (usesInspector) {
          expect(
            tester.getSize(find.byKey(const Key('editorSideInspector'))).width,
            340,
          );
          expect(
            tester.getTopLeft(find.byType(EditorCanvas)).dx,
            lessThan(
              tester
                  .getTopLeft(find.byKey(const Key('editorSideInspector')))
                  .dx,
            ),
          );
        }
        final appBar = find.byType(AppBar);
        expect(
          find.descendant(of: appBar, matching: find.byKey(editorLayersButton)),
          findsNothing,
        );
        expect(
          find.descendant(
            of: appBar,
            matching: find.byKey(const Key('editorSaveButton')),
          ),
          findsOneWidget,
        );
        for (final tool in EditorTool.values.where(
          (tool) => tool != EditorTool.image,
        )) {
          harness.container
              .read(editorControllerProvider(_args()).notifier)
              .selectTool(tool);
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$tool at $size');
        }
        await _endTest(tester);
      });
    }

    testWidgets(
      'a tall viewport (412x915) still gets the old fixed 232 panel height',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
        );
        expect(tester.takeException(), isNull);

        final box = tester.widget<SizedBox>(
          find.byKey(const Key('editorToolPanelHeightBox')),
        );
        expect(box.height, 232.0);

        await _endTest(tester);
      },
    );
  });

  group('save flow', () {
    testWidgets(
      'happy path persists, calls renderAndSave once with the right ids, plays '
      'the peel animation with haptics in order, and pops with true',
      (tester) async {
        final platformCalls = _capturePlatformCalls();
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
          renderDelay: const Duration(milliseconds: 30),
        );
        expect(harness.session().isDirty, isTrue);

        await tester.tap(find.byKey(const Key('editorSaveButton')));
        await tester.pump();
        expect(find.text('Saving sticker'), findsOneWidget);

        await _settle(
          tester,
          () => find.text('Saving sticker').evaluate().isEmpty,
        );

        expect(harness.exportService.calls, hasLength(1));
        expect(harness.exportService.calls.single.packIdentifier, _packId);
        expect(harness.exportService.calls.single.stickerId, _stickerId);
        expect(harness.session().isDirty, isFalse);

        // The overlay mounts on the next frame after the dialog closes,
        // firing the "lift off the sheet" haptic in its initState.
        await tester.pump();
        expect(find.byKey(const Key('editorPeelOverlay')), findsOneWidget);
        expect(_hapticTypes(platformCalls), [
          'HapticFeedbackType.mediumImpact',
        ]);

        // Phase 1 "peel" (~180ms).
        await tester.pump(const Duration(milliseconds: 180));
        expect(find.byKey(const Key('editorPeelOverlay')), findsOneWidget);
        expect(_hapticTypes(platformCalls), [
          'HapticFeedbackType.mediumImpact',
        ]);

        // Phase 2 "fly away" (~270ms) completes the animation, firing the
        // closing haptic and letting the editor pop.
        await tester.pump(const Duration(milliseconds: 270));
        await tester.pump();

        expect(find.byKey(const Key('editorPeelOverlay')), findsNothing);
        expect(_hapticTypes(platformCalls), [
          'HapticFeedbackType.mediumImpact',
          'HapticFeedbackType.lightImpact',
        ]);
        expect(await harness.pushResult, isTrue);

        await _endTest(tester);
      },
    );

    testWidgets(
      'after a successful save the export size meter is present with bytes',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
          renderDelay: const Duration(milliseconds: 30),
        );
        expect(find.byKey(exportSizeMeterKey), findsNothing);
        expect(harness.session().lastEncodedBytes, isNull);

        await tester.tap(find.byKey(const Key('editorSaveButton')));
        await tester.pump();
        await _settle(tester, () => harness.session().lastEncodedBytes != null);
        await tester.pump();

        expect(harness.session().lastEncodedBytes, greaterThan(0));
        expect(find.byKey(exportSizeMeterKey), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 180));
        await tester.pump(const Duration(milliseconds: 270));
        await tester.pump();

        await _endTest(tester);
      },
    );

    testWidgets(
      'reduced motion skips the peel overlay and haptics entirely, still pops true',
      (tester) async {
        final platformCalls = _capturePlatformCalls();
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
          renderDelay: const Duration(milliseconds: 30),
          reducedMotion: true,
        );

        await tester.tap(find.byKey(const Key('editorSaveButton')));
        await tester.pump();
        await _settle(
          tester,
          () => find.text('Saving sticker').evaluate().isEmpty,
        );

        // No extra latency budget spent on an overlay that never mounts.
        await tester.pump();

        expect(find.byKey(const Key('editorPeelOverlay')), findsNothing);
        expect(_hapticTypes(platformCalls), isEmpty);
        expect(await harness.pushResult, isTrue);

        await _endTest(tester);
      },
    );

    testWidgets('a second tap while saving is ignored', (tester) async {
      final harness = await _pumpEditor(
        tester,
        tempDir: tempDir,
        db: db,
        sourcePng: sourcePng,
        renderDelay: const Duration(milliseconds: 50),
      );

      final saveButton = find.byKey(const Key('editorSaveButton'));
      await tester.tap(saveButton);
      // The progress dialog's barrier now covers this button — the second
      // tap can't even hit it, corroborating the guard rather than
      // something to warn about.
      await tester.tap(saveButton, warnIfMissed: false);
      await tester.pump();
      await _settle(
        tester,
        () => find.text('Saving sticker').evaluate().isEmpty,
      );

      expect(harness.exportService.calls, hasLength(1));

      await _endTest(tester);
    });

    testWidgets(
      'a failure shows the message with Close/Try again; Close does not rerun, Try again reruns once',
      (tester) async {
        const failureMessage = 'Rendering failed — try again';
        final platformCalls = _capturePlatformCalls();
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
          renderDelay: const Duration(milliseconds: 30),
          exportFailure: const EditorExportException(
            'render_failed',
            failureMessage,
          ),
        );

        await tester.tap(find.byKey(const Key('editorSaveButton')));
        await tester.pump();
        await _settle(
          tester,
          () => find.text('This sticker did not save').evaluate().isNotEmpty,
        );
        // The failure sheet's slide-up transition (~250ms) has to finish
        // before its buttons sit at their final, hit-testable offsets.
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('This sticker did not save'), findsOneWidget);
        expect(find.text(failureMessage), findsOneWidget);
        expect(harness.exportService.calls, hasLength(1));
        // A failed save never shows the peel overlay or fires its haptics.
        expect(find.byKey(const Key('editorPeelOverlay')), findsNothing);
        expect(_hapticTypes(platformCalls), isEmpty);

        await tester.tap(find.byKey(const Key('editorSaveFailureCloseButton')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('This sticker did not save'), findsNothing);
        expect(harness.exportService.calls, hasLength(1));
        expect(find.byType(EditorCanvas), findsOneWidget);

        await tester.tap(find.byKey(const Key('editorSaveButton')));
        await tester.pump();
        await _settle(
          tester,
          () => find.text('This sticker did not save').evaluate().isNotEmpty,
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(harness.exportService.calls, hasLength(2));

        // Let the retry succeed.
        harness.exportService.exceptionToThrow = null;
        await tester.tap(find.byKey(const Key('editorSaveFailureRetryButton')));
        await tester.pump();
        // A successful save pops the whole screen — waiting on the call
        // count alone would race ahead of the export's own render delay and
        // the pop that follows it, since the fake service records the call
        // before awaiting that delay.
        await _settle(
          tester,
          () => find.byType(EditorCanvas).evaluate().isEmpty,
        );

        expect(harness.exportService.calls, hasLength(3));
        expect(await harness.pushResult, isTrue);
        // The eventual successful retry still plays the full peel animation.
        expect(_hapticTypes(platformCalls), [
          'HapticFeedbackType.mediumImpact',
          'HapticFeedbackType.lightImpact',
        ]);

        await _endTest(tester);
      },
    );

    testWidgets(
      'a failed export leaves the session dirty, so Close still asks to '
      'discard',
      (tester) async {
        final harness = await _pumpEditor(
          tester,
          tempDir: tempDir,
          db: db,
          sourcePng: sourcePng,
          renderDelay: const Duration(milliseconds: 30),
          exportFailure: const EditorExportException(
            'render_failed',
            'Rendering failed — try again',
          ),
        );

        await tester.tap(find.byKey(const Key('editorSaveButton')));
        await tester.pump();
        await _settle(
          tester,
          () => find.text('This sticker did not save').evaluate().isNotEmpty,
        );
        await tester.pump(const Duration(milliseconds: 300));

        // persistWorkingState() already ran; only the export failed, so the
        // project is still unsaved.
        expect(harness.session().isDirty, isTrue);

        await tester.tap(find.byKey(const Key('editorSaveFailureCloseButton')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('This sticker did not save'), findsNothing);

        await tester.tap(find.byKey(const Key('editorCloseButton')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Discard changes?'), findsOneWidget);
        expect(find.byKey(const Key('editorDiscardButton')), findsOneWidget);

        await tester.tap(find.byKey(const Key('editorKeepEditingButton')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(EditorCanvas), findsOneWidget);

        await _endTest(tester);
      },
    );
  });

  group('dirty close', () {
    testWidgets('asks for confirmation; keep editing stays, discard pops', (
      tester,
    ) async {
      final harness = await _pumpEditor(
        tester,
        tempDir: tempDir,
        db: db,
        sourcePng: sourcePng,
      );
      expect(harness.session().isDirty, isTrue);

      await tester.tap(find.byKey(const Key('editorCloseButton')));
      await tester.pump();
      // The modal bottom sheet's enter transition (~250ms) has to finish
      // before its buttons sit at their final, hit-testable offsets.
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('editorKeepEditingButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(EditorCanvas), findsOneWidget);

      await tester.tap(find.byKey(const Key('editorCloseButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('editorDiscardButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(EditorCanvas), findsNothing);
      expect(await harness.pushResult, isNull);

      await _endTest(tester);
    });

    testWidgets('a system back gesture on a dirty editor asks first', (
      tester,
    ) async {
      final harness = await _pumpEditor(
        tester,
        tempDir: tempDir,
        db: db,
        sourcePng: sourcePng,
      );
      expect(harness.session().isDirty, isTrue);

      // Android back / iOS edge swipe both arrive as a system pop request.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Discard changes?'), findsOneWidget);
      expect(find.byType(EditorCanvas), findsOneWidget);

      await tester.tap(find.byKey(const Key('editorDiscardButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(EditorCanvas), findsNothing);
      expect(await harness.pushResult, isNull);

      await _endTest(tester);
    });
  });
}
