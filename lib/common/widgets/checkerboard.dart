import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';

/// Transparency checkerboard using the theme's checkerboardA/B tokens.
class Checkerboard extends StatelessWidget {
  const Checkerboard({super.key, this.cellSize = AppSpacing.x2, this.child});

  final double cellSize;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return CustomPaint(
      painter: _CheckerboardPainter(
        colorA: colors.checkerboardA,
        colorB: colors.checkerboardB,
        cellSize: cellSize,
      ),
      child: child,
    );
  }
}

class _CheckerboardPainter extends CustomPainter {
  _CheckerboardPainter({
    required this.colorA,
    required this.colorB,
    required this.cellSize,
  });

  final Color colorA;
  final Color colorB;
  final double cellSize;

  @override
  void paint(Canvas canvas, Size size) {
    final paintA = Paint()..color = colorA;
    final paintB = Paint()..color = colorB;
    canvas.drawRect(Offset.zero & size, paintA);

    final columns = (size.width / cellSize).ceil();
    final rows = (size.height / cellSize).ceil();
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < columns; col++) {
        if ((row + col).isEven) continue;
        final rect = Rect.fromLTWH(
          col * cellSize,
          row * cellSize,
          cellSize,
          cellSize,
        );
        canvas.drawRect(rect, paintB);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CheckerboardPainter oldDelegate) {
    return colorA != oldDelegate.colorA ||
        colorB != oldDelegate.colorB ||
        cellSize != oldDelegate.cellSize;
  }
}
