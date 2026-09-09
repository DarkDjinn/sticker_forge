/// Interactive canvas for one animated-editor frame.
///
/// Talks only through [animatedEditorControllerProvider] / the session.
/// Paints a checkerboard, the current frame stencilled through its mask,
/// then the subject grade. Cutout drags commit 512-space strokes; a second
/// finger cancels the stroke so two-finger gestures never paint.
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/tokens.dart';
import '../animated_editor_state.dart';
import '../editor_project.dart';
import '../editor_state.dart';
import '../subject_adjust_filter.dart';
import '../subject_geometry.dart';

/// Transparency checkerboard cell, in 512-space.
const double _checkerboardCell = 16.0;

const double _minStrokeSampleDistance = 1.0;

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
  Size _viewport = Size.zero;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        if (!viewport.isFinite || viewport.shortestSide <= 0) {
          return ColoredBox(color: editorCanvasColor);
        }
        _viewport = viewport;
        return Listener(
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: _handlePointerRelease,
          onPointerCancel: _handlePointerRelease,
          child: CustomPaint(
            size: viewport,
            painter: _FrameEditorPainter(
              frameImage: widget.session.frameImage,
              maskImage: widget.session.maskImage,
              adjust: widget.session.editingAdjust,
              brushRadius: widget.session.brushRadius,
              liveStroke: _liveStroke,
            ),
            child: const SizedBox.expand(),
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

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers++;
    if (_activePointers > 1) {
      if (_liveStroke != null) {
        setState(() => _liveStroke = null);
      }
      return;
    }
    if (widget.session.tool != EditorTool.cutout) return;
    final point = _toCanvas(event.localPosition);
    setState(() => _liveStroke = [point.dx, point.dy]);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    final stroke = _liveStroke;
    if (_activePointers != 1 || stroke == null) return;
    final point = _toCanvas(event.localPosition);
    final last = Offset(stroke[stroke.length - 2], stroke.last);
    if ((point - last).distance < _minStrokeSampleDistance) return;
    setState(() => _liveStroke = [...stroke, point.dx, point.dy]);
  }

  void _handlePointerRelease(PointerEvent event) {
    if (_activePointers > 0) _activePointers--;
    if (_activePointers != 0) return;
    final stroke = _liveStroke;
    setState(() => _liveStroke = null);
    if (stroke == null || stroke.length < 2 || stroke.length.isOdd) return;
    unawaited(_commitStroke(stroke));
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

/// Identity-geometry paint of one frame: checkerboard, then the source
/// stencilled through [maskImage], then [colorFilterForAdjust]. Never puts
/// `colorFilter` and `srcIn` on the same [Paint].
class _FrameEditorPainter extends CustomPainter {
  _FrameEditorPainter({
    required this.frameImage,
    required this.maskImage,
    required this.adjust,
    required this.brushRadius,
    required this.liveStroke,
  });

  final ui.Image frameImage;
  final ui.Image? maskImage;
  final SubjectAdjust adjust;
  final double brushRadius;
  final List<double>? liveStroke;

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
        !listEquals(liveStroke, oldDelegate.liveStroke);
  }
}
