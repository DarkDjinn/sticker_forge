// Widget tests for EditorCanvas: painting a session with and without a
// cutout, the screen<->512 mapping, tool-dependent gestures (brush strokes,
// two-finger viewport pinch, subject transform drags, text tap-to-select,
// crop rect move/resize), the crop-mode preview — which re-fits the view onto
// the committed crop, so every crop coordinate below goes through
// [_cropSourceToScreen] with the view of the moment — and the outline
// silhouette cache.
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
import 'dart:math' as math;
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
import 'package:sticker_forge/app/theme/tokens.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/editor/editor_state.dart';
import 'package:sticker_forge/features/editor/mask_ops.dart';
import 'package:sticker_forge/features/editor/segmentation_service.dart';
import 'package:sticker_forge/features/editor/text_layer_paint.dart';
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

/// The crop tests need a source big enough for the 16-source-pixel minimum
/// side to be a real constraint, so they bring their own photo: 64 px across a
/// 512 frame means 8 screen pixels per source pixel — while the project is
/// uncropped, at least. See [_cropSourceToScreen].
const int _cropSourceSide = 64;

/// The source rect the crop view is fitted to while the project has no crop.
const Rect _cropFullSourceView = Rect.fromLTWH(
  0,
  0,
  _cropSourceSide * 1.0,
  _cropSourceSide * 1.0,
);

/// The crop test photo is four flat quadrants, which makes both "the FULL
/// source is on screen" and "this area is scrimmed" readable off a single
/// pixel, with no bilinear bleed to allow for.
const Color _cropQuadrantTopLeft = Color(0xFFC82828);
const Color _cropQuadrantTopRight = Color(0xFF28C828);
const Color _cropQuadrantBottomLeft = Color(0xFF2828C8);
const Color _cropQuadrantBottomRight = Color(0xFFC8C828);

/// The scrim the canvas dims the discarded area with, and the opacity the
/// cropped-away photo survives at underneath it (both private over there).
const Color _cropScrim = Color(0x99000000);
const double _cropContextOpacity = 0x59 / 0xFF;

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

/// Flat extra used to prove paint order against the patterned primary.
const Color _extraFill = Color(0xFFFF00FF);

Future<Uint8List> _buildSolidPng(Color color) {
  final rgba = Uint8List(_sourceSide * _sourceSide * 4);
  final r = (color.r * 255).round();
  final g = (color.g * 255).round();
  final b = (color.b * 255).round();
  final a = (color.a * 255).round();
  for (var i = 0; i < _sourceSide * _sourceSide; i++) {
    rgba[i * 4] = r;
    rgba[i * 4 + 1] = g;
    rgba[i * 4 + 2] = b;
    rgba[i * 4 + 3] = a;
  }
  return encodeRgbaToPng(rgba, _sourceSide, _sourceSide);
}

Color _cropQuadrantColor(int x, int y) {
  final isRight = x >= _cropSourceSide / 2;
  if (y >= _cropSourceSide / 2) {
    return isRight ? _cropQuadrantBottomRight : _cropQuadrantBottomLeft;
  }
  return isRight ? _cropQuadrantTopRight : _cropQuadrantTopLeft;
}

Future<Uint8List> _buildCropSourcePng() {
  final rgba = Uint8List(_cropSourceSide * _cropSourceSide * 4);
  for (var y = 0; y < _cropSourceSide; y++) {
    for (var x = 0; x < _cropSourceSide; x++) {
      final color = _cropQuadrantColor(x, y);
      final base = (y * _cropSourceSide + x) * 4;
      rgba[base] = (color.r * 255).round();
      rgba[base + 1] = (color.g * 255).round();
      rgba[base + 2] = (color.b * 255).round();
      rgba[base + 3] = 255;
    }
  }
  return encodeRgbaToPng(rgba, _cropSourceSide, _cropSourceSide);
}

/// A cutout that keeps only the middle 16x16 block of the crop test photo:
/// every probe the crop painting test makes sits in an ERASED area, so seeing
/// the photo there proves the crop preview skips the mask stencil.
Uint8List _cropBlockMask() {
  final mask = Uint8List(_cropSourceSide * _cropSourceSide);
  for (var y = 24; y < 40; y++) {
    for (var x = 24; x < 40; x++) {
      mask[y * _cropSourceSide + x] = 255;
    }
  }
  return mask;
}

/// Where source pixel ([x],[y]) of the crop test photo lands on screen while
/// the crop view is contain-fitted to [view] (source pixels): the canvas's own
/// crop-mode mapping, and the reason a re-fit moves every coordinate the crop
/// tests use. The viewport is pinned to 512 at ratio 1, so 512-space and
/// screen coordinates coincide.
Offset _cropSourceToScreen(
  double x,
  double y, {
  Rect view = _cropFullSourceView,
}) {
  final scale = _viewportSide / math.max(view.width, view.height);
  return Offset(
    (_viewportSide - view.width * scale) / 2 + (x - view.left) * scale,
    (_viewportSide - view.height * scale) / 2 + (y - view.top) * scale,
  );
}

/// [color] as the canvas paints it OUTSIDE the working rect: the photo kept at
/// [_cropContextOpacity] over [backdrop] so an outward drag has something to
/// aim at, with the scrim over that.
Color _croppedAway(Color color, Color backdrop) => Color.alphaBlend(
  _cropScrim,
  Color.alphaBlend(color.withValues(alpha: _cropContextOpacity), backdrop),
);

/// [CropRect] has no value equality, so its four sides are compared instead.
void _expectCropRect(CropRect? actual, Rect expected) {
  expect(actual, isNotNull, reason: 'expected a crop rect of $expected');
  expect(actual!.left, closeTo(expected.left, 1e-9), reason: 'left');
  expect(actual.top, closeTo(expected.top, 1e-9), reason: 'top');
  expect(actual.width, closeTo(expected.width, 1e-9), reason: 'width');
  expect(actual.height, closeTo(expected.height, 1e-9), reason: 'height');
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
Offset _sourcePixelCentre(int x, int y) =>
    Offset((x + 0.5) * _sourceScale, (y + 0.5) * _sourceScale);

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
  int width = 512,
}) {
  final base = (at.dy.floor() * width + at.dx.floor()) * 4;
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

bool _anyPaintedNear(
  Uint8List painted,
  Offset at,
  Color expected, {
  int radius = 40,
  int tolerance = 40,
  int width = 512,
}) {
  final wanted = <int>[
    (expected.r * 255).round(),
    (expected.g * 255).round(),
    (expected.b * 255).round(),
    (expected.a * 255).round(),
  ];
  final cx = at.dx.round();
  final cy = at.dy.round();
  for (var dy = -radius; dy <= radius; dy++) {
    for (var dx = -radius; dx <= radius; dx++) {
      final x = cx + dx;
      final y = cy + dy;
      if (x < 0 || y < 0 || x >= width || y >= width) continue;
      final base = (y * width + x) * 4;
      if ((painted[base] - wanted[0]).abs() <= tolerance &&
          (painted[base + 1] - wanted[1]).abs() <= tolerance &&
          (painted[base + 2] - wanted[2]).abs() <= tolerance &&
          (painted[base + 3] - wanted[3]).abs() <= tolerance) {
        return true;
      }
    }
  }
  return false;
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
  late Uint8List extraPng;
  late Uint8List cropSourcePng;
  late Directory tempDir;
  late AppDatabase db;
  late FileStorageService storage;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    // Encoded once, outside any test body: PNG encoding goes through a
    // dart:ui codec, which the fake-async clock inside testWidgets would
    // never complete.
    sourcePng = await _buildSourcePng();
    extraPng = await _buildSolidPng(_extraFill);
    cropSourcePng = await _buildCropSourcePng();
  });

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('sticker_forge_canvas_');
    db = AppDatabase(NativeDatabase.memory());
    storage = FileStorageService(rootProvider: () async => tempDir);
    editorCanvasOutlineRebuilds = 0;
    editorCanvasExtraOutlineRebuilds = 0;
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
    Uint8List? sourceImagePng,
    Uint8List? autoMask,
    OutlineSettings? outline,
    Size viewport = const Size(_viewportSide, _viewportSide),
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final segmentation = _FakeSegmentationService(
      available: autoMask != null,
      onSegment: autoMask == null
          ? null
          : (rgba, width, height) async => SegmentationResult(
              mask: autoMask,
              width: width,
              height: height,
            ),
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
      initialImageBytes: sourceImagePng ?? sourcePng,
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
          home: RepaintBoundary(
            key: _captureKey,
            child: EditorCanvas(args: args),
          ),
        ),
      ),
    );
    await tester.pump();

    return _CanvasHarness(container, args, container.read(provider.notifier));
  }

  /// The canvas on the 64x64 crop photo, in the crop tool, optionally with a
  /// crop rect already applied — which costs ONE history entry, so the crop
  /// tests below undo twice to get back to an uncropped project.
  Future<_CanvasHarness> pumpCropCanvas(
    WidgetTester tester, {
    CropRect? cropRect,
    Uint8List? autoMask,
  }) async {
    final harness = await pumpCanvas(
      tester,
      sourceImagePng: cropSourcePng,
      autoMask: autoMask,
    );
    harness.controller.selectTool(EditorTool.crop);
    if (cropRect != null) {
      harness.controller.setCropRect(cropRect);
    }
    await tester.pump();
    expect(harness.session.tool, EditorTool.crop);
    return harness;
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

    // The sticker frame never moves or grows with zoom or pan.
    expect(
      editorCanvasFrameRect(viewport),
      const Rect.fromLTWH(0, 140, 360, 360),
    );
    expect(
      canvasToViewportPoint(
        Offset.zero,
        viewportSize: viewport,
        zoom: 1,
        pan: Offset.zero,
      ),
      isNot(
        canvasToViewportPoint(
          Offset.zero,
          viewportSize: viewport,
          zoom: 2.5,
          pan: Offset.zero,
        ),
      ),
    );

    // At zoom 1 panning is a no-op: any pan is clamped to zero so the
    // content stays exactly where the centred layout puts it.
    for (final runaway in const [Offset(10000, 10000), Offset(-321, 87)]) {
      expect(
        canvasToViewportPoint(
          Offset.zero,
          viewportSize: viewport,
          zoom: 1,
          pan: runaway,
        ),
        const Offset(0, 140),
      );
    }

    // Zoomed to 2.5, content pan is clamped to ±256*(2.5-1) = ±384 so the
    // artwork still covers the (fixed) frame. Canvas (0,0) at those extremes:
    expect(
      canvasToViewportPoint(
        Offset.zero,
        viewportSize: viewport,
        zoom: 2.5,
        pan: const Offset(10000, 10000),
      ),
      const Offset(0, 140),
    );
    expect(
      canvasToViewportPoint(
        Offset.zero,
        viewportSize: viewport,
        zoom: 2.5,
        pan: const Offset(-10000, -10000),
      ),
      const Offset(-540, -400),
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
      expect(
        tester.getSize(find.byType(EditorCanvas)),
        const Size(_viewportSide, _viewportSide),
      );
      expect(
        editorCanvasFrameRect(const Size(_viewportSide, _viewportSide)),
        const Rect.fromLTWH(0, 0, _viewportSide, _viewportSide),
      );

      // The content is now at zoom 2 about the canvas centre (frame unmoved).
      // Screen (312,256) is 512-space (284,256) => source (4,4). The default
      // 24 px brush reaches pixel 4 but not pixel 5 (320), which a zoom-1
      // tap at the same screen point would have erased.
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
    'a pinch keeps zoomed artwork inside the frame on a tall canvas',
    (tester) async {
      const tall = Size(_viewportSide, 700);
      await pumpCanvas(tester, viewport: tall);

      final first = await tester.startGesture(
        const Offset(200, 350),
        pointer: 7,
      );
      final second = await tester.startGesture(
        const Offset(312, 350),
        pointer: 8,
      );
      await tester.pump();
      await first.moveTo(const Offset(144, 350));
      await tester.pump();
      await second.moveTo(const Offset(368, 350));
      await tester.pump();
      await first.up();
      await second.up();
      await tester.pump();

      // Frame is 512x512 centred in 512x700, so y in [94, 606]. A pixel
      // well above the frame must stay the canvas backdrop, not the photo
      // that a post-zoom clip would have spilled there.
      expect(
        editorCanvasFrameRect(tall),
        const Rect.fromLTWH(0, 94, _viewportSide, _viewportSide),
      );
      _expectPaintedColor(
        await _capturePainted(tester),
        const Offset(256, 20),
        editorCanvasColor,
        width: tall.width.toInt(),
      );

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
      expect(harness.session.project.subjectTransform.offset, Offset.zero);
      expect(harness.session.canUndo, isFalse);

      await _endTest(tester);
    },
  );

  testWidgets(
    'a transform-tool rotate handle turns the subject and undoes in one step',
    (tester) async {
      final harness = await pumpCanvas(tester);
      harness.controller.selectTool(EditorTool.transform);
      await tester.pump();

      expect(find.byKey(editorTransformRotateHandle), findsOneWidget);
      final handle = tester.getCenter(find.byKey(editorTransformRotateHandle));
      // Existing move tests start at (200, 200); the handle must not sit there.
      expect(handle, isNot(const Offset(200, 200)));

      // ~90° around the canvas centre (256, 256): (x, y) → (-y, x).
      const centre = Offset(256, 256);
      final around = handle - centre;
      final target = centre + Offset(-around.dy, around.dx);

      final gesture = await tester.startGesture(handle);
      await tester.pump();
      await gesture.moveTo(target);
      await tester.pump();
      await gesture.up();
      await tester.pump();

      final transform = harness.session.project.subjectTransform;
      expect(transform.rotationRad, closeTo(math.pi / 2, 0.2));
      expect(transform.offset, Offset.zero);
      expect(transform.scale, 1.0);
      expect(harness.session.canUndo, isTrue);

      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      expect(harness.session.project.subjectTransform.rotationRad, 0);
      expect(harness.session.canUndo, isFalse);

      await _endTest(tester);
    },
  );

  testWidgets(
    'a rotate that ends within 4 degrees of horizontal snaps to zero',
    (tester) async {
      final harness = await pumpCanvas(tester);
      harness.controller.selectTool(EditorTool.transform);
      await tester.pump();

      final handle = tester.getCenter(find.byKey(editorTransformRotateHandle));
      const centre = Offset(256, 256);
      final around = handle - centre;

      Offset rotateAround(Offset vector, double rad) {
        final cosine = math.cos(rad);
        final sine = math.sin(rad);
        return Offset(
          vector.dx * cosine - vector.dy * sine,
          vector.dx * sine + vector.dy * cosine,
        );
      }

      const fewDegrees = 10 * math.pi / 180;
      const nearHorizontal = 2 * math.pi / 180;
      final fewOff = centre + rotateAround(around, fewDegrees);
      final nearStart = centre + rotateAround(around, nearHorizontal);

      final gesture = await tester.startGesture(handle);
      await tester.pump();
      await gesture.moveTo(fewOff);
      await tester.pump();
      await gesture.moveTo(nearStart);
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(harness.session.project.subjectTransform.rotationRad, 0.0);
      expect(harness.session.project.subjectTransform.offset, Offset.zero);
      expect(harness.session.project.subjectTransform.scale, 1.0);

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
    'an extra paints above the primary and below text; a tap selects it '
    'and a miss clears the selection',
    (tester) async {
      final harness = await pumpCanvas(tester);
      late String extraId;
      await tester.runAsync(() async {
        extraId = await harness.controller.addImageSubject(extraPng);
      });
      harness.controller.selectTool(EditorTool.transform);
      harness.controller.selectImageSubject(null);
      await tester.pump();

      // Away from the later glyph: the extra (magenta) covers the primary.
      _expectPaintedColor(
        await _capturePainted(tester),
        const Offset(80, 80),
        _extraFill,
      );

      harness.controller.addTextLayer();
      await tester.pump();
      final withText = await _capturePainted(tester);
      _expectPaintedColor(withText, const Offset(80, 80), _extraFill);
      // Default layer is a white "Text" centred on the canvas — search a
      // box so a glyph hole or kerning gap at the exact centre is fine.
      expect(
        _anyPaintedNear(
          withText,
          const Offset(256, 256),
          const Color(0xFFFFFFFF),
        ),
        isTrue,
        reason: 'text should sit above the extra at the canvas centre',
      );

      await tester.tapAt(const Offset(256, 256));
      await tester.pump();
      expect(harness.session.selectedImageSubjectId, extraId);

      harness.controller.updateImageSubject(
        harness.session.project.imageSubjects.single.copyWith(
          transform: const LayerTransform(scale: 0.25),
        ),
      );
      await tester.pump();
      await tester.tapAt(const Offset(20, 20));
      await tester.pump();
      expect(harness.session.selectedImageSubjectId, isNull);

      await _endTest(tester);
    },
  );

  testWidgets(
    'setLayerOrder below primary paints the extra under the photo',
    (tester) async {
      final harness = await pumpCanvas(tester);
      late String extraId;
      await tester.runAsync(() async {
        extraId = await harness.controller.addImageSubject(extraPng);
      });
      harness.controller.setLayerOrder([extraId, 'primary']);
      await tester.pump();

      // Extra is magenta and covers the frame by default; under the primary
      // the probe reads the patterned source, not _extraFill.
      const i = 3 * _sourceSide + 2;
      _expectPaintedColor(
        await _capturePainted(tester),
        _sourcePixelCentre(2, 3),
        Color.fromARGB(255, (i * 7) % 256, (i * 13) % 256, (i * 29) % 256),
      );

      await _endTest(tester);
    },
  );

  testWidgets(
    'subject adjust brightness paints the primary near-white; identity '
    'keeps source colours',
    (tester) async {
      final harness = await pumpCanvas(tester);

      const i = 3 * _sourceSide + 2;
      final identityColor = Color.fromARGB(
        255,
        (i * 7) % 256,
        (i * 13) % 256,
        (i * 29) % 256,
      );
      final probe = _sourcePixelCentre(2, 3);

      _expectPaintedColor(await _capturePainted(tester), probe, identityColor);

      harness.controller.setSubjectAdjust(const SubjectAdjust(brightness: 1));
      await tester.pump();

      final bright = await _capturePainted(tester);
      final base = (probe.dy.floor() * 512 + probe.dx.floor()) * 4;
      expect(bright[base], greaterThanOrEqualTo(240), reason: 'red');
      expect(bright[base + 1], greaterThanOrEqualTo(240), reason: 'green');
      expect(bright[base + 2], greaterThanOrEqualTo(240), reason: 'blue');

      harness.controller.setSubjectAdjust(const SubjectAdjust());
      await tester.pump();
      _expectPaintedColor(await _capturePainted(tester), probe, identityColor);

      await _endTest(tester);
    },
  );

  testWidgets(
    'adjust brightness on a cutout grades the inside and keeps the outside cut',
    (tester) async {
      final harness = await pumpCanvas(tester, autoMask: _blockMask());
      expect(harness.session.maskImage, isNotNull);

      harness.controller.setSubjectAdjust(const SubjectAdjust(brightness: 1));
      await tester.pump();

      final painted = await _capturePainted(tester);
      final probe = _sourcePixelCentre(3, 3);
      final base = (probe.dy.floor() * 512 + probe.dx.floor()) * 4;
      expect(painted[base], greaterThanOrEqualTo(240), reason: 'red');
      expect(painted[base + 1], greaterThanOrEqualTo(240), reason: 'green');
      expect(painted[base + 2], greaterThanOrEqualTo(240), reason: 'blue');

      _expectPaintedColor(painted, const Offset(40, 40), const Color(0xFF26272C));

      await _endTest(tester);
    },
  );

  testWidgets(
    'an image-tool drag commits one extra transform, undoable in one step',
    (tester) async {
      final harness = await pumpCanvas(tester);
      late String extraId;
      await tester.runAsync(() async {
        extraId = await harness.controller.addImageSubject(extraPng);
      });
      harness.controller.selectTool(EditorTool.transform);
      harness.controller.selectImageSubject(extraId);
      await tester.pump();

      final gesture = await tester.startGesture(const Offset(200, 200));
      await tester.pump();
      await gesture.moveTo(const Offset(260, 220));
      await tester.pump();
      await gesture.moveTo(const Offset(300, 260));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      final extra = harness.session.project.imageSubjects.single;
      expect(extra.transform.offset, const Offset(100, 60));
      expect(harness.session.canUndo, isTrue);

      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      expect(
        harness.session.project.imageSubjects.single.transform.offset,
        Offset.zero,
      );

      await _endTest(tester);
    },
  );

  testWidgets('the Transform tool moves the selected extra, not the primary', (
    tester,
  ) async {
    final harness = await pumpCanvas(tester);
    late String extraId;
    await tester.runAsync(() async {
      extraId = await harness.controller.addImageSubject(extraPng);
    });
    harness.controller.selectImageSubject(extraId);
    harness.controller.selectTool(EditorTool.transform);
    await tester.pump();

    final gesture = await tester.startGesture(const Offset(200, 200));
    await tester.pump();
    await gesture.moveTo(const Offset(300, 260));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(
      harness.session.project.imageSubjects.single.transform.offset,
      const Offset(100, 60),
    );
    expect(harness.session.project.subjectTransform.offset, Offset.zero);

    await _endTest(tester);
  });

  testWidgets('the crop tool on the primary does not paint extras', (
    tester,
  ) async {
    final harness = await pumpCanvas(tester);
    await tester.runAsync(() async {
      await harness.controller.addImageSubject(extraPng);
    });
    harness.controller.selectImageSubject(null);
    harness.controller.selectTool(EditorTool.crop);
    await tester.pump();

    // Same probe as the uncut source fill test: crop previews the RAW
    // primary photo, so this pixel is the primary — not the magenta extra.
    const i = 3 * _sourceSide + 2;
    _expectPaintedColor(
      await _capturePainted(tester),
      _sourcePixelCentre(2, 3),
      Color.fromARGB(255, (i * 7) % 256, (i * 13) % 256, (i * 29) % 256),
    );

    await _endTest(tester);
  });

  testWidgets('the crop tool on an extra previews that extra and crops it', (
    tester,
  ) async {
    final harness = await pumpCanvas(tester);
    late String extraId;
    await tester.runAsync(() async {
      extraId = await harness.controller.addImageSubject(extraPng);
    });
    harness.controller.selectImageSubject(extraId);
    harness.controller.selectTool(EditorTool.crop);
    await tester.pump();

    _expectPaintedColor(
      await _capturePainted(tester),
      _sourcePixelCentre(2, 3),
      _extraFill,
    );

    harness.controller.setCropRect(const CropRect(2, 2, 4, 4));
    await tester.pump();
    expect(harness.session.project.cropRect, isNull);
    expect(harness.session.project.imageSubjects.single.cropRect, isNotNull);
    expect(harness.session.project.imageSubjects.single.cropRect!.left, 2);

    await _endTest(tester);
  });

  testWidgets('a cutout drag on a selected extra leaves the primary mask', (
    tester,
  ) async {
    final harness = await pumpCanvas(tester);
    await tester.runAsync(() async {
      await harness.controller.addImageSubject(extraPng);
    });
    harness.controller.selectTool(EditorTool.cutout);
    await tester.pump();

    final gesture = await tester.startGesture(const Offset(256, 256));
    await tester.pump();
    await gesture.moveTo(const Offset(300, 256));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    await settle(tester, () {
      final extra = harness.session.extraSubjects.single.maskImage;
      return extra != null;
    });
    expect(harness.session.maskImage, isNull);
    expect(harness.session.extraSubjects.single.maskImage, isNotNull);

    await _endTest(tester);
  });

  testWidgets(
    'a live erase on a selected extra punches the extra, not the primary',
    (tester) async {
      final harness = await pumpCanvas(tester);
      await tester.runAsync(() async {
        await harness.controller.addImageSubject(extraPng);
      });
      harness.controller.selectTool(EditorTool.cutout);
      // Default radius 24 misses the source-pixel centre 32 units off the
      // stroke; the live punch is 512-space, unlike the committed 8×8 mask.
      harness.controller.setBrushRadius(40);
      await tester.pump();

      final gesture = await tester.startGesture(const Offset(256, 256));
      await tester.pump();
      await gesture.moveTo(const Offset(300, 256));
      await tester.pump();

      final painted = await _capturePainted(tester);
      // Through the extra hole: the primary source, not magenta and not a
      // hole in the primary that the extra would still cover.
      const i = 4 * _sourceSide + 4;
      _expectPaintedColor(
        painted,
        _sourcePixelCentre(4, 4),
        Color.fromARGB(255, (i * 7) % 256, (i * 13) % 256, (i * 29) % 256),
      );
      _expectPaintedColor(painted, const Offset(80, 80), _extraFill);

      await gesture.up();
      await tester.pump();
      await _endTest(tester);
    },
  );

  testWidgets(
    'a selected extra with a mask paints its own outline silhouette',
    (tester) async {
      final harness = await pumpCanvas(tester);
      late String extraId;
      await tester.runAsync(() async {
        extraId = await harness.controller.addImageSubject(extraPng);
      });
      await tester.pump();
      await settle(
        tester,
        () => harness.session.selectedImageSubjectId == extraId,
      );
      harness.controller.selectTool(EditorTool.cutout);
      await tester.pump();

      final gesture = await tester.startGesture(const Offset(256, 256));
      await tester.pump();
      await gesture.moveTo(const Offset(300, 256));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      await settle(tester, () {
        return harness.session.extraSubjects.single.maskImage != null;
      });

      harness.controller.setOutline(
        const OutlineSettings(enabled: true, width: 64, colorArgb: 0xFF00FFFF),
      );
      await tester.pump();
      await settle(tester, () => editorCanvasExtraOutlineRebuilds > 0);
      await settleFrames(tester);

      expect(editorCanvasExtraOutlineRebuilds, greaterThan(0));
      expect(harness.session.project.outline.enabled, isFalse);
      expect(editorCanvasOutlineRebuilds, 0);

      // The copied extra cutout is a soft 0.375-source-px brush, so the
      // hole's silhouette sits next to magenta extra texels. Medium
      // filtering mixes a few channels; slack covers that bleed.
      _expectPaintedColor(
        await _capturePainted(tester),
        _sourcePixelCentre(4, 4),
        const Color(0xFF00FFFF),
        tolerance: 16,
      );
      expect(tester.takeException(), isNull);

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
      expect(harness.session.editingTextLayerId, isNull);
      expect(find.byKey(const Key('editorCanvasTextField')), findsNothing);
      expect(
        harness.session.project.textLayers.single.transform.offset,
        const Offset(256, 256),
      );

      // The layer's offset IS its centre, so its own centre always hits.
      await tester.tapAt(const Offset(256, 256));
      await tester.pump();
      expect(harness.session.selectedTextLayerId, id);
      expect(harness.session.editingTextLayerId, id);
      expect(find.byKey(const Key('editorCanvasTextField')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('editorCanvasTextField')))
            .controller!
            .text,
        harness.session.project.textLayers.single.text,
      );

      // Far below a single line of 64-unit text: a miss.
      await tester.tapAt(const Offset(256, 470));
      await tester.pump();
      expect(harness.session.selectedTextLayerId, isNull);
      expect(harness.session.editingTextLayerId, isNull);
      expect(find.byKey(const Key('editorCanvasTextField')), findsNothing);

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
      // Selected, not editing: the on-canvas field must not steal the drag.
      harness.controller.endEditingTextLayer();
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
    'a selected-layer box handle stretch grows boxWidth, not fontSize, '
    'and undoes in one step',
    (tester) async {
      final harness = await pumpCanvas(tester);
      final id = harness.controller.addTextLayer();
      harness.controller.selectTool(EditorTool.text);
      harness.controller.endEditingTextLayer();
      await tester.pump();

      expect(harness.session.selectedTextLayerId, id);
      expect(harness.session.editingTextLayerId, isNull);

      // Default "Tap to edit" at 64px is wider than the 512 frame, so the
      // right handle sits off-screen. Pin a box that keeps it in view.
      harness.controller.updateTextLayer(
        harness.session.project.textLayers.single.copyWith(boxWidth: () => 120),
      );
      await tester.pump();

      expect(find.byKey(const Key('editorTextBoxHandleRight')), findsOneWidget);

      final before = harness.session.project.textLayers.single;
      final startWidth = textLayerBoxSize(before).width;
      final startFontSize = before.fontSize;
      expect(startWidth, 120);
      expect(before.boxHeight, isNull);

      await tester.drag(
        find.byKey(const Key('editorTextBoxHandleRight')),
        const Offset(48, 0),
      );
      await tester.pump();

      final stretched = harness.session.project.textLayers.single;
      expect(stretched.boxWidth, isNotNull);
      expect(stretched.boxWidth!, greaterThan(startWidth));
      expect(stretched.fontSize, startFontSize);
      expect(stretched.boxHeight, isNull);

      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      final restored = harness.session.project.textLayers.single;
      expect(restored.boxWidth, 120);
      expect(restored.boxHeight, isNull);
      expect(restored.fontSize, startFontSize);
      expect(harness.session.canUndo, isTrue);

      await _endTest(tester);
    },
  );

  testWidgets('a draw-tool drag commits one stroke; two fingers abandon it', (
    tester,
  ) async {
    final harness = await pumpCanvas(tester);
    harness.controller.selectTool(EditorTool.draw);
    await tester.pump();
    expect(harness.session.drawBrushKind, DrawBrushKind.pen);
    expect(harness.session.drawBrushWidth, defaultDrawBrushWidth);
    expect(harness.session.drawColorArgb, 0xFFFFFFFF);
    expect(harness.session.project.drawStrokes, isEmpty);

    final strokeGesture = await tester.startGesture(const Offset(80, 80));
    await tester.pump();
    await strokeGesture.moveTo(const Offset(200, 80));
    await tester.pump();
    await strokeGesture.up();
    await tester.pump();

    expect(harness.session.project.drawStrokes, hasLength(1));
    final stroke = harness.session.project.drawStrokes.single;
    expect(stroke.kind, DrawBrushKind.pen);
    expect(stroke.width, 12);
    expect(stroke.colorArgb, 0xFFFFFFFF);
    expect(stroke.points.length.isEven, isTrue);
    expect(stroke.points.length, greaterThanOrEqualTo(2));
    expect(stroke.points[0], closeTo(80, 1));
    expect(stroke.points[1], closeTo(80, 1));
    expect(stroke.points[stroke.points.length - 2], closeTo(200, 1));
    expect(stroke.points.last, closeTo(80, 1));

    await tester.runAsync(harness.controller.undo);
    await tester.pump();
    expect(harness.session.project.drawStrokes, isEmpty);

    final first = await tester.startGesture(const Offset(80, 80), pointer: 41);
    await tester.pump();
    await first.moveTo(const Offset(140, 80));
    await tester.pump();
    final second = await tester.startGesture(
      const Offset(200, 200),
      pointer: 42,
    );
    await tester.pump();
    await second.moveTo(const Offset(220, 220));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump();

    expect(harness.session.project.drawStrokes, isEmpty);
    expect(harness.session.canUndo, isFalse);

    await _endTest(tester);
  });

  testWidgets(
    'the outline silhouette is dilated once and reused until what it is made '
    'of changes',
    (tester) async {
      final harness = await pumpCanvas(
        tester,
        autoMask: _blockMask(),
        outline: const OutlineSettings(),
      );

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

  testWidgets(
    'the crop tool fits the committed crop to the frame and keeps the '
    'cropped-away photo dimmed around it',
    (tester) async {
      // A landscape crop, so the contain-fit leaves a band of cropped-away
      // photo above and below it to probe. It sits entirely outside the kept
      // 24..40 block of the cutout, so seeing the photo at all in there also
      // proves the crop preview skips the mask stencil.
      const view = Rect.fromLTWH(8, 8, 16, 8);
      final harness = await pumpCropCanvas(
        tester,
        cropRect: const CropRect(8, 8, 16, 8),
        autoMask: _cropBlockMask(),
      );
      expect(harness.session.maskImage, isNotNull);
      // The mask arrived with the session, but the outline silhouette it
      // implies is still being rasterised; let it land so the capture below is
      // of a settled frame.
      await settleFrames(tester);

      final painted = await _capturePainted(tester);

      // 16 source px across the 512 frame is 32 screen px per source px, so
      // the crop's own centre — source (16,12) — is the centre of the frame,
      // at FULL opacity. Before the re-fit, screen (256,256) showed source
      // (32,32), the corner where all four quadrants meet.
      _expectPaintedColor(
        painted,
        _cropSourceToScreen(16, 12, view: view),
        _cropQuadrantTopLeft,
      );
      expect(_cropSourceToScreen(16, 12, view: view), const Offset(256, 256));

      // The letterbox bands above and below the crop: the same quadrant of the
      // photo, still visible at the context opacity over the checkerboard,
      // with the scrim on top. Source y=6 and y=18 are both outside the crop's
      // 8..16, and both land on a checkerboardA cell.
      const checkerboardA = Color(0xFF26272C);
      _expectPaintedColor(
        painted,
        _cropSourceToScreen(16, 6, view: view),
        _croppedAway(_cropQuadrantTopLeft, checkerboardA),
      );
      _expectPaintedColor(
        painted,
        _cropSourceToScreen(16, 18, view: view),
        _croppedAway(_cropQuadrantTopLeft, checkerboardA),
      );

      // The rect's top-left corner lands on the frame's left edge at screen
      // (0,128) and carries a filled accent handle of 6 px radius; probed 2 px
      // inside it, clear of the disc's antialiased rim.
      expect(_cropSourceToScreen(8, 8, view: view), const Offset(0, 128));
      _expectPaintedColor(painted, const Offset(2, 130), AppColors.dark.accent);

      expect(tester.takeException(), isNull);

      await _endTest(tester);
    },
  );

  testWidgets(
    'a corner drag resizes the crop rect with the opposite corner anchored',
    (tester) async {
      final harness = await pumpCropCanvas(
        tester,
        cropRect: const CropRect(8, 8, 32, 32),
      );

      // The view is fitted to the crop, so source (8,8)-(40,40) IS the frame:
      // 16 screen px per source px, and the bottom-right corner sits on the
      // frame's own corner at screen (512,512) — off the viewport, so it is
      // grabbed from 12 px inside, well within the 24 px handle slop. Then
      // pulled 128 screen px = 8 source px in on both axes.
      expect(
        _cropSourceToScreen(40, 40, view: const Rect.fromLTWH(8, 8, 32, 32)),
        const Offset(512, 512),
      );
      final gesture = await tester.startGesture(const Offset(500, 500));
      await tester.pump();
      await gesture.moveTo(const Offset(436, 436));
      await tester.pump();
      await gesture.moveTo(const Offset(372, 372));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      _expectCropRect(
        harness.session.project.cropRect,
        const Rect.fromLTWH(8, 8, 24, 24),
      );

      // The two pointer moves are one history entry, on top of the one the
      // starting crop rect cost.
      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      _expectCropRect(
        harness.session.project.cropRect,
        const Rect.fromLTWH(8, 8, 32, 32),
      );
      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      expect(harness.session.project.cropRect, isNull);
      expect(harness.session.canUndo, isFalse);

      await _endTest(tester);
    },
  );

  testWidgets('an edge drag moves that edge only', (tester) async {
    final harness = await pumpCropCanvas(
      tester,
      cropRect: const CropRect(8, 8, 32, 32),
    );

    // The left edge of the re-fitted crop is the frame's left edge, so it too
    // is grabbed from just inside; then dragged 64 screen px (4 source px)
    // right — and 44 px down, which an edge resize must ignore entirely.
    final gesture = await tester.startGesture(const Offset(10, 256));
    await tester.pump();
    await gesture.moveTo(const Offset(74, 300));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    _expectCropRect(
      harness.session.project.cropRect,
      const Rect.fromLTWH(12, 8, 28, 32),
    );

    await _endTest(tester);
  });

  testWidgets('a drag inside the rect moves it without changing its size', (
    tester,
  ) async {
    final harness = await pumpCropCanvas(
      tester,
      cropRect: const CropRect(8, 8, 32, 32),
    );

    final gesture = await tester.startGesture(const Offset(256, 256));
    await tester.pump();
    await gesture.moveTo(const Offset(320, 192));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // +64,-64 screen px is +4,-4 source px through the re-fitted view, and the
    // size is untouched.
    _expectCropRect(
      harness.session.project.cropRect,
      const Rect.fromLTWH(12, 4, 32, 32),
    );

    await _endTest(tester);
  });

  testWidgets('a move that runs off the source commits a clamped rect', (
    tester,
  ) async {
    // A crop already close to the source's bottom-right corner, so a drag the
    // viewport is big enough to make really does run off it.
    final harness = await pumpCropCanvas(
      tester,
      cropRect: const CropRect(24, 24, 32, 32),
    );

    final gesture = await tester.startGesture(const Offset(256, 256));
    await tester.pump();
    await gesture.moveTo(const Offset(500, 500));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // +244 screen px is +15.25 source px, which would put the rect at 39.25
    // and hang 7.25 px off a 64 px source; a move keeps its size, so it stops
    // at 64 - 32 on both axes.
    _expectCropRect(
      harness.session.project.cropRect,
      const Rect.fromLTWH(32, 32, 32, 32),
    );

    await _endTest(tester);
  });

  testWidgets('a resize past the minimum side commits a 16 source px side', (
    tester,
  ) async {
    final harness = await pumpCropCanvas(
      tester,
      cropRect: const CropRect(8, 8, 32, 32),
    );

    // The right edge (the frame's right edge, grabbed from 8 px inside)
    // dragged 404 screen px = 25.25 source px left, which would leave a
    // 6.75 px wide crop.
    final gesture = await tester.startGesture(const Offset(504, 256));
    await tester.pump();
    await gesture.moveTo(const Offset(100, 256));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    _expectCropRect(
      harness.session.project.cropRect,
      const Rect.fromLTWH(8, 8, 16, 32),
    );
    expect(minCropSourcePx, 16.0);

    await _endTest(tester);
  });

  testWidgets(
    'on a source smaller than the minimum side, a resize gets the whole side',
    (tester) async {
      // The default 8x8 photo is smaller than the 16 source px minimum, so the
      // minimum side degrades to the source side instead of becoming
      // unsatisfiable.
      final harness = await pumpCanvas(tester);
      harness.controller.selectTool(EditorTool.crop);
      harness.controller.setCropRect(const CropRect(0, 0, 8, 4));
      await tester.pump();

      // The 8x4 crop fitted to the frame is 64 screen px per source px, so it
      // spans screen y 128..384; the middle of its bottom edge is grabbed from
      // 4 px inside and dragged 80 screen px (1.25 source px) up, which would
      // leave a 2.75 px tall crop.
      final gesture = await tester.startGesture(const Offset(256, 380));
      await tester.pump();
      await gesture.moveTo(const Offset(256, 300));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      _expectCropRect(
        harness.session.project.cropRect,
        const Rect.fromLTWH(0, 0, 8, 8),
      );
      expect(tester.takeException(), isNull);

      await _endTest(tester);
    },
  );

  testWidgets('a drag that starts off the rect navigates instead of cropping', (
    tester,
  ) async {
    // A landscape crop, so the re-fitted view leaves a band of viewport that
    // is off the rect at all: a square crop fills the frame edge to edge.
    final harness = await pumpCropCanvas(
      tester,
      cropRect: const CropRect(8, 8, 32, 16),
    );

    // The rect spans screen y 128..384, so (256,60) is 68 screen px from its
    // top edge and 262 from the nearest corner — well outside the 24 px grab
    // slop, and not inside the rect either.
    await tester.dragFrom(const Offset(256, 60), const Offset(60, 40));
    await tester.pump();

    _expectCropRect(
      harness.session.project.cropRect,
      const Rect.fromLTWH(8, 8, 32, 16),
    );

    // The starting crop rect is the ONLY history entry: the pan pushed none.
    await tester.runAsync(harness.controller.undo);
    await tester.pump();
    expect(harness.session.project.cropRect, isNull);
    expect(harness.session.canUndo, isFalse);

    await _endTest(tester);
  });

  testWidgets(
    'a crop drag commits once through a mid-drag pointer-count change',
    (tester) async {
      final harness = await pumpCropCanvas(
        tester,
        cropRect: const CropRect(8, 8, 32, 32),
      );

      // Same trap as the transform drags: the recogniser restarts on every
      // pointer-count change and rebases its own baseline, so committing
      // against that baseline would drop this drag on the floor.
      final first = await tester.startGesture(
        const Offset(256, 256),
        pointer: 31,
      );
      await tester.pump();
      await first.moveTo(const Offset(320, 192));
      await tester.pump();

      final second = await tester.startGesture(
        const Offset(400, 400),
        pointer: 32,
      );
      await tester.pump();
      // Zero delta, so the two-finger detour must contribute nothing.
      await second.moveTo(const Offset(400, 400));
      await tester.pump();
      await second.up();
      await tester.pump();
      await first.up();
      await tester.pump();

      // Exactly the single-finger result, and reachable in one undo.
      _expectCropRect(
        harness.session.project.cropRect,
        const Rect.fromLTWH(12, 4, 32, 32),
      );
      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      _expectCropRect(
        harness.session.project.cropRect,
        const Rect.fromLTWH(8, 8, 32, 32),
      );

      await _endTest(tester);
    },
  );

  testWidgets(
    'a second crop drag maps through the re-fitted view, not the original one',
    (tester) async {
      final harness = await pumpCropCanvas(tester);
      expect(harness.session.project.cropRect, isNull);

      // Uncropped, so the whole 64 px photo is fitted: 8 screen px per source
      // px, and the working rect's bottom-right corner is the frame's own
      // corner, grabbed from 12 px inside it. 256 screen px in is 32 source
      // px.
      final first = await tester.startGesture(const Offset(500, 500));
      await tester.pump();
      await first.moveTo(const Offset(244, 244));
      await tester.pump();
      await first.up();
      await tester.pump();
      await tester.pump();

      _expectCropRect(
        harness.session.project.cropRect,
        const Rect.fromLTWH(0, 0, 32, 32),
      );

      // The release re-fitted the view onto that crop: 32 source px across the
      // frame is 16 screen px per source px, so the corner is back on the
      // frame's corner and the SAME grab point still grabs it — but 128 screen
      // px in is now 8 source px, not the 16 the original view would have made
      // of it.
      final second = await tester.startGesture(const Offset(500, 500));
      await tester.pump();
      await second.moveTo(const Offset(372, 372));
      await tester.pump();
      await second.up();
      await tester.pump();

      _expectCropRect(
        harness.session.project.cropRect,
        const Rect.fromLTWH(0, 0, 24, 24),
      );

      // Two drags, two history entries: the first undo lands exactly on the
      // rect the second drag started from.
      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      _expectCropRect(
        harness.session.project.cropRect,
        const Rect.fromLTWH(0, 0, 32, 32),
      );
      await tester.runAsync(harness.controller.undo);
      await tester.pump();
      expect(harness.session.project.cropRect, isNull);
      expect(harness.session.canUndo, isFalse);

      await _endTest(tester);
    },
  );

  testWidgets('a crop gesture that moves nothing commits nothing', (
    tester,
  ) async {
    final harness = await pumpCropCanvas(tester);
    expect(harness.session.project.cropRect, isNull);
    expect(harness.session.canUndo, isFalse);

    // The working rect of an uncropped project is the full source bounds;
    // releasing on it must not push a phantom undo entry.
    await tester.tapAt(const Offset(256, 256));
    await tester.pump();

    expect(harness.session.project.cropRect, isNull);
    expect(harness.session.canUndo, isFalse);
    expect(harness.session.isDirty, isTrue, reason: 'the draft itself');
    expect(tester.takeException(), isNull);

    await _endTest(tester);
  });

  testWidgets(
    'an armed cutout tap keeps a mask island and does not bake a stroke',
    (tester) async {
      final harness = await pumpCanvas(tester, autoMask: _blockMask());
      harness.controller.selectTool(EditorTool.cutout);
      harness.controller.setKeepComponentArmed(true);
      await tester.pump();

      expect(harness.session.tool, EditorTool.cutout);
      expect(harness.session.keepComponentArmed, isTrue);
      expect(harness.session.maskImage, isNotNull);

      final before = await _maskBytesOf(tester, harness.session.maskImage!);
      expect(before[_pixel(4, 4)], 255);
      expect(before[_pixel(0, 0)], 0);

      await tester.tapAt(const Offset(256, 256));
      await tester.pump();
      await settle(tester, () => !harness.session.keepComponentArmed);

      expect(harness.session.keepComponentArmed, isFalse);
      expect(harness.session.canUndo, isTrue);

      final after = await _maskBytesOf(tester, harness.session.maskImage!);
      // A brush dab at the canvas centre would erase source (4,4). Keep
      // of the middle island leaves that pixel kept.
      expect(after[_pixel(4, 4)], 255);
      expect(after[_pixel(3, 3)], 255);
      expect(after[_pixel(0, 0)], 0);

      await _endTest(tester);
    },
  );

  testWidgets(
    'an armed cutout drag does not bake a stroke or keep an island',
    (tester) async {
      final harness = await pumpCanvas(tester, autoMask: _blockMask());
      harness.controller.selectTool(EditorTool.cutout);
      harness.controller.setKeepComponentArmed(true);
      await tester.pump();

      final before = await _maskBytesOf(tester, harness.session.maskImage!);

      final gesture = await tester.startGesture(const Offset(128, 256));
      await tester.pump();
      await gesture.moveTo(const Offset(384, 256));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(harness.session.keepComponentArmed, isTrue);
      expect(harness.session.canUndo, isFalse);
      final after = await _maskBytesOf(tester, harness.session.maskImage!);
      expect(after, before);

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
