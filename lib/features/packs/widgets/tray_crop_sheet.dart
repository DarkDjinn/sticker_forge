/// Modal 1:1 crop over a decoded image. Returns cropped square PNG bytes.
///
/// Callers (wave 2) still run [generateTrayFromImage] on the result — this
/// sheet only crops; it does not resize to 96×96 or write disk.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';

const packMetadataTrayCropSheet = Key('packMetadataTrayCropSheet');
const packMetadataTrayCropConfirm = Key('packMetadataTrayCropConfirm');
const packMetadataTrayCropCancel = Key('packMetadataTrayCropCancel');

/// Returns cropped square PNG bytes, or null if cancelled / undecodable.
Future<Uint8List?> showTrayCropSheet({
  required BuildContext context,
  required Uint8List imageBytes,
}) {
  return showDialog<Uint8List>(
    context: context,
    builder: (context) => _TrayCropDialog(imageBytes: imageBytes),
  );
}

class _TrayCropDialog extends StatefulWidget {
  const _TrayCropDialog({required this.imageBytes});

  final Uint8List imageBytes;

  @override
  State<_TrayCropDialog> createState() => _TrayCropDialogState();
}

class _TrayCropDialogState extends State<_TrayCropDialog> {
  ui.Image? _image;
  double _cropX = 0;
  double _cropY = 0;
  double _cropSide = 0;
  var _encoding = false;
  var _popped = false;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _decode() async {
    final decoded = await _decodeFirstFrame(widget.imageBytes);
    if (!mounted) {
      decoded?.dispose();
      return;
    }
    if (decoded == null || decoded.width < 1 || decoded.height < 1) {
      decoded?.dispose();
      _pop(null);
      return;
    }
    final side = math.min(decoded.width, decoded.height).toDouble();
    setState(() {
      _image = decoded;
      _cropSide = side;
      _cropX = (decoded.width - side) / 2;
      _cropY = (decoded.height - side) / 2;
    });
  }

  void _pop(Uint8List? result) {
    if (!mounted || _popped) return;
    _popped = true;
    Navigator.of(context).pop(result);
  }

  void _onPan(Offset viewDelta, double scale) {
    final image = _image;
    if (image == null || scale <= 0) return;
    final maxX = image.width - _cropSide;
    final maxY = image.height - _cropSide;
    setState(() {
      _cropX = (_cropX + viewDelta.dx / scale).clamp(0.0, maxX);
      _cropY = (_cropY + viewDelta.dy / scale).clamp(0.0, maxY);
    });
  }

  Future<void> _confirm() async {
    final image = _image;
    if (image == null || _encoding || _popped) return;
    setState(() => _encoding = true);
    final bytes = await _encodeCrop(
      image,
      Rect.fromLTWH(_cropX, _cropY, _cropSide, _cropSide),
    );
    if (!mounted) return;
    _pop(bytes);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      key: packMetadataTrayCropSheet,
      scrollable: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sheet),
      ),
      titlePadding: const EdgeInsets.fromLTRB(
        AppSpacing.x5,
        AppSpacing.x5,
        AppSpacing.x5,
        AppSpacing.x3,
      ),
      contentPadding: const EdgeInsets.fromLTRB(
        AppSpacing.x5,
        0,
        AppSpacing.x5,
        AppSpacing.x5,
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        AppSpacing.x5,
        0,
        AppSpacing.x5,
        AppSpacing.x5,
      ),
      title: Text('Crop tray icon', style: textTheme.titleLarge),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Drag the image to choose the square icon shown in WhatsApp.',
              style: textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
            ),
            const SizedBox(height: AppSpacing.x4),
            SizedBox(
              height: math.min(
                320,
                math.max(120, MediaQuery.sizeOf(context).width - 120),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.chip),
                child: ColoredBox(
                  color: AppColors.dark.surface,
                  child: _image == null
                      ? const Center(child: CircularProgressIndicator())
                      : _CropViewport(
                          image: _image!,
                          crop: Rect.fromLTWH(
                            _cropX,
                            _cropY,
                            _cropSide,
                            _cropSide,
                          ),
                          dimColor: Colors.black.withValues(alpha: 0.5),
                          borderColor: Colors.white,
                          onPan: _onPan,
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: packMetadataTrayCropCancel,
          onPressed: () => _pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: packMetadataTrayCropConfirm,
          onPressed: _image == null || _encoding ? null : _confirm,
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _CropViewport extends StatelessWidget {
  const _CropViewport({
    required this.image,
    required this.crop,
    required this.dimColor,
    required this.borderColor,
    required this.onPan,
  });

  final ui.Image image;
  final Rect crop;
  final Color dimColor;
  final Color borderColor;
  final void Function(Offset viewDelta, double scale) onPan;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final fitted = _containRect(
          Size(image.width.toDouble(), image.height.toDouble()),
          constraints.biggest,
        );
        final scale = image.width == 0 ? 0.0 : fitted.width / image.width;
        return GestureDetector(
          onPanUpdate: (details) => onPan(details.delta, scale),
          child: CustomPaint(
            size: constraints.biggest,
            painter: _CropPainter(
              image: image,
              crop: crop,
              fitted: fitted,
              dimColor: dimColor,
              borderColor: borderColor,
            ),
          ),
        );
      },
    );
  }
}

class _CropPainter extends CustomPainter {
  const _CropPainter({
    required this.image,
    required this.crop,
    required this.fitted,
    required this.dimColor,
    required this.borderColor,
  });

  final ui.Image image;
  final Rect crop;
  final Rect fitted;
  final Color dimColor;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    canvas.drawImageRect(image, src, fitted, Paint());

    final scale = image.width == 0 ? 0.0 : fitted.width / image.width;
    final cropView = Rect.fromLTWH(
      fitted.left + crop.left * scale,
      fitted.top + crop.top * scale,
      crop.width * scale,
      crop.height * scale,
    );

    final overlay = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(cropView);
    canvas.drawPath(overlay, Paint()..color = dimColor);
    canvas.drawRect(
      cropView,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _CropPainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.crop != crop ||
        oldDelegate.fitted != fitted ||
        oldDelegate.dimColor != dimColor ||
        oldDelegate.borderColor != borderColor;
  }
}

Rect _containRect(Size image, Size viewport) {
  if (image.width <= 0 || image.height <= 0) {
    return Rect.zero;
  }
  final scale = math.min(
    viewport.width / image.width,
    viewport.height / image.height,
  );
  final width = image.width * scale;
  final height = image.height * scale;
  return Rect.fromLTWH(
    (viewport.width - width) / 2,
    (viewport.height - height) / 2,
    width,
    height,
  );
}

Future<ui.Image?> _decodeFirstFrame(Uint8List bytes) async {
  ui.Codec? codec;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  } catch (_) {
    return null;
  } finally {
    codec?.dispose();
  }
}

Future<Uint8List?> _encodeCrop(ui.Image source, Rect crop) async {
  final side = crop.width.round().clamp(1, 1 << 14);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImageRect(
    source,
    crop,
    Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
    Paint()..filterQuality = FilterQuality.high,
  );
  final picture = recorder.endRecording();
  final cropped = await picture.toImage(side, side);
  try {
    final byteData = await cropped.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return null;
    return byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
  } finally {
    cropped.dispose();
    picture.dispose();
  }
}
