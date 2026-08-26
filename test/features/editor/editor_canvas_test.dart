// Widget tests for EditorCanvas: painting a session with and without a
// cutout, the screen<->512 mapping, tool-dependent gestures (brush strokes,
// two-finger viewport pinch, subject transform drags, text tap-to-select) and
// the outline silhouette cache.
//
// HARD RULES followed here (see test/features/packs/pack_detail_screen_test.dart
// and the M5 T7 brief):
// - Bounded pumps only, never pumpAndSettle.
// - The session comes from a REAL EditorController over an in-memory database,
//   temp-dir storage and a scripted segmentation fake — the override trio from
//   editor_state_test.dart. It is warmed up inside tester.runAsync because
//   dart:ui image codecs only make progress on the real event loop.
// - Anything the canvas kicks off afterwards (mask regeneration, silhouette
//   rasterisation) is driven by [_settle]: real-event-loop turns interleaved
//   with pumps, since the continuations themselves live in the fake-async
//   zone and only run when a pump flushes its microtasks.
// - Every test ends by pumping a SizedBox so the canvas is disposed before the
//   framework's leak checks.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:sticker_forge/app/di.dart';
import 'package:sticker_forge/app/theme/app_theme.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/editor/editor_state.dart';
import 'package:sticker_forge/features/editor/mask_ops.dart';
import 'package:sticker_forge/features/editor/segmentation_service.dart';
import 'package:sticker_forge/features/editor/widgets/editor_canvas.dart';

/// Scriptable stand-in for the real engine: the host platform is neither
/// Android nor iOS, so the real service would always report unavailable.
class _FakeSegmentationService extends SegmentationService {
  _FakeSegmentationService({this.available = false, this.onSegment});

  bool available;
  Future<SegmentationResult?> Function(Uint8List rgba, int width, int height)?
  onSegment;

  @override
  Future<bool> get isAvailable async => available;

  @override
  Future<SegmentationResult?> segmentSubject(
    Uint8List rgba,
    int width,
    int height,
  ) async {
    final handler = onSegment;
    if (handler == null) return null;
    return handler(rgba, width, height);
  }
}

const String _packId = 'pack-1';
const String _stickerId = 'sticker-1';

/// A tiny source image keeps the arithmetic below checkable by hand: 8 source
/// pixels across a 512 frame means one source pixel is 64 canvas units.
const int _sourceSide = 8;
const double _sourceScale = 512 / _sourceSide;

/// The viewport is pinned to exactly 512x512 logical pixels at device pixel
/// ratio 1, so fit == 1 and (at zoom 1, no pan) screen coordinates ARE
/// 512-space coordinates. Everything below relies on that.
const double _viewportSide = 512;

/// Handle on one open editor: the container keeps the autoDispose provider
/// alive, [session] always reads the current snapshot.
class _CanvasHarness {
  _CanvasHarness(this.container, this.args, this.controller);

  final ProviderContainer container;
  final EditorArgs args;
  final EditorController controller;

  EditorSession get session =>
      container.read(editorControllerProvider(args)).requireValue;
}

Future<Uint8List> _buildSourcePng() {
  final rgba = Uint8List(_sourceSide * _sourceSide * 4);
  for (var i = 0; i < _sourceSide * _sourceSide; i++) {
    rgba[i * 4] = (i * 7) % 256;
    rgba[i * 4 + 1] = (i * 13) % 256;
    rgba[i * 4 + 2] = (i * 29) % 256;
    rgba[i * 4 + 3] = 255;
  }
  return encodeRgbaToPng(rgba, _sourceSide, _sourceSide);
}

/// A mask with a kept 4x4 block in the middle, so the outline has a real
/// silhouette to dilate.
Uint8List _blockMask() {
  final mask = Uint8List(_sourceSide * _sourceSide);
  for (var y = 2; y < 6; y++) {
    for (var x = 2; x < 6; x++) {
      mask[y * _sourceSide + x] = 255;
    }
  }
  return mask;
}

/// The controller publishes the live mask only as an image with the mask in
/// its alpha channel, so that is where a test reads the bytes back from.
Future<Uint8List> _maskBytesOf(WidgetTester tester, ui.Image image) async {
  Uint8List? mask;
  await tester.runAsync(() async {
    final byteData = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    final rgba = byteData!.buffer.asUint8List();
    final bytes = Uint8List(rgba.length ~/ 4);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = rgba[i * 4 + 3];
    }
    mask = bytes;
  });
  return mask!;
}

int _pixel(int x, int y) => y * _sourceSide + x;

/// Centre of the canvas region a source pixel occupies: one source pixel is
/// [_sourceScale] canvas units, and canvas units are screen pixels here.
Offset _sourcePixelCentre(int x, int y) => Offset(
  (x + 0.5) * _sourceScale,
  (y + 0.5) * _sourceScale,
);

/// Straight-alpha RGBA of everything the canvas actually painted, captured
/// through the test-only repaint boundary [pumpCanvas] wraps it in.
Future<Uint8List> _capturePainted(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  Uint8List? pixels;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      pixels = byteData!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  });
  return pixels!;
}

/// Compares one painted pixel channel by channel. The slack absorbs bilinear
/// bleed: at this magnification a destination pixel centre lands half a
/// canvas unit off the texel centre, so ~0.8% of a neighbouring source pixel
/// mixes in. That is nowhere near enough to confuse the colours probed for
/// here, which are tens of steps apart.
void _expectPaintedColor(
  Uint8List painted,
  Offset at,
  Color expected, {
  int tolerance = 4,
}) {
  final base = (at.dy.floor() * _viewportSide.toInt() + at.dx.floor()) * 4;
  final actual = <int>[
    painted[base],
    painted[base + 1],
    painted[base + 2],
    painted[base + 3],
  ];
  final wanted = <int>[
    (expected.r * 255).round(),
    (expected.g * 255).round(),
    (expected.b * 255).round(),
    (expected.a * 255).round(),
  ];
  const names = ['red', 'green', 'blue', 'alpha'];
  for (var channel = 0; channel < 4; channel++) {
    expect(
      actual[channel],
      closeTo(wanted[channel], tolerance),
      reason:
          '${names[channel]} at $at: painted $actual, wanted $wanted '
          '(rgba, straight alpha)',
    );
  }
}

/// Marks the repaint boundary [_capturePainted] reads the pixels back from.
const Key _captureKey = ValueKey('editor-canvas-capture');

Future<void> _endTest(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Uint8List sourcePng;
  late Directory tempDir;
  late AppDatabase db;
  late FileStorageService storage;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    // Encoded once, outside any test body: PNG encoding goes through a
    // dart:ui codec, which the fake-async clock inside testWidgets would
    // never complete.
    sourcePng = await _buildSourcePng();
  });

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('sticker_forge_canvas_');
    db = AppDatabase(NativeDatabase.memory());
    storage = FileStorageService(rootProvider: () async => tempDir);
    editorCanvasOutlineRebuilds = 0;
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  /// Real-event-loop turns interleaved with pumps until [ready] holds. Both
  /// halves are needed: the engine finishes the codec work during the
  /// runAsync, and the widget's `await` continuations (created in the
  /// fake-async zone) only run when a pump flushes its microtask queue.
  Future<void> settle(WidgetTester tester, bool Function() ready) async {
    for (var attempt = 0; attempt < 100 && !ready(); attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump();
    }
    if (!ready()) {
      fail('the editor canvas never reached the state this test waits for');
    }
  }

  /// Real-event-loop turns interleaved with pumps, with nothing to wait on:
  /// for letting a chain of `await`s inside the widget run to completion when
  /// its end is not observable from the session (the silhouette raster).
  Future<void> settleFrames(WidgetTester tester, {int turns = 20}) async {
    for (var turn = 0; turn < turns; turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump();
    }
  }

  Future<_CanvasHarness> pumpCanvas(
    WidgetTester tester, {
    Uint8List? autoMask,
    OutlineSettings? outline,
  }) async {
    tester.view.physicalSize = const Size(_viewportSide, _viewportSide);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final segmentation = _FakeSegmentationService(
      available: autoMask != null,
      onSegment: autoMask == null
          ? null
          : (rgba, width, height) async =>
                SegmentationResult(mask: autoMask, width: width, height: height),
    );
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        fileStorageServiceProvider.overrideWithValue(storage),
        segmentationServiceProvider.overrideWithValue(segmentation),
      ],
    );
    addTearDown(container.dispose);

    final args = EditorArgs(
      packIdentifier: _packId,
      stickerId: _stickerId,
      initialImageBytes: sourcePng,
    );
    final provider = editorControllerProvider(args);

    // Started AND awaited inside runAsync: the controller's image decoding
    // has to run on the real event loop from the very first `await`.
    await tester.runAsync(() async {
      container.listen(provider, (_, _) {});
      await container.read(provider.future);
      for (var attempt = 0; attempt < 200; attempt++) {
        if (!container.read(provider).requireValue.isSegmenting) break;
        await Future<void>.delayed(Duration.zero);
      }
      // Applied before the first frame so the canvas rasterises the
      // silhouette this test cares about once, instead of racing a default
      // one it would then throw away.
      if (outline != null) {
        container.read(provider.notifier).setOutline(outline);
      }
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          // The boundary is test-only scaffolding: it is what lets a test read
          // back the pixels the canvas really put on screen.
          home: RepaintBoundary(key: _captureKey, child: EditorCanvas(args: args)),
        ),
      ),
    );
    await tester.pump();

    return _CanvasHarness(container, args, container.read(provider.notifier));
  }

  test('the screen<->512 mapping round-trips, and the pan clamp holds', () {
    const viewport = Size(360, 640);

    for (final zoom in <double>[1, 2.5, 8]) {
      for (final pan in const [
        Offset.zero,
        Offset(-120, 80),
        Offset(400, -400),
      ]) {
        for (final point in const [
          Offset.zero,
          Offset(37.5, 512),
          Offset(511, 3),
        ]) {
          final onScreen = canvasToViewportPoint(
            point,
            viewportSize: viewport,
            zoom: zoom,
            pan: pan,
          );
          final back = viewportToCanvasPoint(
            onScreen,
            viewportSize: viewport,
            zoom: zoom,
            pan: pan,
          );
          expect(back.dx, closeTo(point.dx, 1e-9));
          expect(back.dy, closeTo(point.dy, 1e-9));
        }
      }
    }

    // Unpanned at zoom 1 the frame is contain-fitted and centred: the canvas
    // centre sits at the viewport centre.
    expect(
      canvasToViewportPoint(
        const Offset(256, 256),
        viewportSize: viewport,
        zoom: 1,
        pan: Offset.zero,
      ),
      const Offset(180, 320),
    );

    // A runaway pan is clamped to leave a quarter of the 360 px frame in
    // view on each axis, whichever way it ran.
    expect(
      canvasToViewportPoint(
        Offset.zero,
        viewportSize: viewport,
        zoom: 1,
        pan: const Offset(10000, 10000),
      ),
      const Offset(270, 550),
    );
    expect(
      canvasToViewportPoint(
        Offset.zero,
        viewportSize: viewport,
        zoom: 1,
        pan: const Offset(-10000, -10000),
      ),
      const Offset(-270, -270),
    );
  });

  testWidgets('with no cutout yet, the whole source fills the frame', (
    tester,
  ) async {
    final harness = await pumpCanvas(tester);

    expect(harness.session.maskImage, isNull);
    expect(harness.session.tool, EditorTool.cutout);

    final painters = tester.widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(EditorCanvas),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(painters, isNotEmpty);
    expect(painters.first.painter, isNotNull);

    // Nothing is cut away, so an arbitrary source pixel is on screen at the
    // spot the 512-space mapping puts it.
    const i = 3 * _sourceSide + 2;
    _expectPaintedColor(
      await _capturePainted(tester),
      _sourcePixelCentre(2, 3),
      Color.fromARGB(255, (i * 7) % 256, (i * 13) % 256, (i * 29) % 256),
    );
    expect(tester.takeException(), isNull);

    await _endTest(tester);
  });

  testWidgets(
    'a cutout drag bakes exactly one stroke, with 512-space points mapped '
    'onto the source mask',
    (tester) async {
      final harness = await pumpCanvas(tester);

      final gesture = await tester.startGesture(const Offset(128, 256));
      await tester.pump();
      await gesture.moveTo(const Offset(384, 256));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      await settle(tester, () => harness.session.maskImage != null);
      expect(harness.session.canUndo, isTrue);
      expect(harness.session.isDirty, isTrue);

      // Screen (128,256)->(384,256) is 512-space (128,256)->(384,256), which
      // the frozen render chain maps to source (2,4)->(6,4); the default
      // 24-unit brush is 24/64 = 0.375 source px, so exactly the row the
      // stroke ran along is erased.
      final mask = await _maskBytesOf(tester, harness.session.maskImage!);
      for (var x = 2; x <= 6; x++) {
        expect(mask[_pixel(x, 4)], 0, reason: 'source ($x,4) should be erased');
      }
      expect(mask[_pixel(1, 4)], 255);
      expect(mask[_pixel(7, 4)], 255);
      expect(mask[_pixel(4, 3)], 255);
      expect(mask[_pixel(4, 5)], 255);

      // One drag is one history entry: a single undo is back to no cutout.
      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      expect(harness.session.maskImage, isNull);
      expect(harness.session.canUndo, isFalse);

      await _endTest(tester);
    },
  );

  testWidgets(
    'two fingers zoom the viewport instead of painting, and later strokes '
    'follow the new mapping',
    (tester) async {
      final harness = await pumpCanvas(tester);

      // A pinch that doubles the span about the canvas centre: 56 -> 112.
      final first = await tester.startGesture(
        const Offset(200, 256),
        pointer: 7,
      );
      final second = await tester.startGesture(
        const Offset(312, 256),
        pointer: 8,
      );
      await tester.pump();
      await first.moveTo(const Offset(144, 256));
      await tester.pump();
      await second.moveTo(const Offset(368, 256));
      await tester.pump();
      await first.up();
      await second.up();
      await tester.pump();

      // Nothing was baked: the finger that came down first started a stroke,
      // the second finger abandoned it.
      expect(harness.session.maskImage, isNull);
      expect(harness.session.canUndo, isFalse);

      // The viewport is now at zoom 2 with the canvas centre still under the
      // fingers, so screen (312,256) is 512-space (256,256) => source (4,4).
      // At zoom 1 that same screen point would have been 512-space (312,256)
      // => source pixel 5, so this pins the zoom as well as the mapping.
      await tester.tapAt(const Offset(312, 256));
      await tester.pump();
      await settle(tester, () => harness.session.maskImage != null);

      final mask = await _maskBytesOf(tester, harness.session.maskImage!);
      expect(mask[_pixel(4, 4)], 0);
      expect(mask[_pixel(5, 4)], 255);

      await _endTest(tester);
    },
  );

  testWidgets(
    'a transform-tool drag commits one subject offset, undoable in one step',
    (tester) async {
      final harness = await pumpCanvas(tester);
      harness.controller.selectTool(EditorTool.transform);
      await tester.pump();

      final gesture = await tester.startGesture(const Offset(200, 200));
      await tester.pump();
      await gesture.moveTo(const Offset(260, 220));
      await tester.pump();
      await gesture.moveTo(const Offset(300, 260));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      // fit * zoom == 1, so the screen delta IS the 512-space delta, and it
      // lands in one mutation rather than one per pointer move.
      final transform = harness.session.project.subjectTransform;
      expect(transform.offset, const Offset(100, 60));
      expect(transform.scale, 1.0);
      expect(transform.rotationRad, 0.0);
      expect(harness.session.canUndo, isTrue);

      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      expect(
        harness.session.project.subjectTransform.offset,
        Offset.zero,
      );
      expect(harness.session.canUndo, isFalse);

      await _endTest(tester);
    },
  );

  testWidgets(
    'a transform drag still commits when a second finger arrives and leaves '
    'mid-gesture',
    (tester) async {
      final harness = await pumpCanvas(tester);
      harness.controller.selectTool(EditorTool.transform);
      await tester.pump();

      // The scale recogniser restarts on every pointer-count change, and the
      // restart rebases the sub-gesture baseline onto the live preview. The
      // commit decision must NOT be made against that rebased baseline, or
      // this whole drag concludes "nothing changed" and silently reverts.
      final first = await tester.startGesture(
        const Offset(200, 200),
        pointer: 11,
      );
      await tester.pump();
      await first.moveTo(const Offset(300, 260));
      await tester.pump();

      final second = await tester.startGesture(
        const Offset(400, 400),
        pointer: 12,
      );
      await tester.pump();
      // A move is what makes the recogniser emit the restarted onScaleStart
      // (a pointer-down alone only ends the previous sub-gesture). Zero delta,
      // so the preview must not budge.
      await second.moveTo(const Offset(400, 400));
      await tester.pump();
      await second.up();
      await tester.pump();
      await first.up();
      await tester.pump();

      // Same drag, same delta as the single-finger case: the detour through
      // two pointers changes nothing about what the user asked for.
      expect(
        harness.session.project.subjectTransform.offset,
        const Offset(100, 60),
      );
      expect(harness.session.project.subjectTransform.scale, 1.0);
      expect(harness.session.canUndo, isTrue);

      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      expect(harness.session.project.subjectTransform.offset, Offset.zero);
      expect(harness.session.canUndo, isFalse);

      await _endTest(tester);
    },
  );

  testWidgets(
    'in the text tool a tap selects the layer under it and a miss clears the '
    'selection',
    (tester) async {
      final harness = await pumpCanvas(tester);
      final id = harness.controller.addTextLayer();
      harness.controller.selectTool(EditorTool.text);
      harness.controller.selectTextLayer(null);
      await tester.pump();

      expect(harness.session.selectedTextLayerId, isNull);
      expect(
        harness.session.project.textLayers.single.transform.offset,
        const Offset(256, 256),
      );

      // The layer's offset IS its centre, so its own centre always hits.
      await tester.tapAt(const Offset(256, 256));
      await tester.pump();
      expect(harness.session.selectedTextLayerId, id);

      // Far below a single line of 64-unit text: a miss.
      await tester.tapAt(const Offset(256, 470));
      await tester.pump();
      expect(harness.session.selectedTextLayerId, isNull);

      await _endTest(tester);
    },
  );

  testWidgets(
    'a text layer drag commits once through the same pointer-count detour',
    (tester) async {
      final harness = await pumpCanvas(tester);
      final id = harness.controller.addTextLayer();
      harness.controller.selectTool(EditorTool.text);
      harness.controller.selectTextLayer(id);
      await tester.pump();

      // Text-layer drags go through the same commit path as subject drags, so
      // the rebased-baseline bug applied here too.
      //
      // The text tool is the one tool with a tap recogniser in the arena, so
      // the scale gesture only wins once this first leg passes the tap slop —
      // and the drag the widget sees therefore starts at (306,256), not at the
      // touch-down point. Kept horizontal so the focal point stays inside the
      // layer's box (half a line of 64-unit text is ~44 units tall).
      final first = await tester.startGesture(
        const Offset(256, 256),
        pointer: 21,
      );
      await tester.pump();
      await first.moveTo(const Offset(306, 256));
      await tester.pump();
      await first.moveTo(const Offset(356, 306));
      await tester.pump();
      final second = await tester.startGesture(
        const Offset(120, 120),
        pointer: 22,
      );
      await tester.pump();
      await second.moveTo(const Offset(120, 120));
      await tester.pump();
      await second.up();
      await tester.pump();
      await first.up();
      await tester.pump();

      // Moved by the post-handoff leg, (356,306) - (306,256), and by nothing
      // the two-finger detour contributed.
      final layer = harness.session.project.textLayers.single;
      expect(layer.id, id);
      expect(layer.transform.offset, const Offset(306, 306));
      expect(layer.transform.scale, 1.0);

      // One entry for the drag, on top of the one that added the layer: a
      // single undo puts the layer back where it started without removing it.
      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      expect(
        harness.session.project.textLayers.single.transform.offset,
        const Offset(256, 256),
      );
      expect(harness.session.canUndo, isTrue);

      await _endTest(tester);
    },
  );

  testWidgets(
    'the outline silhouette is dilated once and reused until what it is made '
    'of changes',
    (tester) async {
      final harness = await pumpCanvas(tester, autoMask: _blockMask());

      expect(harness.session.maskImage, isNotNull);
      expect(harness.session.project.outline.enabled, isTrue);
      await settle(tester, () => editorCanvasOutlineRebuilds > 0);
      expect(editorCanvasOutlineRebuilds, 1);

      // A session change that cannot affect the silhouette must not re-cut it.
      harness.controller.setBrushRadius(40);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(editorCanvasOutlineRebuilds, 1);

      // Neither may pointer events: pan the viewport in the outline tool
      // (where a drag is navigation only).
      harness.controller.selectTool(EditorTool.outline);
      await tester.pump();
      await tester.dragFrom(const Offset(256, 256), const Offset(60, -30));
      await tester.pump();
      expect(editorCanvasOutlineRebuilds, 1);

      // The outline width is part of the cache key, so this does re-cut.
      harness.controller.setOutline(const OutlineSettings(width: 24));
      await tester.pump();
      await settle(tester, () => editorCanvasOutlineRebuilds > 1);
      expect(editorCanvasOutlineRebuilds, 2);

      await _endTest(tester);
    },
  );

  testWidgets(
    'paints the cutout stencilled through the mask, ringed by the outline, '
    'over the checkerboard',
    (tester) async {
      // 64 canvas units is exactly one source pixel here, so the silhouette
      // is the 4-neighbour ring around the kept block and every probe below
      // sits dead centre of a source pixel.
      await pumpCanvas(
        tester,
        autoMask: _blockMask(),
        outline: const OutlineSettings(width: 64),
      );
      await settle(tester, () => editorCanvasOutlineRebuilds > 0);
      // The counter ticks when the dilate runs; getting from there to a
      // ui.Image on screen is several more awaits.
      await settleFrames(tester);

      final painted = await _capturePainted(tester);
      const checkerboardA = Color(0xFF26272C);

      // Inside the cutout: the source pixel itself, so the mask stencil and
      // the source render chain both landed where the arithmetic says.
      const i = 3 * _sourceSide + 3;
      _expectPaintedColor(
        painted,
        _sourcePixelCentre(3, 3),
        Color.fromARGB(255, (i * 7) % 256, (i * 13) % 256, (i * 29) % 256),
      );

      // Directly above and directly right of the block: dilated but not kept,
      // so opaque white outline rather than source. Two sides, because one
      // would still pass with the mapping transposed.
      _expectPaintedColor(
        painted,
        _sourcePixelCentre(3, 1),
        const Color(0xFFFFFFFF),
      );
      _expectPaintedColor(
        painted,
        _sourcePixelCentre(6, 4),
        const Color(0xFFFFFFFF),
      );

      // Diagonally off the block's corner: sqrt(2) away, past an inclusive
      // radius of 1, so the outline is a disc and not a box.
      _expectPaintedColor(painted, _sourcePixelCentre(1, 1), checkerboardA);

      // Far outside everything: the mask really did cut the subject away and
      // the checkerboard shows through.
      _expectPaintedColor(painted, const Offset(40, 40), checkerboardA);

      expect(tester.takeException(), isNull);

      await _endTest(tester);
    },
  );

  testWidgets('a restore stroke with no cutout stays a no-op', (tester) async {
    final harness = await pumpCanvas(tester);
    harness.controller.setBrushMode(BrushMode.restore);
    await tester.pump();

    await tester.dragFrom(const Offset(200, 256), const Offset(80, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    // The controller refuses to restore into a mask that does not exist yet,
    // and the canvas must not have invented one.
    expect(harness.session.maskImage, isNull);
    expect(harness.session.canUndo, isFalse);
    expect(tester.takeException(), isNull);

    await _endTest(tester);
  });
}
