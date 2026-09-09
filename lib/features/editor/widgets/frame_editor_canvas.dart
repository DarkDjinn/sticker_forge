/// Interactive canvas for one animated-editor frame.
///
/// Talks only through [animatedEditorControllerProvider] / the session.
/// Paints a checkerboard, the current frame stencilled through its mask,
/// extras, then per-frame draw strokes. Cutout and draw drags commit
/// 512-space strokes; a second finger cancels so two-finger gestures never
/// paint. Transform pans/scales/rotates the selected extra only. Pointers
/// are ignored while [AnimatedEditorSession.isPlaying].
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/tokens.dart';
import '../animated_editor_state.dart';
import '../draw_layer_paint.dart';
import '../editor_project.dart';
import '../editor_state.dart';
import '../subject_adjust_filter.dart';
import '../subject_geometry.dart';

/// Transparency checkerboard cell, in 512-space.
const double _checkerboardCell = 16.0;

const double _minStrokeSampleDistance = 1.0;

const double _minSubjectScale = 0.1;
const double _maxSubjectScale = 10.0;

const Rect _canvasFrame = Rect.fromLTWH(
  0,
  0,
  SubjectGeometry.canvasSide,
  SubjectGeometry.canvasSide,
);

const AppColors _canvasColors = AppColors.dark;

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
  LayerTransform? _startTransform;
  LayerTransform? _gestureOriginTransform;
  Offset _startFocal = Offset.zero;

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
                  adjust: widget.session.editingAdjust,
                  brushRadius: widget.session.brushRadius,
                  liveStroke: _liveStroke,
                  extraSubjects: widget.session.extraSubjects,
                  extraOverrideId: _draggedExtraId,
                  extraOverrideTransform: _pendingExtraTransform,
                  selectedImageSubjectId: widget.session.selectedImageSubjectId,
                  tool: widget.session.tool,
                  drawStrokes: widget.session.project.frames.isEmpty
                      ? const []
                      : widget
                            .session
                            .project
                            .frames[widget.session.frameIndex]
                            .drawStrokes,
                  liveDrawStroke: _liveDrawStroke,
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

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers++;
    if (_activePointers > 1) {
      if (_liveStroke != null || _liveDrawStroke != null) {
        setState(() {
          _liveStroke = null;
          _liveDrawStroke = null;
        });
      }
      _imageTapCandidate = null;
      return;
    }

    final tool = widget.session.tool;
    if (tool == EditorTool.transform) {
      _imageTapCandidate = event.localPosition;
      return;
    }
    _imageTapCandidate = null;

    final point = _toCanvas(event.localPosition);
    if (tool == EditorTool.cutout) {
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

    final tap = _imageTapCandidate;
    _imageTapCandidate = null;
    if (tap != null && widget.session.tool == EditorTool.transform) {
      _discardPendingExtraTransform();
      widget.controller.selectImageSubject(_extraIdAt(tap));
      return;
    }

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
    if (widget.session.tool != EditorTool.transform) return;
    if (widget.session.selectedImageSubjectId == null) return;
    final extra = _extraById(_draggedExtraId) ?? _selectedExtra();
    if (extra == null) return;
    setState(() {
      _draggedExtraId = extra.subject.id;
      _startFocal = details.localFocalPoint;
      _startTransform = _pendingExtraTransform ?? extra.subject.transform;
      _gestureOriginTransform ??= extra.subject.transform;
      _pendingExtraTransform = _startTransform;
    });
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (widget.session.tool != EditorTool.transform) return;
    if (_startTransform == null) return;
    final tap = _imageTapCandidate;
    if (tap != null && (details.localFocalPoint - tap).distance > kTouchSlop) {
      _imageTapCandidate = null;
    }
    setState(() {
      _pendingExtraTransform = _draggedTransform(details);
    });
  }

  LayerTransform _draggedTransform(ScaleUpdateDetails details) {
    final start = _startTransform!;
    final delta = (details.localFocalPoint - _startFocal) / _viewScale();
    final rotationRad = details.rotation == 0
        ? start.rotationRad
        : start.rotationRad + details.rotation;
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
    final pending = _pendingExtraTransform;
    final extraId = _draggedExtraId;
    if (origin != null &&
        pending != null &&
        extraId != null &&
        !_sameTransform(pending, origin)) {
      widget.controller.setSubjectTransform(pending);
    }
    _clearExtraGesture();
  }

  void _discardPendingExtraTransform() {
    _clearExtraGesture();
  }

  void _clearExtraGesture() {
    if (_pendingExtraTransform == null &&
        _startTransform == null &&
        _draggedExtraId == null) {
      return;
    }
    setState(() {
      _pendingExtraTransform = null;
      _startTransform = null;
      _gestureOriginTransform = null;
      _draggedExtraId = null;
    });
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

/// Identity-geometry paint of one frame: checkerboard, then the source
/// stencilled through [maskImage], then extras, then draw strokes, then
/// the live cutout. Never puts `colorFilter` and `srcIn` on the same [Paint].
class _FrameEditorPainter extends CustomPainter {
  _FrameEditorPainter({
    required this.frameImage,
    required this.maskImage,
    required this.adjust,
    required this.brushRadius,
    required this.liveStroke,
    required this.extraSubjects,
    required this.extraOverrideId,
    required this.extraOverrideTransform,
    required this.selectedImageSubjectId,
    required this.tool,
    required this.drawStrokes,
    required this.liveDrawStroke,
  });

  final ui.Image frameImage;
  final ui.Image? maskImage;
  final SubjectAdjust adjust;
  final double brushRadius;
  final List<double>? liveStroke;
  final List<ImageSubjectView> extraSubjects;
  final String? extraOverrideId;
  final LayerTransform? extraOverrideTransform;
  final String? selectedImageSubjectId;
  final EditorTool tool;
  final List<DrawStroke> drawStrokes;
  final DrawStroke? liveDrawStroke;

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
    _paintFrame(canvas);
    for (final extra in extraSubjects) {
      _paintExtraLayer(canvas, extra, fit);
    }
    paintDrawStrokes(canvas, drawStrokes, live: liveDrawStroke);
    _paintLiveStroke(canvas);

    canvas.restore();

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
      cropRect: null,
      transform: const LayerTransform(),
    );
    if (!geometry.isValid) return;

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
  }

  void _paintExtraLayer(
    Canvas canvas,
    ImageSubjectView extra,
    double viewScale,
  ) {
    final transform = extra.subject.id == extraOverrideId
        ? extraOverrideTransform ?? extra.subject.transform
        : extra.subject.transform;
    final geometry = SubjectGeometry(
      sourceWidth: extra.sourceImage.width,
      sourceHeight: extra.sourceImage.height,
      cropRect: extra.subject.cropRect,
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
    final filter = colorFilterForAdjust(extra.subject.adjust);
    final mask = extra.maskImage;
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

  void _paintLiveStroke(Canvas canvas) {
    final stroke = liveStroke;
    if (stroke == null || stroke.length < 2) return;
    final path = Path()..moveTo(stroke[0], stroke[1]);
    if (stroke.length == 2) {
      path.lineTo(stroke[0], stroke[1]);
    }
    for (var i = 2; i < stroke.length; i += 2) {
      path.lineTo(stroke[i], stroke[i + 1]);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = brushRadius * 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0x88FFFFFF),
    );
  }

  Paint _imagePaint({ColorFilter? colorFilter}) => Paint()
    ..filterQuality = FilterQuality.medium
    ..colorFilter = colorFilter;

  @override
  bool shouldRepaint(covariant _FrameEditorPainter oldDelegate) {
    return !identical(frameImage, oldDelegate.frameImage) ||
        !identical(maskImage, oldDelegate.maskImage) ||
        adjust != oldDelegate.adjust ||
        brushRadius != oldDelegate.brushRadius ||
        !listEquals(liveStroke, oldDelegate.liveStroke) ||
        !identical(extraSubjects, oldDelegate.extraSubjects) ||
        extraOverrideId != oldDelegate.extraOverrideId ||
        !_sameOptionalTransform(
          extraOverrideTransform,
          oldDelegate.extraOverrideTransform,
        ) ||
        selectedImageSubjectId != oldDelegate.selectedImageSubjectId ||
        tool != oldDelegate.tool ||
        !identical(drawStrokes, oldDelegate.drawStrokes) ||
        !identical(liveDrawStroke, oldDelegate.liveDrawStroke);
  }

  bool _sameOptionalTransform(LayerTransform? a, LayerTransform? b) {
    if (a == null || b == null) return a == b;
    return _sameTransform(a, b);
  }
}
