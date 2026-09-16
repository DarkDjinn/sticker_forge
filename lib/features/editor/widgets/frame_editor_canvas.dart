/// Interactive canvas for one animated-editor frame.
///
/// Talks only through [animatedEditorControllerProvider] / the session.
/// Paints a checkerboard, the current frame stencilled through its mask,
/// extras, then [AnimatedEditorSession.textLayers], then per-frame draw
/// strokes. Cutout and draw drags commit 512-space strokes; a second finger
/// cancels so two-finger gestures never paint. Transform pans/scales/rotates
/// the primary (when no extra is selected), the selected extra, or the
/// selected text layer. Crop drags a source-space rect on the primary or
/// the selected extra. Text / Transform taps hit-test session text boxes
/// in 512-space. Pointers are ignored while [AnimatedEditorSession.isPlaying].
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/tokens.dart';
import '../animated_editor_state.dart';
import '../draw_layer_paint.dart';
import '../editor_project.dart';
import '../editor_state.dart';
import '../mask_ops.dart';
import '../onion_skin.dart';
import '../segmentation_service.dart' show maskFromDecodedRgba;
import '../subject_adjust_filter.dart';
import '../text_layer_paint.dart';
import '../subject_geometry.dart';

/// Transparency checkerboard cell, in 512-space.
const double _checkerboardCell = 16.0;

const double _minStrokeSampleDistance = 1.0;

const double _minSubjectScale = 0.1;
const double _maxSubjectScale = 10.0;

/// Cardinal snap window for extra pinch-rotate.
const double _rotateSnapRad = 4 * math.pi / 180;

/// Accent axis drawn through the extra centre while rotation is snapped.
const double _rotateSnapGuideLength = 80.0;

const double _selectionStrokeWidth = 1.5;

/// Matches the still-canvas text hit box ([_selectionPadding] there).
const double _textSelectionPadding = 6.0;

const Rect _canvasFrame = Rect.fromLTWH(
  0,
  0,
  SubjectGeometry.canvasSide,
  SubjectGeometry.canvasSide,
);

const AppColors _canvasColors = AppColors.dark;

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
/// finger has to land to grab it rather than move the whole rect.
const double _cropHandleTouchSlop = 24.0;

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

class FrameEditorCanvas extends ConsumerWidget {
  const FrameEditorCanvas({super.key, required this.args});

  final AnimatedEditorArgs args;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = animatedEditorControllerProvider(args);
    final session = ref.watch(provider).value;
    if (session == null) {
      return ColoredBox(color: editorCanvasColor);
    }
    return _FrameEditorCanvasSurface(
      session: session,
      controller: ref.read(provider.notifier),
    );
  }
}

class _FrameEditorCanvasSurface extends StatefulWidget {
  const _FrameEditorCanvasSurface({
    required this.session,
    required this.controller,
  });

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  State<_FrameEditorCanvasSurface> createState() =>
      _FrameEditorCanvasSurfaceState();
}

class _FrameEditorCanvasSurfaceState extends State<_FrameEditorCanvasSurface> {
  int _activePointers = 0;
  List<double>? _liveStroke;
  DrawStroke? _liveDrawStroke;
  Size _viewport = Size.zero;

  Offset? _imageTapCandidate;
  String? _draggedExtraId;
  LayerTransform? _pendingExtraTransform;
  LayerTransform? _pendingPrimaryTransform;
  String? _draggedTextLayerId;
  LayerTransform? _pendingTextTransform;
  LayerTransform? _startTransform;
  LayerTransform? _gestureOriginTransform;
  Offset _startFocal = Offset.zero;
  Offset _startFocalCanvas = Offset.zero;

  /// The crop rect being dragged, in SOURCE pixel space, and what the finger
  /// grabbed. [_gestureOriginCropRect] is the commit baseline and is never
  /// rebased; [_startCropRect] is this sub-gesture's baseline.
  Rect? _pendingCrop;
  Rect? _startCropRect;
  Rect? _gestureOriginCropRect;
  _CropHandle? _cropHandle;

  /// True while the live extra rotation is inside a cardinal snap, so haptic
  /// fires once on enter and the axis guide stays up until we leave.
  bool _rotateSnapLatched = false;
  bool _showRotateSnapGuide = false;

  _OutlineKey? _outlineKey;
  ui.Image? _outlineImage;
  int _outlineToken = 0;

  final Map<String, _OutlineKey> _extraOutlineKeys = {};
  final Map<String, ui.Image> _extraOutlineImages = {};
  final Map<String, int> _extraOutlineTokens = {};

  @override
  void initState() {
    super.initState();
    _syncOutline();
    _syncExtraOutlines();
  }

  @override
  void didUpdateWidget(_FrameEditorCanvasSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.session, oldWidget.session)) {
      _syncOutline();
      _syncExtraOutlines();
    }
  }

  @override
  void dispose() {
    _outlineImage?.dispose();
    _outlineImage = null;
    _disposeExtraOutlines();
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
        return IgnorePointer(
          ignoring: widget.session.isPlaying,
          child: Listener(
            onPointerDown: _handlePointerDown,
            onPointerMove: _handlePointerMove,
            onPointerUp: _handlePointerRelease,
            onPointerCancel: _handlePointerRelease,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: _handleScaleStart,
              onScaleUpdate: _handleScaleUpdate,
              child: CustomPaint(
                size: viewport,
                painter: _FrameEditorPainter(
                  frameImage: widget.session.frameImage,
                  maskImage: widget.session.maskImage,
                  outlineImage: _outlineImage,
                  adjust: widget.session.editingAdjust,
                  brushRadius: widget.session.brushRadius,
                  brushMode: widget.session.brushMode,
                  liveStroke: _liveStroke,
                  extraSubjects: widget.session.extraSubjects,
                  extraOutlineImages: Map<String, ui.Image>.of(
                    _extraOutlineImages,
                  ),
                  extraOverrideId: _draggedExtraId,
                  extraOverrideTransform: _pendingExtraTransform,
                  selectedImageSubjectId: widget.session.selectedImageSubjectId,
                  textLayers: widget.session.textLayers,
                  selectedTextLayerId: widget.session.selectedTextLayerId,
                  textOverrideId: _draggedTextLayerId,
                  textOverrideTransform: _pendingTextTransform,
                  tool: widget.session.tool,
                  drawStrokes: widget.session.drawStrokes,
                  liveDrawStroke: _liveDrawStroke,
                  showRotateSnapGuide: _showRotateSnapGuide,
                  onionPreviousImage: widget.session.onionSkinEnabled
                      ? widget.session.onionPreviousImage
                      : null,
                  onionNextImage: widget.session.onionSkinEnabled
                      ? widget.session.onionNextImage
                      : null,
                  primaryCropRect: _livePrimaryCropRect(),
                  primaryTransform:
                      _pendingPrimaryTransform ??
                      widget.session.project.subjectTransform,
                  cropSourceImage: _cropSourceImage(),
                  editingCropRect: widget.session.editingCropRect,
                  pendingCropRect: _pendingCrop,
                  cropViewRect: _cropViewRect(),
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
      },
    );
  }

  Offset _toCanvas(Offset localPoint) {
    final fit = _viewport.shortestSide / SubjectGeometry.canvasSide;
    final origin = Offset(
      (_viewport.width - SubjectGeometry.canvasSide * fit) / 2,
      (_viewport.height - SubjectGeometry.canvasSide * fit) / 2,
    );
    return (localPoint - origin) / fit;
  }

  double _viewScale() => _viewport.shortestSide / SubjectGeometry.canvasSide;

  Offset _toScreen(Offset canvasPoint) {
    final fit = _viewScale();
    final origin = Offset(
      (_viewport.width - SubjectGeometry.canvasSide * fit) / 2,
      (_viewport.height - SubjectGeometry.canvasSide * fit) / 2,
    );
    return origin + canvasPoint * fit;
  }

  /// Live primary crop: in-gesture preview when the primary is the crop
  /// target, otherwise the committed project crop.
  CropRect? _livePrimaryCropRect() {
    final pending = _pendingCrop;
    if (pending != null && widget.session.selectedImageSubjectId == null) {
      return CropRect(pending.left, pending.top, pending.width, pending.height);
    }
    return widget.session.project.cropRect;
  }

  SubjectGeometry _primaryGeometry({required bool live}) {
    final session = widget.session;
    return SubjectGeometry(
      sourceWidth: session.frameImage.width,
      sourceHeight: session.frameImage.height,
      cropRect: live ? _livePrimaryCropRect() : session.project.cropRect,
      transform: live
          ? (_pendingPrimaryTransform ?? session.project.subjectTransform)
          : session.project.subjectTransform,
    );
  }

  ui.Image _cropSourceImage() {
    final extra = _selectedExtra();
    return extra?.sourceImage ?? widget.session.frameImage;
  }

  Rect _sessionCropRect() =>
      _subjectCropRect(widget.session.editingCropRect, _cropSourceImage());

  Rect _workingCropRect() => _pendingCrop ?? _sessionCropRect();

  Rect _cropViewRect() => _gestureOriginCropRect ?? _sessionCropRect();

  ImageSubjectView? _selectedExtra() =>
      _extraById(widget.session.selectedImageSubjectId);

  ImageSubjectView? _extraById(String? id) {
    if (id == null) return null;
    for (final extra in widget.session.extraSubjects) {
      if (extra.subject.id == id) return extra;
    }
    return null;
  }

  String? _extraIdAt(Offset localPoint) {
    final point = _toCanvas(localPoint);
    final extras = widget.session.extraSubjects;
    for (var index = extras.length - 1; index >= 0; index--) {
      final extra = extras[index];
      if (_extraContains(extra, point)) return extra.subject.id;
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

  TextLayer? _selectedTextLayer() =>
      _textLayerById(widget.session.selectedTextLayerId);

  TextLayer? _textLayerById(String? id) {
    if (id == null) return null;
    for (final layer in widget.session.textLayers) {
      if (layer.id == id) return layer;
    }
    return null;
  }

  String? _textLayerIdAt(Offset localPoint) {
    final point = _toCanvas(localPoint);
    final layers = widget.session.textLayers;
    for (var index = layers.length - 1; index >= 0; index--) {
      final layer = layers[index];
      final transform = layer.id == _draggedTextLayerId
          ? _pendingTextTransform ?? layer.transform
          : layer.transform;
      if (_textLayerBox(layer, transform).contains(point)) return layer.id;
    }
    return null;
  }

  bool _selectedTextContains(Offset localPoint) {
    final layer = _selectedTextLayer();
    if (layer == null) return false;
    final transform = layer.id == _draggedTextLayerId
        ? _pendingTextTransform ?? layer.transform
        : layer.transform;
    return _textLayerBox(layer, transform).contains(_toCanvas(localPoint));
  }

  /// First tap selects; a second tap on the already-selected layer begins
  /// edit. Text-tool misses clear the selection. Transform misses fall
  /// through so extras can still be selected.
  bool _handleTextTap(Offset localPoint) {
    final tool = widget.session.tool;
    if (tool != EditorTool.text && tool != EditorTool.transform) {
      return false;
    }
    final id = _textLayerIdAt(localPoint);
    if (id == null) {
      if (tool == EditorTool.text) {
        widget.controller.selectTextLayer(null);
        return true;
      }
      return false;
    }
    if (id == widget.session.selectedTextLayerId) {
      widget.controller.beginEditingTextLayer(id);
    } else {
      widget.controller.selectTextLayer(id);
    }
    return true;
  }

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers++;
    if (_activePointers > 1) {
      if (_liveStroke != null ||
          _liveDrawStroke != null ||
          _pendingCrop != null) {
        setState(() {
          _liveStroke = null;
          _liveDrawStroke = null;
        });
        _clearCropGesture();
      }
      _imageTapCandidate = null;
      return;
    }

    final tool = widget.session.tool;
    if (tool == EditorTool.transform ||
        tool == EditorTool.cutout ||
        tool == EditorTool.text ||
        tool == EditorTool.crop) {
      _imageTapCandidate = event.localPosition;
    } else {
      _imageTapCandidate = null;
    }
    if (tool == EditorTool.transform ||
        tool == EditorTool.text ||
        tool == EditorTool.crop) {
      return;
    }

    final point = _toCanvas(event.localPosition);
    if (tool == EditorTool.cutout) {
      if (widget.session.keepComponentArmed) {
        return;
      }
      setState(() => _liveStroke = [point.dx, point.dy]);
      return;
    }
    if (tool == EditorTool.draw) {
      setState(() {
        _liveDrawStroke = DrawStroke(
          id: Uuid().v4(),
          kind: widget.session.drawBrushKind,
          colorArgb: widget.session.drawColorArgb,
          width: widget.session.drawBrushWidth,
          points: [point.dx, point.dy],
        );
      });
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    final tap = _imageTapCandidate;
    if (tap != null && (event.localPosition - tap).distance > kTouchSlop) {
      _imageTapCandidate = null;
    }

    if (_activePointers != 1) return;
    final cutout = _liveStroke;
    if (cutout != null) {
      final point = _toCanvas(event.localPosition);
      final last = Offset(cutout[cutout.length - 2], cutout.last);
      if ((point - last).distance < _minStrokeSampleDistance) return;
      setState(() => _liveStroke = [...cutout, point.dx, point.dy]);
      return;
    }

    final draw = _liveDrawStroke;
    if (draw == null) return;
    final point = _toCanvas(event.localPosition);
    final last = Offset(draw.points[draw.points.length - 2], draw.points.last);
    if ((point - last).distance < _minStrokeSampleDistance) return;
    setState(() {
      _liveDrawStroke = draw.copyWith(
        points: [...draw.points, point.dx, point.dy],
      );
    });
  }

  void _handlePointerRelease(PointerEvent event) {
    if (_activePointers > 0) _activePointers--;
    if (_activePointers != 0) return;

    if (_startTransform == null) {
      final tap = _imageTapCandidate;
      _imageTapCandidate = null;
      if (tap != null &&
          widget.session.tool == EditorTool.cutout &&
          widget.session.keepComponentArmed) {
        unawaited(_keepComponentAt(tap));
        return;
      }
      if (tap != null && _handleTextTap(tap)) {
        return;
      }
      if (tap != null &&
          (widget.session.tool == EditorTool.transform ||
              widget.session.tool == EditorTool.cutout ||
              widget.session.tool == EditorTool.crop)) {
        final nextId = _extraIdAt(tap);
        if (nextId != widget.session.selectedImageSubjectId) {
          if (widget.session.tool == EditorTool.transform) {
            _discardPendingExtraTransform();
          }
          _clearCropGesture();
          if (_liveStroke != null) {
            setState(() => _liveStroke = null);
          }
          widget.controller.selectImageSubject(nextId);
          return;
        }
      }
    } else {
      final tap = _imageTapCandidate;
      _imageTapCandidate = null;
      final pendingText = _pendingTextTransform;
      final origin = _gestureOriginTransform;
      if (tap != null &&
          pendingText != null &&
          origin != null &&
          _sameTransform(pendingText, origin) &&
          _handleTextTap(tap)) {
        _discardPendingExtraTransform();
        return;
      }
      final pendingExtra = _pendingExtraTransform;
      if (widget.session.tool == EditorTool.transform &&
          tap != null &&
          _extraIdAt(tap) == null &&
          pendingExtra != null &&
          origin != null &&
          _sameTransform(pendingExtra, origin)) {
        _discardPendingExtraTransform();
        widget.controller.selectImageSubject(null);
        return;
      }
    }

    _commitCropRect();
    _commitPendingExtraTransform();

    final cutout = _liveStroke;
    final draw = _liveDrawStroke;
    setState(() {
      _liveStroke = null;
      _liveDrawStroke = null;
    });
    if (cutout != null) {
      if (cutout.length < 2 || cutout.length.isOdd) return;
      unawaited(_commitStroke(cutout));
      return;
    }
    if (draw == null || draw.points.length < 2 || draw.points.length.isOdd) {
      return;
    }
    widget.controller.addDrawStroke(draw);
  }

  void _handleScaleStart(ScaleStartDetails details) {
    final tool = widget.session.tool;
    if (tool == EditorTool.crop) {
      if (details.pointerCount != 1) {
        _clearCropGesture();
        return;
      }
      final hitId = _extraIdAt(details.localFocalPoint);
      if (hitId != null && hitId != widget.session.selectedImageSubjectId) {
        return;
      }
      _beginCropDrag(details);
      return;
    }
    if (tool == EditorTool.text) {
      if (widget.session.selectedTextLayerId == null) return;
      if (_draggedTextLayerId == null &&
          !_selectedTextContains(details.localFocalPoint)) {
        return;
      }
      _beginTextDrag(details);
      return;
    }
    if (tool != EditorTool.transform) return;
    final hitId = _extraIdAt(details.localFocalPoint);
    if (hitId != null && hitId != widget.session.selectedImageSubjectId) {
      return;
    }
    if (_selectedTextContains(details.localFocalPoint)) {
      _beginTextDrag(details);
      return;
    }
    if (widget.session.selectedImageSubjectId != null) {
      final extra = _extraById(_draggedExtraId) ?? _selectedExtra();
      if (extra == null) return;
      setState(() {
        _draggedExtraId = extra.subject.id;
        _startFocal = details.localFocalPoint;
        _startTransform = _pendingExtraTransform ?? extra.subject.transform;
        _gestureOriginTransform ??= extra.subject.transform;
        _pendingExtraTransform = _startTransform;
        _primeRotationSnap(_startTransform!.rotationRad, showGuide: false);
      });
      return;
    }
    if (widget.session.selectedTextLayerId != null) {
      _beginTextDrag(details);
      return;
    }
    if (_textLayerIdAt(details.localFocalPoint) != null) {
      return;
    }
    _beginPrimaryTransform(details);
  }

  void _beginPrimaryTransform(ScaleStartDetails details) {
    final session = widget.session;
    setState(() {
      _startFocal = details.localFocalPoint;
      _startTransform =
          _pendingPrimaryTransform ?? session.project.subjectTransform;
      _gestureOriginTransform ??= session.project.subjectTransform;
      _pendingPrimaryTransform = _startTransform;
      _primeRotationSnap(_startTransform!.rotationRad, showGuide: false);
    });
  }

  void _beginTextDrag(ScaleStartDetails details) {
    final layer = _textLayerById(_draggedTextLayerId) ?? _selectedTextLayer();
    if (layer == null) return;
    setState(() {
      _draggedTextLayerId = layer.id;
      _startFocal = details.localFocalPoint;
      _startTransform = _pendingTextTransform ?? layer.transform;
      _gestureOriginTransform ??= layer.transform;
      _pendingTextTransform = _startTransform;
      _primeRotationSnap(_startTransform!.rotationRad, showGuide: false);
    });
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    final tool = widget.session.tool;
    if (tool == EditorTool.crop) {
      final tap = _imageTapCandidate;
      if (tap != null &&
          (details.localFocalPoint - tap).distance > kTouchSlop) {
        _imageTapCandidate = null;
      }
      _updateCropRect(details.localFocalPoint);
      return;
    }
    if (tool != EditorTool.transform && tool != EditorTool.text) {
      return;
    }
    if (_startTransform == null) return;
    final tap = _imageTapCandidate;
    if (tap != null && (details.localFocalPoint - tap).distance > kTouchSlop) {
      _imageTapCandidate = null;
    }
    setState(() {
      final next = _draggedTransform(details);
      if (_draggedTextLayerId != null) {
        _pendingTextTransform = next;
      } else if (_draggedExtraId != null) {
        _pendingExtraTransform = next;
      } else {
        _pendingPrimaryTransform = next;
      }
    });
  }

  LayerTransform _draggedTransform(ScaleUpdateDetails details) {
    final start = _startTransform!;
    final delta = (details.localFocalPoint - _startFocal) / _viewScale();
    // A move-only (or scale-only) drag must not re-snap an existing angle.
    final rotationRad = details.rotation == 0
        ? start.rotationRad
        : _applyRotationSnap(start.rotationRad + details.rotation);
    return start.copyWith(
      offset: start.offset + delta,
      scale: (start.scale * details.scale).clamp(
        _minSubjectScale,
        _maxSubjectScale,
      ),
      rotationRad: rotationRad,
    );
  }

  void _commitPendingExtraTransform() {
    final origin = _gestureOriginTransform;
    final pendingExtra = _pendingExtraTransform;
    final extraId = _draggedExtraId;
    if (origin != null &&
        pendingExtra != null &&
        extraId != null &&
        !_sameTransform(pendingExtra, origin)) {
      widget.controller.setSubjectTransform(pendingExtra);
    }
    final pendingPrimary = _pendingPrimaryTransform;
    if (origin != null &&
        pendingPrimary != null &&
        extraId == null &&
        _draggedTextLayerId == null &&
        !_sameTransform(pendingPrimary, origin)) {
      widget.controller.setSubjectTransform(pendingPrimary);
    }
    final pendingText = _pendingTextTransform;
    final textId = _draggedTextLayerId;
    if (origin != null &&
        pendingText != null &&
        textId != null &&
        !_sameTransform(pendingText, origin)) {
      final layer = _textLayerById(textId);
      if (layer != null) {
        widget.controller.updateTextLayer(
          layer.copyWith(transform: pendingText),
        );
      }
    }
    _clearExtraGesture();
  }

  void _discardPendingExtraTransform() {
    _clearExtraGesture();
  }

  void _clearExtraGesture() {
    final hadGesture =
        _pendingExtraTransform != null ||
        _pendingPrimaryTransform != null ||
        _pendingTextTransform != null ||
        _startTransform != null ||
        _draggedExtraId != null ||
        _draggedTextLayerId != null;
    final hadSnap = _showRotateSnapGuide || _rotateSnapLatched;
    if (!hadGesture && !hadSnap) return;
    setState(() {
      _pendingExtraTransform = null;
      _pendingPrimaryTransform = null;
      _pendingTextTransform = null;
      _startTransform = null;
      _gestureOriginTransform = null;
      _draggedExtraId = null;
      _draggedTextLayerId = null;
      _clearRotationSnap();
    });
  }

  void _beginCropDrag(ScaleStartDetails details) {
    final handle = _cropHandleAt(details.localFocalPoint);
    if (handle == null) return;
    setState(() {
      _cropHandle = handle;
      _startFocal = details.localFocalPoint;
      _startFocalCanvas = _toCanvas(details.localFocalPoint);
      _startCropRect = _pendingCrop ?? _sessionCropRect();
      _gestureOriginCropRect ??= _sessionCropRect();
      _pendingCrop = _startCropRect;
    });
  }

  _CropHandle? _cropHandleAt(Offset localPoint) {
    final geometry = _cropViewGeometry(_cropSourceImage(), _cropViewRect());
    if (!geometry.isValid) return null;
    final canvasRect = _cropSourceToCanvasRect(_workingCropRect(), geometry);
    final screenRect = Rect.fromPoints(
      _toScreen(canvasRect.topLeft),
      _toScreen(canvasRect.bottomRight),
    );
    return _cropHandleFor(localPoint, screenRect);
  }

  void _updateCropRect(Offset localFocalPoint) {
    final handle = _cropHandle;
    final start = _startCropRect;
    if (handle == null || start == null) return;
    final source = _cropSourceImage();
    final geometry = _cropViewGeometry(source, _cropViewRect());
    if (!geometry.isValid) return;

    final from = _cropCanvasToSourcePoint(_startFocalCanvas, geometry);
    final to = _cropCanvasToSourcePoint(_toCanvas(localFocalPoint), geometry);
    final dragged = _cropRectAfterDrag(
      start,
      handle,
      to - from,
      Size(source.width.toDouble(), source.height.toDouble()),
    );
    if (dragged == _pendingCrop) return;
    setState(() => _pendingCrop = dragged);
  }

  void _commitCropRect() {
    final origin = _gestureOriginCropRect;
    if (origin == null) return;
    final pending = _pendingCrop;
    if (pending != null &&
        pending != origin &&
        pending.width > 0 &&
        pending.height > 0) {
      widget.controller.setCropRect(
        CropRect(pending.left, pending.top, pending.width, pending.height),
      );
    }
    _clearCropGesture();
  }

  void _clearCropGesture() {
    if (_pendingCrop == null &&
        _startCropRect == null &&
        _gestureOriginCropRect == null &&
        _cropHandle == null) {
      return;
    }
    setState(() {
      _pendingCrop = null;
      _startCropRect = null;
      _gestureOriginCropRect = null;
      _cropHandle = null;
    });
  }

  /// Snap [rawRad] to a cardinal and fire haptic once on entering the window.
  double _applyRotationSnap(double rawRad) {
    final snappedTo = _cardinalSnapRad(rawRad);
    final inSnap = snappedTo != null;
    if (inSnap && !_rotateSnapLatched) {
      HapticFeedback.selectionClick();
    }
    _rotateSnapLatched = inSnap;
    _showRotateSnapGuide = inSnap;
    return snappedTo ?? rawRad;
  }

  void _primeRotationSnap(double rotationRad, {required bool showGuide}) {
    final inSnap = _cardinalSnapRad(rotationRad) != null;
    _rotateSnapLatched = inSnap;
    _showRotateSnapGuide = showGuide && inSnap;
  }

  void _clearRotationSnap() {
    _rotateSnapLatched = false;
    _showRotateSnapGuide = false;
  }

  // --- Outline silhouette cache ------------------------------------------

  /// Rebuilds the cached silhouette only when what it is made of changed.
  /// The pending (in-gesture) transform is deliberately ignored: a pinch
  /// would otherwise dilate on every pointer event. The committed project
  /// crop and subject transform are used.
  void _syncOutline() {
    final session = widget.session;
    final outline = session.project.outline;
    final mask = session.maskImage;
    if (!outline.enabled || mask == null) {
      _dropOutline();
      return;
    }
    final geometry = _primaryGeometry(live: false);
    if (!geometry.isInvertible) {
      _dropOutline();
      return;
    }
    if (mask.width != session.frameImage.width ||
        mask.height != session.frameImage.height) {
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

  /// Per-extra silhouette cache. The in-gesture extra transform is ignored
  /// for the key — same reason as [_syncOutline]: a pinch must not re-dilate
  /// every pointer event. The stale raster is drawn through the live extra
  /// transform.
  void _syncExtraOutlines() {
    final keep = <String>{};
    for (final extra in widget.session.extraSubjects) {
      final id = extra.subject.id;
      final outline = extra.subject.outline;
      final mask = extra.maskImage;
      if (!outline.enabled || mask == null) continue;

      final geometry = SubjectGeometry(
        sourceWidth: extra.sourceImage.width,
        sourceHeight: extra.sourceImage.height,
        cropRect: extra.subject.cropRect,
        transform: extra.subject.transform,
      );
      if (!geometry.isInvertible) continue;
      if (mask.width != extra.sourceImage.width ||
          mask.height != extra.sourceImage.height) {
        continue;
      }

      keep.add(id);
      final key = _OutlineKey(
        mask: mask,
        colorArgb: outline.colorArgb,
        sourceRadius: geometry.canvasLengthToSource(outline.width),
      );
      final current = _extraOutlineKeys[id];
      if (current != null && current.matches(key)) continue;
      _extraOutlineKeys[id] = key;
      unawaited(_rebuildExtraOutline(id, key, mask.width, mask.height));
    }

    final stale = <String>{
      ..._extraOutlineKeys.keys,
      ..._extraOutlineImages.keys,
    }.difference(keep);
    for (final id in stale) {
      _dropExtraOutline(id);
    }
  }

  void _dropExtraOutline(String id) {
    _extraOutlineKeys.remove(id);
    _extraOutlineTokens[id] = (_extraOutlineTokens[id] ?? 0) + 1;
    _extraOutlineImages.remove(id)?.dispose();
  }

  void _disposeExtraOutlines() {
    for (final id in _extraOutlineImages.keys.toList()) {
      _dropExtraOutline(id);
    }
    _extraOutlineKeys.clear();
    _extraOutlineImages.clear();
    _extraOutlineTokens.clear();
  }

  Future<void> _rebuildExtraOutline(
    String id,
    _OutlineKey key,
    int width,
    int height,
  ) async {
    final token = (_extraOutlineTokens[id] ?? 0) + 1;
    _extraOutlineTokens[id] = token;
    ui.Image? silhouette;
    try {
      final mask = await _readMaskBytes(key.mask, width, height);
      if (!mounted || _extraOutlineTokens[id] != token) return;

      final dilated = dilateMask(mask, width, height, radius: key.sourceRadius);
      silhouette = await _imageFromStraightRgba(
        _outlineSilhouetteRgba(dilated, mask, key.colorArgb),
        width,
        height,
      );
      if (!mounted || _extraOutlineTokens[id] != token) {
        silhouette.dispose();
        return;
      }
      final image = silhouette;
      setState(() {
        _extraOutlineImages[id]?.dispose();
        _extraOutlineImages[id] = image;
      });
    } catch (_) {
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
  /// alpha-convention as the still canvas and export renderer.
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

  Future<void> _keepComponentAt(Offset tap) async {
    final canvas = _toCanvas(tap);
    final extra = _selectedExtra();
    final geometry = extra == null
        ? _primaryGeometry(live: true)
        : SubjectGeometry(
            sourceWidth: extra.sourceImage.width,
            sourceHeight: extra.sourceImage.height,
            cropRect: extra.subject.cropRect,
            transform: extra.subject.transform,
          );
    if (!geometry.isInvertible) return;
    final source = geometry.canvasToSource(canvas);
    try {
      await widget.controller.keepSelectedMaskComponent(
        source.dx.round(),
        source.dy.round(),
      );
    } catch (error, stackTrace) {
      if (mounted) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'sticker_forge frame editor',
            context: ErrorDescription('keeping a connected mask component'),
          ),
        );
      }
    }
  }

  Future<void> _commitStroke(List<double> points) async {
    try {
      await widget.controller.commitStroke(points);
    } catch (error, stackTrace) {
      if (mounted) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'sticker_forge frame editor',
            context: ErrorDescription('baking a brush stroke into the mask'),
          ),
        );
      }
    }
  }
}

bool _sameTransform(LayerTransform a, LayerTransform b) =>
    a.offset == b.offset &&
    a.scale == b.scale &&
    a.rotationRad == b.rotationRad &&
    a.flipH == b.flipH &&
    a.flipV == b.flipV;

/// Still-canvas text box in 512-space: glyph bounds plus padding, centred
/// on [LayerTransform.offset]. Hit-testing and the selection stroke share
/// this so they agree.
class _TextLayerBox {
  _TextLayerBox(Size textSize, this.transform)
    : halfWidth = textSize.width / 2 + _textSelectionPadding,
      halfHeight = textSize.height / 2 + _textSelectionPadding;

  final double halfWidth;
  final double halfHeight;
  final LayerTransform transform;

  List<Offset> get corners => [
    _place(-halfWidth, -halfHeight),
    _place(halfWidth, -halfHeight),
    _place(halfWidth, halfHeight),
    _place(-halfWidth, halfHeight),
  ];

  Offset _place(double localX, double localY) {
    final x = localX * transform.scale * (transform.flipH ? -1.0 : 1.0);
    final y = localY * transform.scale * (transform.flipV ? -1.0 : 1.0);
    final cosine = math.cos(transform.rotationRad);
    final sine = math.sin(transform.rotationRad);
    return Offset(x * cosine - y * sine, x * sine + y * cosine) +
        transform.offset;
  }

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
  return _TextLayerBox(textLayerBoxSize(layer), transform);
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

Offset _cropSourceToCanvasPoint(Offset sourcePoint, SubjectGeometry geometry) {
  final dest = geometry.destRect;
  final source = geometry.sourceRect;
  return Offset(
    dest.left + (sourcePoint.dx - source.left) * geometry.baseScale,
    dest.top + (sourcePoint.dy - source.top) * geometry.baseScale,
  );
}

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

double _clampLowerCropEdge(double moving, double anchor, double minSide) =>
    moving.clamp(0.0, math.max(anchor - minSide, 0.0));

double _clampUpperCropEdge(
  double moving,
  double anchor,
  double limit,
  double minSide,
) => moving.clamp(math.min(anchor + minSide, limit), limit);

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

/// Frame paint: checkerboard, onion ghosts, then the source stencilled through
/// [maskImage] via project crop + transform (plus live pending), then extras,
/// then session text layers, then draw strokes. Live cutout punches the
/// selected subject (primary when none is selected). Never puts
/// `colorFilter` and `srcIn` on the same [Paint].
class _FrameEditorPainter extends CustomPainter {
  _FrameEditorPainter({
    required this.frameImage,
    required this.maskImage,
    required this.outlineImage,
    required this.adjust,
    required this.brushRadius,
    required this.brushMode,
    required this.liveStroke,
    required this.extraSubjects,
    required this.extraOutlineImages,
    required this.extraOverrideId,
    required this.extraOverrideTransform,
    required this.selectedImageSubjectId,
    required this.textLayers,
    required this.selectedTextLayerId,
    required this.textOverrideId,
    required this.textOverrideTransform,
    required this.tool,
    required this.drawStrokes,
    required this.liveDrawStroke,
    required this.showRotateSnapGuide,
    required this.onionPreviousImage,
    required this.onionNextImage,
    required this.primaryCropRect,
    required this.primaryTransform,
    required this.cropSourceImage,
    required this.editingCropRect,
    required this.pendingCropRect,
    required this.cropViewRect,
  });

  final ui.Image frameImage;
  final ui.Image? maskImage;
  final ui.Image? outlineImage;
  final SubjectAdjust adjust;
  final double brushRadius;
  final BrushMode brushMode;
  final List<double>? liveStroke;
  final List<ImageSubjectView> extraSubjects;
  final Map<String, ui.Image> extraOutlineImages;
  final String? extraOverrideId;
  final LayerTransform? extraOverrideTransform;
  final String? selectedImageSubjectId;
  final List<TextLayer> textLayers;
  final String? selectedTextLayerId;
  final String? textOverrideId;
  final LayerTransform? textOverrideTransform;
  final EditorTool tool;
  final List<DrawStroke> drawStrokes;
  final DrawStroke? liveDrawStroke;
  final bool showRotateSnapGuide;
  final ui.Image? onionPreviousImage;
  final ui.Image? onionNextImage;
  final CropRect? primaryCropRect;
  final LayerTransform primaryTransform;
  final ui.Image cropSourceImage;
  final CropRect? editingCropRect;
  final Rect? pendingCropRect;
  final Rect cropViewRect;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = editorCanvasColor);

    final fit = size.shortestSide / SubjectGeometry.canvasSide;
    final origin = Offset(
      (size.width - SubjectGeometry.canvasSide * fit) / 2,
      (size.height - SubjectGeometry.canvasSide * fit) / 2,
    );

    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(fit);
    canvas.clipRect(_canvasFrame);

    _paintCheckerboard(canvas);
    _paintOnionGhost(canvas, onionPreviousImage);
    _paintOnionGhost(canvas, onionNextImage);
    _paintFrame(canvas);
    for (final extra in extraSubjects) {
      _paintExtraLayer(canvas, extra, fit);
    }
    paintDrawStrokes(canvas, drawStrokes, live: liveDrawStroke);
    for (final layer in textLayers) {
      _paintTextLayer(canvas, layer, fit);
    }
    if (tool == EditorTool.crop) {
      _paintCropPreview(canvas, fit);
    }

    canvas.restore();

    if (showRotateSnapGuide) {
      _paintSelectedExtraSnapGuide(canvas, origin, fit);
    }

    canvas.drawRect(
      Rect.fromLTWH(
        origin.dx,
        origin.dy,
        SubjectGeometry.canvasSide * fit,
        SubjectGeometry.canvasSide * fit,
      ).deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = _canvasColors.inkMuted,
    );
  }

  void _paintOnionGhost(Canvas canvas, ui.Image? image) {
    if (image == null) return;
    final geometry = SubjectGeometry(
      sourceWidth: image.width,
      sourceHeight: image.height,
      cropRect: null,
      transform: const LayerTransform(),
    );
    if (!geometry.isValid) return;
    canvas.drawImageRect(
      image,
      geometry.sourceRect,
      geometry.destRect,
      Paint()
        ..color = const Color.fromRGBO(255, 255, 255, kOnionSkinOpacity),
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

  void _paintFrame(Canvas canvas) {
    final geometry = SubjectGeometry(
      sourceWidth: frameImage.width,
      sourceHeight: frameImage.height,
      cropRect: primaryCropRect,
      transform: primaryTransform,
    );
    if (!geometry.isValid) return;

    // Live cutout on the primary only when no extra is selected; punching
    // here while an extra is selected is the hole-on-the-main-photo bug.
    final preview = tool == EditorTool.cutout && selectedImageSubjectId == null
        ? liveStroke
        : null;
    final erasing =
        preview != null && preview.length >= 2 && brushMode == BrushMode.erase;
    if (erasing) canvas.saveLayer(_canvasFrame, Paint());

    final outline = outlineImage;
    if (outline != null) {
      _drawThroughGeometry(canvas, outline, geometry);
    }

    final filter = colorFilterForAdjust(adjust);
    final mask = maskImage;
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    if (mask == null) {
      canvas.drawImageRect(
        frameImage,
        geometry.sourceRect,
        geometry.destRect,
        _imagePaint(colorFilter: filter),
      );
    } else {
      if (filter != null) {
        canvas.saveLayer(geometry.destRect, Paint()..colorFilter = filter);
      }
      canvas.saveLayer(geometry.destRect, Paint());
      canvas.drawImageRect(
        mask,
        geometry.sourceRect,
        geometry.destRect,
        _imagePaint(),
      );
      canvas.drawImageRect(
        frameImage,
        geometry.sourceRect,
        geometry.destRect,
        _imagePaint()..blendMode = BlendMode.srcIn,
      );
      canvas.restore();
      if (filter != null) canvas.restore();
    }
    canvas.restore();

    if (preview != null &&
        preview.length >= 2 &&
        brushMode == BrushMode.erase) {
      canvas.drawPath(
        _strokePath(preview),
        _strokePaint()
          ..blendMode = BlendMode.dstOut
          ..color = const Color(0xFF000000),
      );
      canvas.restore();
    }

    if (preview != null &&
        preview.length >= 2 &&
        brushMode == BrushMode.restore &&
        mask != null) {
      _paintRestorePreview(
        canvas,
        geometry,
        preview,
        restoreSource: frameImage,
        colorFilter: filter,
      );
    }
  }

  void _paintTextLayer(Canvas canvas, TextLayer layer, double viewScale) {
    final transform = layer.id == textOverrideId
        ? textOverrideTransform ?? layer.transform
        : layer.transform;
    paintTextLayer(canvas, layer, transform: transform);
    if (layer.id == selectedTextLayerId) {
      _paintTextSelection(canvas, layer, transform, viewScale);
    }
  }

  void _paintTextSelection(
    Canvas canvas,
    TextLayer layer,
    LayerTransform transform,
    double viewScale,
  ) {
    final box = _textLayerBox(layer, transform);
    final corners = box.corners;
    final path = Path()..moveTo(corners[0].dx, corners[0].dy);
    for (var i = 1; i < corners.length; i++) {
      path.lineTo(corners[i].dx, corners[i].dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _selectionStrokeWidth / viewScale
        ..color = _canvasColors.accent,
    );
  }

  void _paintExtraLayer(
    Canvas canvas,
    ImageSubjectView extra,
    double viewScale,
  ) {
    final transform = extra.subject.id == extraOverrideId
        ? extraOverrideTransform ?? extra.subject.transform
        : extra.subject.transform;
    final pending = pendingCropRect;
    final cropRect =
        extra.subject.id == selectedImageSubjectId && pending != null
        ? CropRect(pending.left, pending.top, pending.width, pending.height)
        : extra.subject.cropRect;
    final geometry = SubjectGeometry(
      sourceWidth: extra.sourceImage.width,
      sourceHeight: extra.sourceImage.height,
      cropRect: cropRect,
      transform: transform,
    );
    if (!geometry.isValid) return;
    _paintExtraSubject(canvas, extra, geometry);
    if (extra.subject.id == selectedImageSubjectId) {
      _paintExtraSelection(canvas, geometry, viewScale);
    }
  }

  void _paintExtraSubject(
    Canvas canvas,
    ImageSubjectView extra,
    SubjectGeometry geometry,
  ) {
    final preview = extra.subject.id == selectedImageSubjectId
        ? liveStroke
        : null;
    final erasing =
        preview != null && preview.length >= 2 && brushMode == BrushMode.erase;
    if (erasing) canvas.saveLayer(_canvasFrame, Paint());

    final filter = colorFilterForAdjust(extra.subject.adjust);
    final mask = extra.maskImage;
    final outline = extraOutlineImages[extra.subject.id];
    if (outline != null && mask != null) {
      _drawThroughGeometry(canvas, outline, geometry);
    }
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    if (mask == null) {
      canvas.drawImageRect(
        extra.sourceImage,
        geometry.sourceRect,
        geometry.destRect,
        _imagePaint(colorFilter: filter),
      );
    } else {
      if (filter != null) {
        canvas.saveLayer(geometry.destRect, Paint()..colorFilter = filter);
      }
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
      if (filter != null) canvas.restore();
    }
    canvas.restore();

    if (preview != null &&
        preview.length >= 2 &&
        brushMode == BrushMode.erase) {
      canvas.drawPath(
        _strokePath(preview),
        _strokePaint()
          ..blendMode = BlendMode.dstOut
          ..color = const Color(0xFF000000),
      );
      canvas.restore();
    }

    if (preview != null &&
        preview.length >= 2 &&
        brushMode == BrushMode.restore &&
        mask != null) {
      _paintRestorePreview(
        canvas,
        geometry,
        preview,
        restoreSource: extra.sourceImage,
        colorFilter: filter,
      );
    }
  }

  void _paintSelectedExtraSnapGuide(
    Canvas canvas,
    Offset origin,
    double viewScale,
  ) {
    final geometry = _snapGuideGeometry();
    if (geometry == null || !geometry.isValid) return;
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(viewScale);
    _paintRotateSnapAxis(canvas, geometry, viewScale);
    canvas.restore();
  }

  SubjectGeometry? _snapGuideGeometry() {
    ImageSubjectView? extra;
    for (final candidate in extraSubjects) {
      if (candidate.subject.id == selectedImageSubjectId) {
        extra = candidate;
        break;
      }
    }
    if (extra != null) {
      final transform = extra.subject.id == extraOverrideId
          ? extraOverrideTransform ?? extra.subject.transform
          : extra.subject.transform;
      return SubjectGeometry(
        sourceWidth: extra.sourceImage.width,
        sourceHeight: extra.sourceImage.height,
        cropRect: extra.subject.cropRect,
        transform: transform,
      );
    }
    if (selectedImageSubjectId != null) return null;
    return SubjectGeometry(
      sourceWidth: frameImage.width,
      sourceHeight: frameImage.height,
      cropRect: primaryCropRect,
      transform: primaryTransform,
    );
  }

  void _paintCropPreview(Canvas canvas, double viewScale) {
    final geometry = _cropViewGeometry(cropSourceImage, cropViewRect);
    if (!geometry.isValid) return;

    final sourceBounds = Rect.fromLTWH(
      0,
      0,
      cropSourceImage.width.toDouble(),
      cropSourceImage.height.toDouble(),
    );
    final contextRect = _cropSourceToCanvasRect(sourceBounds, geometry);
    canvas.saveLayer(contextRect, Paint()..color = _cropContextTint);
    canvas.drawImageRect(
      cropSourceImage,
      sourceBounds,
      contextRect,
      _imagePaint(),
    );
    canvas.restore();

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

  /// One accent line through the extra centre: horizontal at 0/±π,
  /// vertical at ±π/2.
  void _paintRotateSnapAxis(
    Canvas canvas,
    SubjectGeometry geometry,
    double viewScale,
  ) {
    final center = Offset(
      SubjectGeometry.canvasCentre + geometry.transform.offset.dx,
      SubjectGeometry.canvasCentre + geometry.transform.offset.dy,
    );
    final rotation = _normalizeRotationRad(geometry.transform.rotationRad);
    final vertical =
        (rotation - math.pi / 2).abs() <= 1e-9 ||
        (rotation + math.pi / 2).abs() <= 1e-9;
    const half = _rotateSnapGuideLength / 2;
    final from = vertical
        ? Offset(center.dx, center.dy - half)
        : Offset(center.dx - half, center.dy);
    final to = vertical
        ? Offset(center.dx, center.dy + half)
        : Offset(center.dx + half, center.dy);
    canvas.drawLine(
      from,
      to,
      Paint()
        ..color = _canvasColors.accent
        ..strokeWidth = _selectionStrokeWidth / viewScale
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawThroughGeometry(
    Canvas canvas,
    ui.Image image,
    SubjectGeometry geometry, {
    ColorFilter? colorFilter,
  }) {
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    canvas.drawImageRect(
      image,
      geometry.sourceRect,
      geometry.destRect,
      _imagePaint(colorFilter: colorFilter),
    );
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

  /// The un-masked source, stencilled to the stroke: what a restore stroke
  /// is about to bring back. Grade is a wrapping saveLayer — never
  /// `colorFilter` + `srcIn` on one [Paint].
  void _paintRestorePreview(
    Canvas canvas,
    SubjectGeometry geometry,
    List<double> stroke, {
    required ui.Image restoreSource,
    ColorFilter? colorFilter,
  }) {
    if (colorFilter != null) {
      canvas.saveLayer(_canvasFrame, Paint()..colorFilter = colorFilter);
    }
    canvas.saveLayer(_canvasFrame, Paint());
    canvas.drawPath(
      _strokePath(stroke),
      _strokePaint()..color = const Color(0xFFFFFFFF),
    );
    canvas.save();
    geometry.applyCanvasTransform(canvas);
    canvas.drawImageRect(
      restoreSource,
      geometry.sourceRect,
      geometry.destRect,
      _imagePaint()..blendMode = BlendMode.srcIn,
    );
    canvas.restore();
    canvas.restore();
    if (colorFilter != null) canvas.restore();
  }

  Path _strokePath(List<double> stroke) {
    final path = Path()..moveTo(stroke[0], stroke[1]);
    if (stroke.length == 2) {
      path.lineTo(stroke[0], stroke[1]);
    }
    for (var i = 2; i < stroke.length; i += 2) {
      path.lineTo(stroke[i], stroke[i + 1]);
    }
    return path;
  }

  Paint _strokePaint() => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = brushRadius * 2
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  Paint _imagePaint({ColorFilter? colorFilter}) => Paint()
    ..filterQuality = FilterQuality.medium
    ..colorFilter = colorFilter;

  @override
  bool shouldRepaint(covariant _FrameEditorPainter oldDelegate) {
    return !identical(frameImage, oldDelegate.frameImage) ||
        !identical(maskImage, oldDelegate.maskImage) ||
        !identical(outlineImage, oldDelegate.outlineImage) ||
        adjust != oldDelegate.adjust ||
        brushRadius != oldDelegate.brushRadius ||
        brushMode != oldDelegate.brushMode ||
        !listEquals(liveStroke, oldDelegate.liveStroke) ||
        !identical(extraSubjects, oldDelegate.extraSubjects) ||
        _extraOutlinesChanged(oldDelegate) ||
        extraOverrideId != oldDelegate.extraOverrideId ||
        !_sameOptionalTransform(
          extraOverrideTransform,
          oldDelegate.extraOverrideTransform,
        ) ||
        selectedImageSubjectId != oldDelegate.selectedImageSubjectId ||
        !identical(textLayers, oldDelegate.textLayers) ||
        selectedTextLayerId != oldDelegate.selectedTextLayerId ||
        textOverrideId != oldDelegate.textOverrideId ||
        !_sameOptionalTransform(
          textOverrideTransform,
          oldDelegate.textOverrideTransform,
        ) ||
        tool != oldDelegate.tool ||
        !identical(drawStrokes, oldDelegate.drawStrokes) ||
        !identical(liveDrawStroke, oldDelegate.liveDrawStroke) ||
        showRotateSnapGuide != oldDelegate.showRotateSnapGuide ||
        !identical(onionPreviousImage, oldDelegate.onionPreviousImage) ||
        !identical(onionNextImage, oldDelegate.onionNextImage) ||
        editingCropRect != oldDelegate.editingCropRect ||
        !_sameOptionalTransform(primaryTransform, oldDelegate.primaryTransform) ||
        primaryCropRect != oldDelegate.primaryCropRect ||
        !identical(cropSourceImage, oldDelegate.cropSourceImage) ||
        pendingCropRect != oldDelegate.pendingCropRect ||
        cropViewRect != oldDelegate.cropViewRect;
  }

  bool _sameOptionalTransform(LayerTransform? a, LayerTransform? b) {
    if (a == null || b == null) return a == b;
    return _sameTransform(a, b);
  }

  bool _extraOutlinesChanged(_FrameEditorPainter oldDelegate) {
    final mine = extraOutlineImages;
    final theirs = oldDelegate.extraOutlineImages;
    if (mine.length != theirs.length) return true;
    for (final entry in mine.entries) {
      if (!identical(entry.value, theirs[entry.key])) return true;
    }
    return false;
  }
}

/// Normalize to (-π, π].
double _normalizeRotationRad(double radians) {
  var x = (radians + math.pi) % (2 * math.pi);
  if (x <= 0) x += 2 * math.pi;
  return x - math.pi;
}

/// Cardinal snap target when [radians] is within [_rotateSnapRad] of 0,
/// ±π/2 or ±π; otherwise null.
double? _cardinalSnapRad(double radians) {
  final angle = _normalizeRotationRad(radians);
  const targets = <double>[0, math.pi / 2, -math.pi / 2, math.pi, -math.pi];
  for (final target in targets) {
    if ((angle - target).abs() <= _rotateSnapRad) return target;
  }
  return null;
}
