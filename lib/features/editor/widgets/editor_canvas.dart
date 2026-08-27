/// FROZEN SHELL — the interactive editor canvas. Implemented in M5 T7.
///
/// Owns everything inside the drawing area: checkerboard backdrop, the
/// subject composited through SubjectGeometry (source x mask via saveLayer +
/// BlendMode.srcIn), outline preview, text layers, viewport pinch-zoom/pan,
/// and tool-dependent gestures (brush strokes -> controller.commitStroke
/// with 512-space points; transform drags in the transform tool; text layer
/// drag/scale/rotate + tap-to-select in the text tool; the crop rect overlay
/// and its move/resize drags in the crop tool, where the RAW source is
/// previewed instead of the composited subject — the committed crop filling
/// the frame, its surroundings dimmed around it).
///
/// The chrome (tool rail, panels, app bar) lives in EditorScreen (T8), which
/// embeds this widget and communicates with it ONLY through the shared
/// EditorController — no constructor callbacks, no keys.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/tokens.dart';
import '../editor_project.dart';
import '../editor_state.dart';
import '../mask_ops.dart';
import '../segmentation_service.dart' show maskFromDecodedRgba;
import '../subject_geometry.dart';

/// Viewport zoom bounds. Zoom and pan move the artwork INSIDE a fixed
/// sticker frame; they never touch the subject's own [LayerTransform], so
/// nothing here reaches the exported sticker.
const double _minZoom = 1.0;
const double _maxZoom = 8.0;

/// Pinch clamp for the subject's own scale (transform tool).
const double _minSubjectScale = 0.1;
const double _maxSubjectScale = 10.0;

/// Widths in screen pixels; each is divided by the view scale before it is
/// used inside the 512-space section, so chrome keeps a constant on-screen
/// weight at every zoom level.
const double _frameBorderWidth = 1.0;
const double _selectionStrokeWidth = 1.5;
const double _brushCursorStrokeWidth = 1.5;
const double _selectionDashLength = 6.0;
const double _selectionDashGap = 4.0;

/// Transparency checkerboard cell, in 512-space (so it is clipped exactly by
/// the frame and makes the zoom level legible).
const double _checkerboardCell = 16.0;

/// Breathing room between a text layer's glyph box and its selection
/// rectangle, in 512-space. The same padded box is what taps hit-test
/// against, so what the user grabs is exactly what they see.
const double _selectionPadding = 6.0;

/// Crop overlay chrome: border weight and corner-handle radius in screen
/// pixels (divided by the view scale where they are used), plus the scrim that
/// dims the part of the source the crop throws away.
const double _cropBorderWidth = 2.0;
const double _cropHandleRadius = 6.0;
const Color _cropScrimColor = Color(0x99000000);

/// How much of the cropped-away surroundings survives once the crop itself
/// fills the frame: 0x59/0xFF = 35% of the photo, so an outward drag has
/// something to aim at. Applied as a layer opacity, so only the alpha of this
/// color is ever used.
const Color _cropContextTint = Color(0x59000000);

/// How close to a corner or an edge of the crop rect, in SCREEN pixels, one
/// finger has to land to grab it rather than move the whole rect. Screen
/// pixels, so the handles feel the same size at every zoom level.
const double _cropHandleTouchSlop = 24.0;

/// Minimum 512-space distance between two sampled stroke points: a slow drag
/// would otherwise pile up thousands of near-identical points for the
/// controller to bake.
const double _minStrokeSampleDistance = 1.0;

/// The sticker frame in 512-space.
const Rect _canvasFrame = Rect.fromLTWH(
  0,
  0,
  SubjectGeometry.canvasSide,
  SubjectGeometry.canvasSide,
);

/// The canvas is always dark (see [editorCanvasColor]) so artwork colors read
/// true; its own chrome therefore takes the dark palette whatever the ambient
/// theme is.
const AppColors _canvasColors = AppColors.dark;

/// Test-only: how many times the outline silhouette has been rasterised.
/// Every increment is exactly one [dilateMask] call, so a test can prove the
/// cache holds across repaints, pointer events and unrelated session
/// changes.
@visibleForTesting
int editorCanvasOutlineRebuilds = 0;

/// The 512-space point under [localPoint] (a pointer position in the canvas
/// widget's own coordinates) for the viewport described by [viewportSize],
/// [zoom] and [pan].
///
/// This and [canvasToViewportPoint] are the only definition of the
/// screen<->512 mapping, so gestures and painting cannot drift apart.
@visibleForTesting
Offset viewportToCanvasPoint(
  Offset localPoint, {
  required Size viewportSize,
  required double zoom,
  required Offset pan,
}) {
  final clamped = _clampContentPan(zoom, pan);
  final displayed =
      (localPoint - _frameOrigin(viewportSize)) / _viewportFit(viewportSize);
  return (displayed - clamped - _canvasCenter) / zoom + _canvasCenter;
}

/// Inverse of [viewportToCanvasPoint].
@visibleForTesting
Offset canvasToViewportPoint(
  Offset canvasPoint, {
  required Size viewportSize,
  required double zoom,
  required Offset pan,
}) {
  final clamped = _clampContentPan(zoom, pan);
  final displayed =
      (canvasPoint - _canvasCenter) * zoom + _canvasCenter + clamped;
  return displayed * _viewportFit(viewportSize) + _frameOrigin(viewportSize);
}

/// The sticker frame's screen-space rect: always contain-fitted and centred,
/// independent of zoom and pan.
@visibleForTesting
Rect editorCanvasFrameRect(Size viewportSize) {
  final side = SubjectGeometry.canvasSide * _viewportFit(viewportSize);
  final origin = _frameOrigin(viewportSize);
  return Rect.fromLTWH(origin.dx, origin.dy, side, side);
}

/// Contain-fit of the 512 frame into [viewportSize].
double _viewportFit(Size viewportSize) =>
    viewportSize.shortestSide / SubjectGeometry.canvasSide;

/// 512-space -> screen-space scale of the *content* (frame scale × zoom).
/// Used to convert a screen-space drag into 512-space.
double _viewScale(Size viewportSize, double zoom) =>
    _viewportFit(viewportSize) * zoom;

const Offset _canvasCenter = Offset(
  SubjectGeometry.canvasSide / 2,
  SubjectGeometry.canvasSide / 2,
);

/// Screen-space top-left of the sticker frame. Zoom and pan never move this.
Offset _frameOrigin(Size viewportSize) {
  final side = SubjectGeometry.canvasSide * _viewportFit(viewportSize);
  return Offset(
    (viewportSize.width - side) / 2,
    (viewportSize.height - side) / 2,
  );
}

/// Content pan in 512-space: locked at zoom 1, and at zoom > 1 limited so
/// the scaled artwork still covers the frame.
Offset _clampContentPan(double zoom, Offset pan) {
  if (zoom <= 1) return Offset.zero;
  final limit = _canvasCenter.dx * (zoom - 1);
  return Offset(pan.dx.clamp(-limit, limit), pan.dy.clamp(-limit, limit));
}

class EditorCanvas extends ConsumerWidget {
  const EditorCanvas({super.key, required this.args});

  /// Same args as the screen's controller — the canvas watches
  /// editorControllerProvider(args) itself.
  final EditorArgs args;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = editorControllerProvider(args);
    final session = ref.watch(provider).value;
    if (session == null) {
      // Progress and failure chrome belong to EditorScreen; the drawing area
      // just stays empty until there is a session to draw.
      return ColoredBox(color: editorCanvasColor);
    }
    return _EditorCanvasSurface(
      session: session,
      controller: ref.read(provider.notifier),
    );
  }
}

/// What the in-flight gesture is doing, chosen from the active tool and the
/// pointer count when the scale recogniser starts.
enum _GestureMode {
  none,
  viewport,
  brush,
  subject,
  textLayer,
  imageSubject,
  crop,
}

/// What a single-finger crop drag grabbed: a corner (both of its edges move,
/// so the opposite corner stays anchored), one edge (that edge only), or the
/// rect itself (position moves, size does not).
enum _CropHandle {
  topLeft(movesLeft: true, movesTop: true),
  top(movesTop: true),
  topRight(movesRight: true, movesTop: true),
  right(movesRight: true),
  bottomRight(movesRight: true, movesBottom: true),
  bottom(movesBottom: true),
  bottomLeft(movesLeft: true, movesBottom: true),
  left(movesLeft: true),
  move();

  const _CropHandle({
    this.movesLeft = false,
    this.movesTop = false,
    this.movesRight = false,
    this.movesBottom = false,
  });

  final bool movesLeft;
  final bool movesTop;
  final bool movesRight;
  final bool movesBottom;
}

/// A brush stroke being drawn, in 512-space. Immutable: appending a point
/// makes a new instance, which is what lets the painter compare by identity.
class _StrokePreview {
  const _StrokePreview(this.points, this.mode);

  /// Flat x,y pairs — exactly what [EditorController.commitStroke] takes.
  final List<double> points;
  final BrushMode mode;

  _StrokePreview extendedTo(Offset point) =>
      _StrokePreview([...points, point.dx, point.dy], mode);

  Offset get last => Offset(points[points.length - 2], points.last);

  Path toPath() {
    final path = Path()..moveTo(points[0], points[1]);
    if (points.length == 2) {
      // A single dab: a round-capped zero-length segment is a disc.
      path.lineTo(points[0], points[1]);
    }
    for (var i = 2; i < points.length; i += 2) {
      path.lineTo(points[i], points[i + 1]);
    }
    return path;
  }
}

/// What the cached outline silhouette was rasterised from. [sourceRadius]
/// folds in the outline width, the crop and the subject scale (it is
/// `outline.width / |effectiveScale|`, straight from [SubjectGeometry]), and
/// nothing else about the project changes the raster — so this is the whole
/// cache key.
class _OutlineKey {
  const _OutlineKey({
    required this.mask,
    required this.colorArgb,
    required this.sourceRadius,
  });

  final ui.Image mask;
  final int colorArgb;
  final double sourceRadius;

  bool matches(_OutlineKey other) =>
      identical(mask, other.mask) &&
      colorArgb == other.colorArgb &&
      sourceRadius == other.sourceRadius;
}

class _EditorCanvasSurface extends StatefulWidget {
  const _EditorCanvasSurface({required this.session, required this.controller});

  final EditorSession session;
  final EditorController controller;

  @override
  State<_EditorCanvasSurface> createState() => _EditorCanvasSurfaceState();
}

class _EditorCanvasSurfaceState extends State<_EditorCanvasSurface> {
  double _zoom = _minZoom;
  Offset _pan = Offset.zero;

  _GestureMode _mode = _GestureMode.none;

  /// Pointers currently down on the canvas. The scale recogniser ends and
  /// restarts its gesture on every pointer-count change (see
  /// [_handlePointerDown]), so "all pointers up" is the only reliable end of
  /// what the user thinks of as one gesture — and that is where mutations are
  /// committed, one history entry per gesture.
  int _activePointers = 0;

  /// Baselines for the current scale sub-gesture. The recogniser rebases its
  /// own scale/rotation whenever the pointer count changes, so these are
  /// simply re-taken in [_handleScaleStart]. They drive the preview delta math
  /// only — never the commit decision, which needs
  /// [_gestureOriginTransform].
  double _startZoom = _minZoom;
  Offset _startFocal = Offset.zero;
  Offset _startFocalCanvas = Offset.zero;
  LayerTransform? _startTransform;

  /// The dragged layer's transform as the SESSION had it when this gesture
  /// truly began (first pointer down), captured once and never rebased.
  ///
  /// [_startTransform] cannot serve as the commit baseline: a pointer-count
  /// change restarts the recogniser, and the restart deliberately rebases
  /// [_startTransform] onto the live preview to keep the delta math smooth.
  /// Comparing against a rebased baseline concludes "nothing changed" for a
  /// drag → second finger → release sequence, which would drop the whole drag
  /// on the floor.
  LayerTransform? _gestureOriginTransform;

  /// Live previews painted over the session's own values, so the controller
  /// sees exactly one mutation (one undo entry) per gesture.
  LayerTransform? _pendingSubjectTransform;
  LayerTransform? _pendingTextTransform;
  String? _draggedTextLayerId;
  LayerTransform? _pendingExtraTransform;
  String? _draggedExtraId;

  /// Last laid-out viewport, so an Image-tool tap can be resolved on
  /// pointer-up without a competing [GestureDetector.onTapUp] (that
  /// recogniser delays [onScaleStart] and shortens the first drag).
  Size _viewport = Size.zero;
  Offset? _imageTapCandidate;

  /// The crop rect being dragged, in SOURCE pixel space, and what the finger
  /// grabbed. [_gestureOriginCropRect] is the commit baseline and follows the
  /// same never-rebased rule as [_gestureOriginTransform]; [_startCropRect] is
  /// this sub-gesture's baseline and IS rebased when the recogniser restarts.
  Rect? _pendingCropRect;
  Rect? _startCropRect;
  Rect? _gestureOriginCropRect;
  _CropHandle? _cropHandle;

  /// The stroke under the finger.
  _StrokePreview? _liveStroke;

  /// A finished stroke that is with the controller: still painted, so it does
  /// not blink out of existence between pointer-up and the baked mask.
  _StrokePreview? _bakingStroke;

  Offset? _brushCursor;

  _OutlineKey? _outlineKey;
  ui.Image? _outlineImage;
  int _outlineToken = 0;

  @override
  void initState() {
    super.initState();
    _syncOutline();
  }

  @override
  void didUpdateWidget(_EditorCanvasSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.session, oldWidget.session)) {
      _syncOutline();
    }
  }

  @override
  void dispose() {
    _outlineImage?.dispose();
    _outlineImage = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        if (!viewport.isFinite || viewport.shortestSide <= 0) {
          return ColoredBox(color: editorCanvasColor);
        }
        _viewport = viewport;
        return MouseRegion(
          onHover: (event) => _handleHover(event.localPosition, viewport),
          onExit: (_) => _handleHoverExit(),
          // Raw pointers, so the end of a gesture is known independently of
          // the scale recogniser's own start/end bookkeeping.
          child: Listener(
            onPointerDown: _handlePointerDown,
            onPointerUp: _handlePointerRelease,
            onPointerCancel: _handlePointerRelease,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: (details) => _handleScaleStart(details, viewport),
              onScaleUpdate: (details) => _handleScaleUpdate(details, viewport),
              // Only the text tool registers a tap recogniser. Image
              // resolves taps on pointer-up (see [_imageTapCandidate]) so
              // a drag's [onScaleStart] is not delayed. Leaving the
              // recogniser out elsewhere keeps a quick cutout tap a real
              // (dab) stroke instead of a swallowed tap.
              onTapUp: widget.session.tool == EditorTool.text
                  ? (details) => _handleTextTap(details.localPosition, viewport)
                  : null,
              child: CustomPaint(
                size: viewport,
                painter: _EditorCanvasPainter(
                  project: widget.session.project,
                  sourceImage: widget.session.sourceImage,
                  cropSourceImage: _cropSourceImage(),
                  editingCropRect: widget.session.editingCropRect,
                  maskImage: widget.session.maskImage,
                  outlineImage: _outlineImage,
                  subjectTransform:
                      _pendingSubjectTransform ??
                      widget.session.project.subjectTransform,
                  textOverrideId: _draggedTextLayerId,
                  textOverrideTransform: _pendingTextTransform,
                  selectedTextLayerId: widget.session.selectedTextLayerId,
                  extraSubjects: widget.session.extraSubjects,
                  extraOverrideId: _draggedExtraId,
                  extraOverrideTransform: _pendingExtraTransform,
                  selectedImageSubjectId: widget.session.selectedImageSubjectId,
                  tool: widget.session.tool,
                  brushRadius: widget.session.brushRadius,
                  stroke: _liveStroke ?? _bakingStroke,
                  brushCursor: _brushCursor,
                  pendingCropRect: _pendingCropRect,
                  cropViewRect: _cropViewRect(),
                  zoom: _zoom,
                  pan: _pan,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // --- Viewport helpers ---------------------------------------------------

  Offset _toCanvas(Offset localPoint, Size viewport) => viewportToCanvasPoint(
    localPoint,
    viewportSize: viewport,
    zoom: _zoom,
    pan: _pan,
  );

  Offset _toScreen(Offset canvasPoint, Size viewport) => canvasToViewportPoint(
    canvasPoint,
    viewportSize: viewport,
    zoom: _zoom,
    pan: _pan,
  );

  /// [_pan] with the content-coverage clamp folded in, so a gesture baseline
  /// never starts from a position the viewport would not have honoured.
  Offset _clampedPan() => _clampContentPan(_zoom, _pan);

  // --- Gestures ----------------------------------------------------------

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers++;
    if (_activePointers == 1 && widget.session.tool != EditorTool.text) {
      _imageTapCandidate = event.localPosition;
    } else {
      _imageTapCandidate = null;
    }
    // Two fingers always mean "navigate", never "paint": a second finger
    // abandons the stroke instead of baking an accidental smear. The scale
    // recogniser restarts itself as a viewport gesture from here.
    if (_activePointers > 1 && _liveStroke != null) {
      setState(() {
        _liveStroke = null;
        _brushCursor = null;
      });
    }
  }

  void _handlePointerRelease(PointerEvent event) {
    if (_activePointers > 0) _activePointers--;
    if (_activePointers != 0) return;
    final imageTap = _imageTapCandidate;
    _imageTapCandidate = null;
    if (imageTap != null &&
        widget.session.tool != EditorTool.text &&
        _viewport.shortestSide > 0) {
      final nextId = _extraIdAt(imageTap, _viewport);
      if (nextId != widget.session.selectedImageSubjectId) {
        if (_liveStroke != null) {
          setState(() {
            _liveStroke = null;
            _brushCursor = null;
          });
        }
        _discardPendingEdits();
        widget.controller.selectImageSubject(nextId);
        return;
      }
    }
    _finishGesture();
  }

  void _discardPendingEdits() {
    _mode = _GestureMode.none;
    setState(() {
      _pendingSubjectTransform = null;
      _pendingTextTransform = null;
      _draggedTextLayerId = null;
      _pendingExtraTransform = null;
      _draggedExtraId = null;
      _startTransform = null;
      _gestureOriginTransform = null;
      _pendingCropRect = null;
      _startCropRect = null;
      _gestureOriginCropRect = null;
      _cropHandle = null;
    });
  }

  void _handleScaleStart(ScaleStartDetails details, Size viewport) {
    final canvasPoint = _toCanvas(details.localFocalPoint, viewport);
    // Hit-tested before the mode is chosen: what the finger grabbed is what
    // decides between editing the crop rect and navigating the viewport.
    final cropHandle =
        widget.session.tool == EditorTool.crop && details.pointerCount == 1
        ? _cropHandleAt(details.localFocalPoint, viewport)
        : null;
    final mode = _modeFor(details.pointerCount, canvasPoint, cropHandle);
    setState(() {
      _pan = _clampedPan();
      _startZoom = _zoom;
      _startFocal = details.localFocalPoint;
      _startFocalCanvas = canvasPoint;
      _mode = mode;
      switch (mode) {
        case _GestureMode.brush:
          _liveStroke = _StrokePreview([
            canvasPoint.dx,
            canvasPoint.dy,
          ], widget.session.brushMode);
          _brushCursor = canvasPoint;
        case _GestureMode.subject:
          // Carry on from the live preview when the recogniser restarted
          // mid-gesture (a finger came or went), so nothing jumps.
          _startTransform =
              _pendingSubjectTransform ??
              widget.session.project.subjectTransform;
          _gestureOriginTransform ??= widget.session.project.subjectTransform;
          _pendingSubjectTransform = _startTransform;
        case _GestureMode.imageSubject:
          final extra = _extraById(_draggedExtraId) ?? _selectedExtra()!;
          _draggedExtraId = extra.subject.id;
          _startTransform = _pendingExtraTransform ?? extra.subject.transform;
          _gestureOriginTransform ??= extra.subject.transform;
          _pendingExtraTransform = _startTransform;
        case _GestureMode.textLayer:
          final layer =
              _textLayerById(_draggedTextLayerId) ?? _selectedTextLayer()!;
          _draggedTextLayerId = layer.id;
          _startTransform = _pendingTextTransform ?? layer.transform;
          _gestureOriginTransform ??= layer.transform;
          _pendingTextTransform = _startTransform;
        case _GestureMode.crop:
          // Same rebasing rule as the transform drags above: carry on from the
          // live preview, but keep the commit baseline the session's own rect.
          _cropHandle = cropHandle;
          _startCropRect = _pendingCropRect ?? _sessionCropRect();
          _gestureOriginCropRect ??= _sessionCropRect();
          _pendingCropRect = _startCropRect;
        case _GestureMode.viewport:
        case _GestureMode.none:
          break;
      }
    });
  }

  _GestureMode _modeFor(
    int pointerCount,
    Offset canvasPoint,
    _CropHandle? cropHandle,
  ) {
    switch (widget.session.tool) {
      case EditorTool.cutout:
        return pointerCount > 1 ? _GestureMode.viewport : _GestureMode.brush;
      case EditorTool.transform:
        return widget.session.selectedImageSubjectId != null
            ? _GestureMode.imageSubject
            : _GestureMode.subject;
      case EditorTool.crop:
        // Two fingers navigate; one finger that landed off the rect navigates
        // too, so there is always a way to pan out of a corner.
        return cropHandle == null ? _GestureMode.viewport : _GestureMode.crop;
      case EditorTool.outline:
        return _GestureMode.viewport;
      case EditorTool.text:
        // A drag already under way keeps the layer it grabbed, even once the
        // focal point has left that layer's box.
        if (_pendingTextTransform != null &&
            _textLayerById(_draggedTextLayerId) != null) {
          return _GestureMode.textLayer;
        }
        final layer = _selectedTextLayer();
        if (layer != null &&
            _textLayerBox(layer, layer.transform).contains(canvasPoint)) {
          return _GestureMode.textLayer;
        }
        return _GestureMode.viewport;
      case EditorTool.image:
        if (_pendingExtraTransform != null &&
            _extraById(_draggedExtraId) != null) {
          return _GestureMode.imageSubject;
        }
        final extra = _selectedExtra();
        if (extra != null && _extraContains(extra, canvasPoint)) {
          return _GestureMode.imageSubject;
        }
        return _GestureMode.viewport;
    }
  }

  void _handleScaleUpdate(ScaleUpdateDetails details, Size viewport) {
    if (_imageTapCandidate != null &&
        (details.localFocalPoint - _startFocal).distance > kTouchSlop) {
      _imageTapCandidate = null;
    }
    switch (_mode) {
      case _GestureMode.viewport:
        _updateViewport(details, viewport);
      case _GestureMode.brush:
        _extendStroke(details.localFocalPoint, viewport);
      case _GestureMode.subject:
        setState(() {
          _pendingSubjectTransform = _draggedTransform(details, viewport);
        });
      case _GestureMode.imageSubject:
        setState(() {
          _pendingExtraTransform = _draggedTransform(details, viewport);
        });
      case _GestureMode.textLayer:
        setState(() {
          _pendingTextTransform = _draggedTransform(details, viewport);
        });
      case _GestureMode.crop:
        _updateCropRect(details.localFocalPoint, viewport);
      case _GestureMode.none:
        break;
    }
  }

  void _updateViewport(ScaleUpdateDetails details, Size viewport) {
    final zoom = (_startZoom * details.scale).clamp(_minZoom, _maxZoom);
    // Keep the 512-space point the gesture started on under the fingers.
    final displayed =
        (details.localFocalPoint - _frameOrigin(viewport)) /
        _viewportFit(viewport);
    final pan =
        displayed - (_startFocalCanvas - _canvasCenter) * zoom - _canvasCenter;
    setState(() {
      _zoom = zoom;
      _pan = _clampContentPan(zoom, pan);
    });
  }

  void _extendStroke(Offset localPoint, Size viewport) {
    final stroke = _liveStroke;
    if (stroke == null) return;
    final point = _toCanvas(localPoint, viewport);
    if ((point - stroke.last).distance < _minStrokeSampleDistance) {
      if (_brushCursor != point) setState(() => _brushCursor = point);
      return;
    }
    setState(() {
      _liveStroke = stroke.extendedTo(point);
      _brushCursor = point;
    });
  }

  // --- Crop rect gestures -------------------------------------------------

  ui.Image _cropSourceImage() =>
      widget.session.selectedExtra?.sourceImage ?? widget.session.sourceImage;

  /// The rect a crop gesture starts from: the session's own crop, or the whole
  /// source when there is none. Used for the commit baseline, so releasing on
  /// the full source bounds of an uncropped project is a no-op.
  Rect _sessionCropRect() =>
      _subjectCropRect(widget.session.editingCropRect, _cropSourceImage());

  /// The rect the overlay draws and gestures act on, in source pixels.
  Rect _workingCropRect() => _pendingCropRect ?? _sessionCropRect();

  /// The SOURCE rect the crop view is contain-fitted to, so the crop the user
  /// committed fills the frame.
  ///
  /// While a crop drag is under way this is the never-rebased gesture origin —
  /// the rect the view was fitted to when the finger went down — so the view
  /// cannot re-fit mid-drag and the handles keep tracking the finger. The
  /// release commit clears it, and the view snaps onto the new crop.
  Rect _cropViewRect() => _gestureOriginCropRect ?? _sessionCropRect();

  /// What the crop rect grabs at [localPoint] (canvas widget coordinates), or
  /// null when the point is off the rect — which makes the gesture a viewport
  /// one. The rect is mapped to the screen through the same helper pair the
  /// overlay is painted with, so what the user grabs is what they see.
  _CropHandle? _cropHandleAt(Offset localPoint, Size viewport) {
    final geometry = _cropViewGeometry(_cropSourceImage(), _cropViewRect());
    if (!geometry.isValid) return null;
    final canvasRect = _cropSourceToCanvasRect(_workingCropRect(), geometry);
    final screenRect = Rect.fromPoints(
      _toScreen(canvasRect.topLeft, viewport),
      _toScreen(canvasRect.bottomRight, viewport),
    );
    return _cropHandleFor(localPoint, screenRect);
  }

  /// Previews the drag: the focal movement is converted to source pixels
  /// through the inverse of the overlay's own mapping (both endpoints, so the
  /// two directions cannot drift), then clamped.
  void _updateCropRect(Offset localFocalPoint, Size viewport) {
    final handle = _cropHandle;
    final start = _startCropRect;
    if (handle == null || start == null) return;
    final source = _cropSourceImage();
    final geometry = _cropViewGeometry(source, _cropViewRect());
    if (!geometry.isValid) return;

    final from = _cropCanvasToSourcePoint(_startFocalCanvas, geometry);
    final to = _cropCanvasToSourcePoint(
      _toCanvas(localFocalPoint, viewport),
      geometry,
    );
    final dragged = _cropRectAfterDrag(
      start,
      handle,
      to - from,
      Size(source.width.toDouble(), source.height.toDouble()),
    );
    if (dragged == _pendingCropRect) return;
    setState(() => _pendingCropRect = dragged);
  }

  /// Hands the finished crop drag to the controller: at most one
  /// [EditorController.setCropRect], and only when the rect really moved away
  /// from where the gesture found it (so an uncropped project releasing on the
  /// full source bounds pushes no undo entry).
  void _commitCropRect() {
    final origin = _gestureOriginCropRect;
    if (origin == null) return;
    final pending = _pendingCropRect;
    // A non-positive side would be rejected by the controller; only a project
    // crop rect from outside the source can produce one, and an anchored
    // resize has no way to fix it.
    if (pending != null &&
        pending != origin &&
        pending.width > 0 &&
        pending.height > 0) {
      widget.controller.setCropRect(
        CropRect(pending.left, pending.top, pending.width, pending.height),
      );
    }
    setState(() {
      _pendingCropRect = null;
      _startCropRect = null;
      _gestureOriginCropRect = null;
      _cropHandle = null;
    });
  }

  /// The dragged layer's transform for this sub-gesture: translated by the
  /// focal movement (converted to 512-space), scaled and rotated by the
  /// pinch. Rotation and scale are about the layer's own centre, which for
  /// the subject IS the canvas centre (see [SubjectGeometry]).
  LayerTransform _draggedTransform(ScaleUpdateDetails details, Size viewport) {
    final start = _startTransform!;
    final delta =
        (details.localFocalPoint - _startFocal) / _viewScale(viewport, _zoom);
    return start.copyWith(
      offset: start.offset + delta,
      scale: (start.scale * details.scale).clamp(
        _minSubjectScale,
        _maxSubjectScale,
      ),
      rotationRad: start.rotationRad + details.rotation,
    );
  }

  /// Every pointer is up, so this is the end of the gesture as the user means
  /// it — whatever was being previewed is handed to the controller here, once,
  /// which is what keeps undo at one entry per gesture.
  void _finishGesture() {
    _mode = _GestureMode.none;
    _bakeLiveStroke();
    _commitDraggedTransform();
    _commitCropRect();
  }

  void _bakeLiveStroke() {
    final stroke = _liveStroke;
    if (stroke == null) return;
    setState(() {
      _liveStroke = null;
      _bakingStroke = stroke;
      _brushCursor = null;
    });
    unawaited(_commitStroke(stroke));
  }

  Future<void> _commitStroke(_StrokePreview stroke) async {
    try {
      await widget.controller.commitStroke(stroke.points);
    } catch (error, stackTrace) {
      // The session can be torn down (editor closed) between pointer-up and
      // the bake landing; there is no chrome here to report through, so a
      // live failure goes to the error reporter and a dead one is expected.
      if (mounted) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'sticker_forge editor',
            context: ErrorDescription('baking a brush stroke into the mask'),
          ),
        );
      }
    } finally {
      // A newer stroke may already have replaced this one; only the stroke
      // that was actually baked stops being painted.
      if (mounted && identical(_bakingStroke, stroke)) {
        setState(() => _bakingStroke = null);
      }
    }
  }

  void _commitDraggedTransform() {
    // Where the gesture began, not where its last sub-gesture began — see
    // [_gestureOriginTransform].
    final origin = _gestureOriginTransform;
    if (origin == null) return;
    final subject = _pendingSubjectTransform;
    final text = _pendingTextTransform;
    final extra = _pendingExtraTransform;
    if (subject != null && !_sameTransform(subject, origin)) {
      widget.controller.setSubjectTransform(subject);
    }
    if (text != null && !_sameTransform(text, origin)) {
      final layer = _textLayerById(_draggedTextLayerId);
      if (layer != null) {
        widget.controller.updateTextLayer(layer.copyWith(transform: text));
      }
    }
    if (extra != null && !_sameTransform(extra, origin)) {
      final view = _extraById(_draggedExtraId);
      if (view != null) {
        widget.controller.updateImageSubject(
          view.subject.copyWith(transform: extra),
        );
      }
    }
    setState(() {
      _pendingSubjectTransform = null;
      _pendingTextTransform = null;
      _draggedTextLayerId = null;
      _pendingExtraTransform = null;
      _draggedExtraId = null;
      _startTransform = null;
      _gestureOriginTransform = null;
    });
  }

  void _handleTextTap(Offset localPoint, Size viewport) {
    final point = _toCanvas(localPoint, viewport);
    final layers = widget.session.project.textLayers;
    for (var index = layers.length - 1; index >= 0; index--) {
      final layer = layers[index];
      if (_textLayerBox(layer, layer.transform).contains(point)) {
        widget.controller.selectTextLayer(layer.id);
        return;
      }
    }
    widget.controller.selectTextLayer(null);
  }

  String? _extraIdAt(Offset localPoint, Size viewport) {
    final point = _toCanvas(localPoint, viewport);
    final extras = widget.session.extraSubjects;
    for (var index = extras.length - 1; index >= 0; index--) {
      final extra = extras[index];
      if (_extraContains(extra, point)) return extra.subject.id;
    }
    return null;
  }

  ImageSubjectView? _selectedExtra() =>
      _extraById(widget.session.selectedImageSubjectId);

  ImageSubjectView? _extraById(String? id) {
    if (id == null) return null;
    for (final extra in widget.session.extraSubjects) {
      if (extra.subject.id == id) return extra;
    }
    return null;
  }

  bool _extraContains(ImageSubjectView extra, Offset canvasPoint) {
    final geometry = SubjectGeometry(
      sourceWidth: extra.sourceImage.width,
      sourceHeight: extra.sourceImage.height,
      cropRect: extra.subject.cropRect,
      transform: extra.subject.transform,
    );
    return geometry.isInvertible &&
        geometry.sourceRect.contains(geometry.canvasToSource(canvasPoint));
  }

  void _handleHover(Offset localPoint, Size viewport) {
    if (widget.session.tool != EditorTool.cutout) {
      _handleHoverExit();
      return;
    }
    setState(() => _brushCursor = _toCanvas(localPoint, viewport));
  }

  void _handleHoverExit() {
    if (_brushCursor == null || _liveStroke != null) return;
    setState(() => _brushCursor = null);
  }

  TextLayer? _selectedTextLayer() =>
      _textLayerById(widget.session.selectedTextLayerId);

  TextLayer? _textLayerById(String? id) {
    if (id == null) return null;
    for (final layer in widget.session.project.textLayers) {
      if (layer.id == id) return layer;
    }
    return null;
  }

  // --- Outline silhouette cache ------------------------------------------

  /// Rebuilds the cached silhouette only when what it is made of changed.
  /// The pending (in-gesture) subject transform is deliberately ignored: a
  /// pinch would otherwise dilate on every pointer event. The stale raster is
  /// drawn through the live transform meanwhile and re-cut once the gesture
  /// commits.
  void _syncOutline() {
    final session = widget.session;
    final outline = session.project.outline;
    final mask = session.maskImage;
    if (!outline.enabled || mask == null) {
      _dropOutline();
      return;
    }
    final geometry = SubjectGeometry.of(session.project, session.sourceImage);
    if (!geometry.isInvertible) {
      _dropOutline();
      return;
    }
    if (mask.width != session.sourceImage.width ||
        mask.height != session.sourceImage.height) {
      _dropOutline();
      return;
    }

    final key = _OutlineKey(
      mask: mask,
      colorArgb: outline.colorArgb,
      sourceRadius: geometry.canvasLengthToSource(outline.width),
    );
    final current = _outlineKey;
    if (current != null && current.matches(key)) return;
    _outlineKey = key;
    unawaited(_rebuildOutline(key, mask.width, mask.height));
  }

  /// Only ever called from initState/didUpdateWidget, so a plain assignment is
  /// enough — the build that follows repaints without the silhouette.
  void _dropOutline() {
    _outlineKey = null;
    _outlineToken++;
    _outlineImage?.dispose();
    _outlineImage = null;
  }

  Future<void> _rebuildOutline(_OutlineKey key, int width, int height) async {
    final token = ++_outlineToken;
    ui.Image? silhouette;
    try {
      final mask = await _readMaskBytes(key.mask, width, height);
      if (!mounted || token != _outlineToken) return;

      editorCanvasOutlineRebuilds++;
      final dilated = dilateMask(mask, width, height, radius: key.sourceRadius);
      silhouette = await _imageFromStraightRgba(
        _outlineSilhouetteRgba(dilated, mask, key.colorArgb),
        width,
        height,
      );
      if (!mounted || token != _outlineToken) {
        silhouette.dispose();
        return;
      }
      setState(() {
        _outlineImage?.dispose();
        _outlineImage = silhouette;
      });
    } catch (_) {
      // The mask image can be disposed underneath us when the session moves
      // on; that just means this silhouette is already obsolete.
      silhouette?.dispose();
    }
  }

  /// The live mask as [mask_ops] bytes. The controller publishes it as an
  /// image whose alpha channel carries the mask, which is exactly what
  /// [maskFromDecodedRgba] reads.
  Future<Uint8List> _readMaskBytes(ui.Image mask, int width, int height) async {
    final byteData = await mask.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (byteData == null) {
      throw StateError('The live cutout mask could not be read back');
    }
    return maskFromDecodedRgba(
      byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      ),
      width,
      height,
    );
  }

  /// The outline raster: [dilated] minus the kept pixels, filled with
  /// [colorArgb] — the same silhouette the export renderer builds.
  Uint8List _outlineSilhouetteRgba(
    Uint8List dilated,
    Uint8List mask,
    int colorArgb, {
    int threshold = 128,
  }) {
    final rgba = Uint8List(mask.length * 4);
    final alpha = (colorArgb >> 24) & 0xFF;
    final red = (colorArgb >> 16) & 0xFF;
    final green = (colorArgb >> 8) & 0xFF;
    final blue = colorArgb & 0xFF;
    for (var i = 0; i < mask.length; i++) {
      if (dilated[i] != 255 || mask[i] >= threshold) continue;
      final base = i * 4;
      rgba[base] = red;
      rgba[base + 1] = green;
      rgba[base + 2] = blue;
      rgba[base + 3] = alpha;
    }
    return rgba;
  }

  /// Uploads [straightRgba], taking ownership of the buffer (it is
  /// premultiplied in place). [ui.PixelFormat.rgba8888] is premultiplied, so
  /// straight bytes have to be scaled by alpha first — the same
  /// alpha-convention fix round 2 landed in the export renderer, and the
  /// reason a translucent outline color does not fringe here.
  Future<ui.Image> _imageFromStraightRgba(
    Uint8List straightRgba,
    int width,
    int height,
  ) async {
    for (var i = 0; i < straightRgba.length; i += 4) {
      final alpha = straightRgba[i + 3];
      if (alpha == 255 || alpha == 0) continue;
      straightRgba[i] = straightRgba[i] * alpha ~/ 255;
      straightRgba[i + 1] = straightRgba[i + 1] * alpha ~/ 255;
      straightRgba[i + 2] = straightRgba[i + 2] * alpha ~/ 255;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(straightRgba);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    ui.Codec? codec;
    try {
      codec = await descriptor.instantiateCodec();
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
  }
}

bool _sameTransform(LayerTransform a, LayerTransform b) =>
    a.offset == b.offset &&
    a.scale == b.scale &&
    a.rotationRad == b.rotationRad &&
    a.flipH == b.flipH &&
    a.flipV == b.flipV;

// --- Text layers ---------------------------------------------------------

/// Builds the layer's [TextPainter] the way the export renderer does
/// (editor_export_service.dart `_drawTextLayer`), so the canvas and the
/// exported sticker lay text out identically. Callers dispose it.
TextPainter _buildTextLayerPainter(
  TextLayer layer, {
  Paint? foreground,
  Color? color,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: layer.text,
      style: TextStyle(
        fontFamily: _resolveFontFamily(layer.fontFamily),
        fontSize: layer.fontSize,
        color: color,
        foreground: foreground,
      ),
    ),
    textDirection: TextDirection.ltr,
  );
  painter.layout();
  return painter;
}

/// Resolves [fontFamily] (one of [EditorFonts.families]) to the loaded
/// google_fonts family, falling back to the platform default when it cannot
/// be resolved — offline test hosts in particular. Same fallback as the
/// export renderer, so a preview never uses a face the export would not.
String? _resolveFontFamily(String fontFamily) {
  try {
    return GoogleFonts.getFont(fontFamily).fontFamily;
  } catch (_) {
    return null;
  }
}

/// A text layer's on-canvas box: the glyph bounds plus [_selectionPadding],
/// placed by [transform]. Both the selection rectangle and tap hit-testing
/// come from here, so they agree by construction.
class _TextLayerBox {
  _TextLayerBox(Size textSize, this.transform)
    : halfWidth = textSize.width / 2 + _selectionPadding,
      halfHeight = textSize.height / 2 + _selectionPadding;

  final double halfWidth;
  final double halfHeight;
  final LayerTransform transform;

  /// The box's corners in 512-space, in perimeter order.
  List<Offset> get corners => [
    _place(-halfWidth, -halfHeight),
    _place(halfWidth, -halfHeight),
    _place(halfWidth, halfHeight),
    _place(-halfWidth, halfHeight),
  ];

  /// Forward chain, matching the painter: scale (flips as negative axis
  /// scale) -> rotate -> translate by the layer's offset.
  Offset _place(double localX, double localY) {
    final x = localX * transform.scale * (transform.flipH ? -1.0 : 1.0);
    final y = localY * transform.scale * (transform.flipV ? -1.0 : 1.0);
    final cosine = math.cos(transform.rotationRad);
    final sine = math.sin(transform.rotationRad);
    return Offset(x * cosine - y * sine, x * sine + y * cosine) +
        transform.offset;
  }

  /// True when [canvasPoint] (512-space) is inside the box — the exact
  /// inverse of [_place]. Flips mirror the box about its own centre, so they
  /// cannot change containment.
  bool contains(Offset canvasPoint) {
    if (transform.scale.abs() < 1e-9) return false;
    final relative = canvasPoint - transform.offset;
    final cosine = math.cos(-transform.rotationRad);
    final sine = math.sin(-transform.rotationRad);
    final x = (relative.dx * cosine - relative.dy * sine) / transform.scale;
    final y = (relative.dx * sine + relative.dy * cosine) / transform.scale;
    return x.abs() <= halfWidth && y.abs() <= halfHeight;
  }
}

_TextLayerBox _textLayerBox(TextLayer layer, LayerTransform transform) {
  final painter = _buildTextLayerPainter(layer, color: Color(layer.colorArgb));
  final box = _TextLayerBox(painter.size, transform);
  painter.dispose();
  return box;
}

// --- Crop overlay --------------------------------------------------------

/// The geometry the crop tool previews through: the RAW source, untransformed,
/// contain-fitted into the frame through [viewRect] — the crop the last commit
/// left. The overlay and its gestures both go through this, so the rect sits
/// exactly on the photo the user sees.
SubjectGeometry _cropViewGeometry(ui.Image source, Rect viewRect) =>
    SubjectGeometry(
      sourceWidth: source.width,
      sourceHeight: source.height,
      cropRect: CropRect(
        viewRect.left,
        viewRect.top,
        viewRect.width,
        viewRect.height,
      ),
      transform: const LayerTransform(),
    );

/// Source pixel -> 512-space through [geometry]. With an identity transform the
/// frozen chain collapses to a scale that takes [SubjectGeometry.sourceRect]
/// onto [SubjectGeometry.destRect]; [_cropCanvasToSourcePoint] is the frozen
/// inverse of the very same chain. The overlay is painted with one and
/// hit-tested with the other, so the two cannot drift apart.
Offset _cropSourceToCanvasPoint(Offset sourcePoint, SubjectGeometry geometry) {
  final dest = geometry.destRect;
  final source = geometry.sourceRect;
  return Offset(
    dest.left + (sourcePoint.dx - source.left) * geometry.baseScale,
    dest.top + (sourcePoint.dy - source.top) * geometry.baseScale,
  );
}

/// Inverse of [_cropSourceToCanvasPoint].
Offset _cropCanvasToSourcePoint(Offset canvasPoint, SubjectGeometry geometry) =>
    geometry.canvasToSource(canvasPoint);

Rect _cropSourceToCanvasRect(Rect sourceRect, SubjectGeometry geometry) =>
    Rect.fromPoints(
      _cropSourceToCanvasPoint(sourceRect.topLeft, geometry),
      _cropSourceToCanvasPoint(sourceRect.bottomRight, geometry),
    );

/// [crop] as a source-space rect; the whole [source] when there is no crop.
Rect _subjectCropRect(CropRect? crop, ui.Image source) {
  if (crop == null) {
    return Rect.fromLTWH(
      0,
      0,
      source.width.toDouble(),
      source.height.toDouble(),
    );
  }
  return Rect.fromLTWH(crop.left, crop.top, crop.width, crop.height);
}

/// The rect the overlay draws, in source pixels: the in-gesture preview when
/// there is one, else the selected subject's crop, else the whole source.
Rect _cropRectFor(CropRect? crop, ui.Image source, Rect? pending) =>
    pending ?? _subjectCropRect(crop, source);

/// [start] after a drag of [delta] source pixels on [handle], clamped: the
/// rect stays inside the source, every side stays at least [minCropSourcePx]
/// long (or the whole source side, when the source itself is smaller than
/// that), a move keeps its size and a resize keeps its anchor.
Rect _cropRectAfterDrag(
  Rect start,
  _CropHandle handle,
  Offset delta,
  Size source,
) {
  if (handle == _CropHandle.move) {
    return Rect.fromLTWH(
      (start.left + delta.dx).clamp(
        0.0,
        math.max(source.width - start.width, 0.0),
      ),
      (start.top + delta.dy).clamp(
        0.0,
        math.max(source.height - start.height, 0.0),
      ),
      start.width,
      start.height,
    );
  }

  final minWidth = math.min(minCropSourcePx, source.width);
  final minHeight = math.min(minCropSourcePx, source.height);
  var left = start.left;
  var top = start.top;
  var right = start.right;
  var bottom = start.bottom;
  if (handle.movesLeft) {
    left = _clampLowerCropEdge(start.left + delta.dx, right, minWidth);
  } else if (handle.movesRight) {
    right = _clampUpperCropEdge(
      start.right + delta.dx,
      left,
      source.width,
      minWidth,
    );
  }
  if (handle.movesTop) {
    top = _clampLowerCropEdge(start.top + delta.dy, bottom, minHeight);
  } else if (handle.movesBottom) {
    bottom = _clampUpperCropEdge(
      start.bottom + delta.dy,
      top,
      source.height,
      minHeight,
    );
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

/// A dragged left/top edge: inside the source and at least [minSide] before
/// its anchored opposite edge.
double _clampLowerCropEdge(double moving, double anchor, double minSide) =>
    moving.clamp(0.0, math.max(anchor - minSide, 0.0));

/// A dragged right/bottom edge: at most [limit] (the source side) and at least
/// [minSide] past its anchored opposite edge.
double _clampUpperCropEdge(
  double moving,
  double anchor,
  double limit,
  double minSide,
) => moving.clamp(math.min(anchor + minSide, limit), limit);

/// Which part of [screenRect] a finger at [localPoint] grabs, both in screen
/// pixels; null when the point is off the rect altogether. Corners win over
/// edges and edges over the interior, and within each group the nearest target
/// wins, so even a rect narrower than the touch slop stays unambiguous.
_CropHandle? _cropHandleFor(Offset localPoint, Rect screenRect) {
  final corner = _nearestCropTarget({
    _CropHandle.topLeft: (localPoint - screenRect.topLeft).distance,
    _CropHandle.topRight: (localPoint - screenRect.topRight).distance,
    _CropHandle.bottomRight: (localPoint - screenRect.bottomRight).distance,
    _CropHandle.bottomLeft: (localPoint - screenRect.bottomLeft).distance,
  });
  if (corner != null) return corner;

  final edge = _nearestCropTarget({
    _CropHandle.left: _distanceToSegment(
      localPoint,
      screenRect.topLeft,
      screenRect.bottomLeft,
    ),
    _CropHandle.top: _distanceToSegment(
      localPoint,
      screenRect.topLeft,
      screenRect.topRight,
    ),
    _CropHandle.right: _distanceToSegment(
      localPoint,
      screenRect.topRight,
      screenRect.bottomRight,
    ),
    _CropHandle.bottom: _distanceToSegment(
      localPoint,
      screenRect.bottomLeft,
      screenRect.bottomRight,
    ),
  });
  if (edge != null) return edge;

  return screenRect.contains(localPoint) ? _CropHandle.move : null;
}

/// The closest handle in [distances], or null when none of them is within
/// [_cropHandleTouchSlop].
_CropHandle? _nearestCropTarget(Map<_CropHandle, double> distances) {
  _CropHandle? nearest;
  var shortest = _cropHandleTouchSlop;
  for (final entry in distances.entries) {
    if (entry.value <= shortest) {
      nearest = entry.key;
      shortest = entry.value;
    }
  }
  return nearest;
}

/// Shortest distance from [point] to the segment [from]-[to].
double _distanceToSegment(Offset point, Offset from, Offset to) {
  final span = to - from;
  final spanLengthSquared = span.dx * span.dx + span.dy * span.dy;
  if (spanLengthSquared <= 0) return (point - from).distance;
  final relative = point - from;
  final along =
      ((relative.dx * span.dx + relative.dy * span.dy) / spanLengthSquared)
          .clamp(0.0, 1.0);
  return (relative - span * along).distance;
}

// --- Painting ------------------------------------------------------------

class _EditorCanvasPainter extends CustomPainter {
  _EditorCanvasPainter({
    required this.project,
    required this.sourceImage,
    required this.cropSourceImage,
    required this.editingCropRect,
    required this.maskImage,
    required this.outlineImage,
    required this.subjectTransform,
    required this.textOverrideId,
    required this.textOverrideTransform,
    required this.selectedTextLayerId,
    required this.extraSubjects,
    required this.extraOverrideId,
    required this.extraOverrideTransform,
    required this.selectedImageSubjectId,
    required this.tool,
    required this.brushRadius,
    required this.stroke,
    required this.brushCursor,
    required this.pendingCropRect,
    required this.cropViewRect,
    required this.zoom,
    required this.pan,
  });

  final EditorProject project;
  final ui.Image sourceImage;
  final ui.Image cropSourceImage;
  final CropRect? editingCropRect;
  final ui.Image? maskImage;
  final ui.Image? outlineImage;

  /// The subject transform to draw with: the in-gesture preview when there is
  /// one, otherwise the project's own.
  final LayerTransform subjectTransform;

  final String? textOverrideId;
  final LayerTransform? textOverrideTransform;
  final String? selectedTextLayerId;
  final List<ImageSubjectView> extraSubjects;
  final String? extraOverrideId;
  final LayerTransform? extraOverrideTransform;
  final String? selectedImageSubjectId;
  final EditorTool tool;
  final double brushRadius;
  final _StrokePreview? stroke;
  final Offset? brushCursor;

  /// The in-gesture crop rect in SOURCE pixels; null when no crop drag is
  /// under way (the overlay then follows the project).
  final Rect? pendingCropRect;

  /// The SOURCE rect the crop tool's view is contain-fitted to, frozen for the
  /// duration of a crop gesture. Only the crop tool reads it.
  final Rect cropViewRect;

  final double zoom;
  final Offset pan;

  @override
  void paint(Canvas canvas, Size size) {
    if (!size.isFinite || size.shortestSide <= 0) return;
    final frameScale = _viewportFit(size);
    final viewScale = _viewScale(size, zoom);
    final origin = _frameOrigin(size);
    final frameSide = SubjectGeometry.canvasSide * frameScale;
    final contentPan = _clampContentPan(zoom, pan);

    canvas.drawRect(Offset.zero & size, Paint()..color = editorCanvasColor);

    void applyFrame() {
      canvas.translate(origin.dx, origin.dy);
      canvas.scale(frameScale);
    }

    void applyContent() {
      canvas.translate(
        _canvasCenter.dx + contentPan.dx,
        _canvasCenter.dy + contentPan.dy,
      );
      canvas.scale(zoom);
      canvas.translate(-_canvasCenter.dx, -_canvasCenter.dy);
    }

    // Clip the frame in un-zoomed 512-space, THEN zoom the artwork. Clipping
    // after the content transform grew the clip with the photo (the frame
    // border stayed put, so zoomed pixels spilled around it).
    canvas.save();
    applyFrame();
    canvas.clipRect(_canvasFrame);
    applyContent();
    _paintCheckerboard(canvas);
    if (tool != EditorTool.crop) {
      _paintArtwork(canvas);
      _paintExtraSubjects(canvas, viewScale);
      _paintTextLayers(canvas, viewScale);
      _paintBrushCursor(canvas, viewScale);
    }
    canvas.restore();

    // The crop tool is the one tool that paints OUTSIDE the frame — that is
    // where the cropped-away context lives once the crop itself fills the
    // frame — so it gets its own pass, bounded by the canvas widget instead.
    if (tool == EditorTool.crop) {
      canvas.save();
      canvas.clipRect(Offset.zero & size);
      applyFrame();
      applyContent();
      _paintCropPreview(canvas, viewScale);
      canvas.restore();
    }

    // The frame outline goes on last, in screen space, so it stays a hairline
    // at every zoom level. Zoom must not move or grow this rect.
    canvas.drawRect(
      Rect.fromLTWH(
        origin.dx,
        origin.dy,
        frameSide,
        frameSide,
      ).deflate(_frameBorderWidth / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _frameBorderWidth
        ..color = _canvasColors.inkMuted,
    );
  }

  void _paintCheckerboard(Canvas canvas) {
    canvas.drawRect(_canvasFrame, Paint()..color = _canvasColors.checkerboardA);
    final paint = Paint()..color = _canvasColors.checkerboardB;
    final cells = (SubjectGeometry.canvasSide / _checkerboardCell).ceil();
    for (var row = 0; row < cells; row++) {
      for (var column = 0; column < cells; column++) {
        if ((row + column).isEven) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            column * _checkerboardCell,
            row * _checkerboardCell,
            _checkerboardCell,
            _checkerboardCell,
          ),
          paint,
        );
      }
    }
  }

  /// The crop tool's own view of the artwork: the RAW source, untransformed,
  /// contain-fitted through [cropViewRect] so the committed crop fills the
  /// frame, with everything the crop throws away still visible dimmed around
  /// it and the working rect overlaid. No mask stencil, no outline, no text
  /// layers and no brush cursor — the user is picking a subrect of the
  /// original photo, so the photo is all there is to see.
  void _paintCropPreview(Canvas canvas, double viewScale) {
    final geometry = _cropViewGeometry(cropSourceImage, cropViewRect);
    if (!geometry.isValid) return;

    final sourceBounds = Rect.fromLTWH(
      0,
      0,
      cropSourceImage.width.toDouble(),
      cropSourceImage.height.toDouble(),
    );
    // The whole photo, dimmed: the crop fills the frame, so this is what an
    // outward drag aims at. A layer opacity rather than a modulated image
    // paint, so the photo is dimmed exactly once whatever is underneath it.
    final contextRect = _cropSourceToCanvasRect(sourceBounds, geometry);
    canvas.saveLayer(contextRect, Paint()..color = _cropContextTint);
    canvas.drawImageRect(
      cropSourceImage,
      sourceBounds,
      contextRect,
      _imagePaint(),
    );
    canvas.restore();

    // The working rect at full opacity, over the dimmed copy of itself.
    final workingSourceRect = _cropRectFor(
      editingCropRect,
      cropSourceImage,
      pendingCropRect,
    );
    final rect = _cropSourceToCanvasRect(workingSourceRect, geometry);
    canvas.drawImageRect(
      cropSourceImage,
      workingSourceRect,
      rect,
      _imagePaint(),
    );

    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(contextRect),
        Path()..addRect(rect),
      ),
      Paint()..color = _cropScrimColor,
    );
    canvas.drawRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _cropBorderWidth / viewScale
        ..color = _canvasColors.accent,
    );
    final handlePaint = Paint()..color = _canvasColors.accent;
    final handleRadius = _cropHandleRadius / viewScale;
    for (final corner in [
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
    ]) {
      canvas.drawCircle(corner, handleRadius, handlePaint);
    }
  }

  /// Outline behind subject, both through the frozen subject render chain,
  /// with the live brush stroke previewed as a real cut (erase punches the
  /// group out; restore paints the un-masked source back in) rather than a
  /// coloured smear.
  void _paintArtwork(Canvas canvas) {
    final geometry = SubjectGeometry(
      sourceWidth: sourceImage.width,
      sourceHeight: sourceImage.height,
      cropRect: project.cropRect,
      transform: subjectTransform,
    );
    if (!geometry.isValid) return;

    final preview = stroke;
    final erasing = preview != null && preview.mode == BrushMode.erase;
    if (erasing) canvas.saveLayer(_canvasFrame, Paint());

    final outline = outlineImage;
    if (outline != null) {
      _drawThroughGeometry(canvas, outline, geometry);
    }
    _paintSubject(canvas, geometry);

    if (erasing) {
      canvas.drawPath(
        preview.toPath(),
        _strokePaint()
          ..blendMode = BlendMode.dstOut
          ..color = const Color(0xFF000000),
      );
      canvas.restore();
    }

    if (preview != null &&
        preview.mode == BrushMode.restore &&
        maskImage != null) {
      _paintRestorePreview(canvas, geometry, preview);
    }
  }

  void _paintSubject(Canvas canvas, SubjectGeometry geometry) {
    final mask = maskImage;
    if (mask == null) {
      _drawThroughGeometry(canvas, sourceImage, geometry);
      return;
    }
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    // The mask image carries the mask in its alpha channel; the source is
    // then stencilled into it.
    canvas.saveLayer(geometry.destRect, Paint());
    canvas.drawImageRect(
      mask,
      geometry.sourceRect,
      geometry.destRect,
      _imagePaint(),
    );
    canvas.drawImageRect(
      sourceImage,
      geometry.sourceRect,
      geometry.destRect,
      _imagePaint()..blendMode = BlendMode.srcIn,
    );
    canvas.restore();
    canvas.restore();
  }

  /// The un-masked source, stencilled to the stroke: what a restore stroke is
  /// about to bring back.
  void _paintRestorePreview(
    Canvas canvas,
    SubjectGeometry geometry,
    _StrokePreview preview,
  ) {
    canvas.saveLayer(_canvasFrame, Paint());
    canvas.drawPath(
      preview.toPath(),
      _strokePaint()..color = const Color(0xFFFFFFFF),
    );
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    canvas.drawImageRect(
      sourceImage,
      geometry.sourceRect,
      geometry.destRect,
      _imagePaint()..blendMode = BlendMode.srcIn,
    );
    canvas.restore();
    canvas.restore();
  }

  void _drawThroughGeometry(
    Canvas canvas,
    ui.Image image,
    SubjectGeometry geometry,
  ) {
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    canvas.drawImageRect(
      image,
      geometry.sourceRect,
      geometry.destRect,
      _imagePaint(),
    );
    canvas.restore();
  }

  /// Medium filtering: this is the interactive preview, redrawn on every
  /// pointer event. The export renderer stays on [FilterQuality.high].
  Paint _imagePaint() => Paint()..filterQuality = FilterQuality.medium;

  Paint _strokePaint() => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = brushRadius * 2
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void _paintTextLayers(Canvas canvas, double viewScale) {
    for (final layer in project.textLayers) {
      final transform = layer.id == textOverrideId
          ? (textOverrideTransform ?? layer.transform)
          : layer.transform;
      _paintTextLayer(canvas, layer, transform, viewScale);
    }
  }

  void _paintExtraSubjects(Canvas canvas, double viewScale) {
    for (final extra in extraSubjects) {
      final transform = extra.subject.id == extraOverrideId
          ? extraOverrideTransform ?? extra.subject.transform
          : extra.subject.transform;
      final geometry = SubjectGeometry(
        sourceWidth: extra.sourceImage.width,
        sourceHeight: extra.sourceImage.height,
        cropRect: extra.subject.cropRect,
        transform: transform,
      );
      if (!geometry.isValid) continue;
      _paintExtraSubject(canvas, extra, geometry);
      if (extra.subject.id == selectedImageSubjectId) {
        _paintExtraSelection(canvas, geometry, viewScale);
      }
    }
  }

  void _paintExtraSubject(
    Canvas canvas,
    ImageSubjectView extra,
    SubjectGeometry geometry,
  ) {
    final mask = extra.maskImage;
    if (mask == null) {
      _drawThroughGeometry(canvas, extra.sourceImage, geometry);
      return;
    }
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    canvas.saveLayer(geometry.destRect, Paint());
    canvas.drawImageRect(
      mask,
      geometry.sourceRect,
      geometry.destRect,
      _imagePaint(),
    );
    canvas.drawImageRect(
      extra.sourceImage,
      geometry.sourceRect,
      geometry.destRect,
      _imagePaint()..blendMode = BlendMode.srcIn,
    );
    canvas.restore();
    canvas.restore();
  }

  void _paintExtraSelection(
    Canvas canvas,
    SubjectGeometry geometry,
    double viewScale,
  ) {
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    canvas.drawRect(
      geometry.destRect.inflate(4),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 / viewScale
        ..color = _canvasColors.accent,
    );
    canvas.restore();
  }

  /// Mirrors editor_export_service.dart's `_drawTextLayer`: the offset IS the
  /// centre, rotate then scale about it, stroke pass under the fill pass.
  void _paintTextLayer(
    Canvas canvas,
    TextLayer layer,
    LayerTransform transform,
    double viewScale,
  ) {
    canvas.save();
    canvas.translate(transform.offset.dx, transform.offset.dy);
    canvas.rotate(transform.rotationRad);
    canvas.scale(
      transform.scale * (transform.flipH ? -1.0 : 1.0),
      transform.scale * (transform.flipV ? -1.0 : 1.0),
    );

    final strokeColor = layer.strokeColorArgb;
    if (strokeColor != null && layer.strokeWidth > 0) {
      final strokePainter = _buildTextLayerPainter(
        layer,
        foreground: Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer.strokeWidth
          ..color = Color(strokeColor),
      );
      strokePainter.paint(
        canvas,
        Offset(-strokePainter.width / 2, -strokePainter.height / 2),
      );
      strokePainter.dispose();
    }

    final fillPainter = _buildTextLayerPainter(
      layer,
      color: Color(layer.colorArgb),
    );
    fillPainter.paint(
      canvas,
      Offset(-fillPainter.width / 2, -fillPainter.height / 2),
    );
    final textSize = fillPainter.size;
    fillPainter.dispose();
    canvas.restore();

    if (layer.id == selectedTextLayerId) {
      _paintSelectionBox(canvas, _TextLayerBox(textSize, transform), viewScale);
    }
  }

  void _paintSelectionBox(Canvas canvas, _TextLayerBox box, double viewScale) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _selectionStrokeWidth / viewScale
      ..color = _canvasColors.accent;
    final dash = _selectionDashLength / viewScale;
    final gap = _selectionDashGap / viewScale;
    final corners = box.corners;
    for (var i = 0; i < corners.length; i++) {
      _drawDashedLine(
        canvas,
        corners[i],
        corners[(i + 1) % corners.length],
        dash,
        gap,
        paint,
      );
    }
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset from,
    Offset to,
    double dash,
    double gap,
    Paint paint,
  ) {
    final length = (to - from).distance;
    if (length <= 0 || dash <= 0 || gap <= 0) return;
    final direction = (to - from) / length;
    for (var travelled = 0.0; travelled < length; travelled += dash + gap) {
      canvas.drawLine(
        from + direction * travelled,
        from + direction * math.min(travelled + dash, length),
        paint,
      );
    }
  }

  void _paintBrushCursor(Canvas canvas, double viewScale) {
    final cursor = brushCursor;
    if (tool != EditorTool.cutout || cursor == null) return;
    canvas.drawCircle(
      cursor,
      brushRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _brushCursorStrokeWidth / viewScale
        ..color = _canvasColors.ink,
    );
  }

  @override
  bool shouldRepaint(covariant _EditorCanvasPainter oldDelegate) {
    return !identical(project, oldDelegate.project) ||
        !identical(sourceImage, oldDelegate.sourceImage) ||
        !identical(cropSourceImage, oldDelegate.cropSourceImage) ||
        editingCropRect != oldDelegate.editingCropRect ||
        !identical(maskImage, oldDelegate.maskImage) ||
        !identical(outlineImage, oldDelegate.outlineImage) ||
        !identical(stroke, oldDelegate.stroke) ||
        !_sameTransform(subjectTransform, oldDelegate.subjectTransform) ||
        textOverrideId != oldDelegate.textOverrideId ||
        _textOverrideChanged(oldDelegate) ||
        selectedTextLayerId != oldDelegate.selectedTextLayerId ||
        !identical(extraSubjects, oldDelegate.extraSubjects) ||
        extraOverrideId != oldDelegate.extraOverrideId ||
        _extraOverrideChanged(oldDelegate) ||
        selectedImageSubjectId != oldDelegate.selectedImageSubjectId ||
        tool != oldDelegate.tool ||
        brushRadius != oldDelegate.brushRadius ||
        brushCursor != oldDelegate.brushCursor ||
        pendingCropRect != oldDelegate.pendingCropRect ||
        cropViewRect != oldDelegate.cropViewRect ||
        zoom != oldDelegate.zoom ||
        pan != oldDelegate.pan;
  }

  bool _textOverrideChanged(_EditorCanvasPainter oldDelegate) {
    final mine = textOverrideTransform;
    final theirs = oldDelegate.textOverrideTransform;
    if (mine == null || theirs == null) return mine != theirs;
    return !_sameTransform(mine, theirs);
  }

  bool _extraOverrideChanged(_EditorCanvasPainter oldDelegate) {
    final mine = extraOverrideTransform;
    final theirs = oldDelegate.extraOverrideTransform;
    if (mine == null || theirs == null) return mine != theirs;
    return !_sameTransform(mine, theirs);
  }
}
