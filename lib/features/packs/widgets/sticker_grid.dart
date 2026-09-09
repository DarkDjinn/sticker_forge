/// The pack's sticker sheet: a three-column grid of die-cut thumbnails with
/// long-press drag reordering, error badges, and a trailing "add sticker" tile.
///
/// Deliberately free of Riverpod and dart:io writes: the screen owns the data
/// and every mutation, the grid only reports gestures. That keeps it cheap to
/// pump in a widget test with plain lists and callbacks.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/tokens.dart';
import '../../../common/widgets/die_cut_thumbnail.dart';
import '../../../domain/models.dart';

const Duration _entryDuration = Duration(milliseconds: 200);
const Duration _highlightDuration = Duration(milliseconds: 120);
const double _entryScaleBegin = 0.9;
const double _dragFeedbackScale = 1.06;
const double _dragFeedbackOpacity = 0.9;
const double _draggingOpacity = 0.3;
const double _highlightBorderWidth = 2;
const double _hairlineWidth = 1;
const double _inkHairlineAlpha = 0.10;
const String _addTileKeyValue = 'add-sticker-tile';
const String _emptyHint = 'Add your first sticker — pick a photo';

class StickerGrid extends StatefulWidget {
  const StickerGrid({
    super.key,
    required this.stickers,
    required this.onStickerTap,
    required this.onAddSticker,
    required this.onReorder,
    this.errorStickerIds = const <String>{},
  });

  /// Stickers in their current stored order; the grid never reorders locally,
  /// it reports the new order and re-renders from the refreshed list.
  final List<Sticker> stickers;

  /// Ids of stickers that carry at least one validation error; they get a
  /// danger dot.
  final Set<String> errorStickerIds;

  final ValueChanged<Sticker> onStickerTap;

  final VoidCallback onAddSticker;

  /// Called exactly once per completed drag with the full new id order.
  final ValueChanged<List<String>> onReorder;

  @override
  State<StickerGrid> createState() => _StickerGridState();
}

class _StickerGridState extends State<StickerGrid> {
  /// Ids that appeared in the most recent update; only these scale in, so a
  /// freshly opened pack does not animate every cell.
  final Set<String> _enteringStickerIds = <String>{};

  @override
  void didUpdateWidget(StickerGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previousIds = oldWidget.stickers.map((sticker) => sticker.id).toSet();
    _enteringStickerIds
      ..clear()
      ..addAll(
        widget.stickers
            .map((sticker) => sticker.id)
            .where((id) => !previousIds.contains(id)),
      );
  }

  /// Moves [draggedId] into the slot [targetId] occupies and reports the whole
  /// resulting order once. A drop onto the dragged cell itself changes nothing,
  /// so it reports nothing.
  void _handleDrop({required String draggedId, required String targetId}) {
    final orderedIds = widget.stickers.map((sticker) => sticker.id).toList();
    final from = orderedIds.indexOf(draggedId);
    final to = orderedIds.indexOf(targetId);
    if (from < 0 || to < 0 || from == to) return;
    orderedIds.removeAt(from);
    orderedIds.insert(to, draggedId);
    widget.onReorder(orderedIds);
  }

  int? _indexForKey(Key key) {
    if (key is! ValueKey<String>) return null;
    if (key.value == _addTileKeyValue) return widget.stickers.length;
    final index = widget.stickers.indexWhere(
      (sticker) => sticker.id == key.value,
    );
    return index < 0 ? null : index;
  }

  Widget _buildCell(BuildContext context, int index) {
    final stickers = widget.stickers;
    if (index == stickers.length) {
      return _AddStickerTile(
        key: const ValueKey(_addTileKeyValue),
        onTap: widget.onAddSticker,
      );
    }
    final sticker = stickers[index];
    return _StickerCell(
      key: ValueKey(sticker.id),
      sticker: sticker,
      position: index + 1,
      total: stickers.length,
      hasError: widget.errorStickerIds.contains(sticker.id),
      animateIn: _enteringStickerIds.contains(sticker.id),
      onTap: () => widget.onStickerTap(sticker),
      onDropped: (draggedId) =>
          _handleDrop(draggedId: draggedId, targetId: sticker.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(AppSpacing.x4),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: AppSpacing.x3,
              crossAxisSpacing: AppSpacing.x3,
            ),
            delegate: SliverChildBuilderDelegate(
              _buildCell,
              childCount: widget.stickers.length + 1,
              findChildIndexCallback: _indexForKey,
            ),
          ),
        ),
        if (widget.stickers.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.x4),
              child: Text(
                _emptyHint,
                style: textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
              ),
            ),
          ),
      ],
    );
  }
}

class _StickerCell extends StatelessWidget {
  const _StickerCell({
    super.key,
    required this.sticker,
    required this.position,
    required this.total,
    required this.hasError,
    required this.animateIn,
    required this.onTap,
    required this.onDropped,
  });

  final Sticker sticker;
  final int position;
  final int total;
  final bool hasError;
  final bool animateIn;
  final VoidCallback onTap;
  final ValueChanged<String> onDropped;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final animationsOn = !MediaQuery.disableAnimationsOf(context);
    final thumbnail = _StickerThumbnail(sticker: sticker, hasError: hasError);

    return LayoutBuilder(
      builder: (context, constraints) {
        return DragTarget<String>(
          onWillAcceptWithDetails: (details) => details.data != sticker.id,
          onAcceptWithDetails: (details) => onDropped(details.data),
          builder: (context, candidateData, rejectedData) {
            final isTargeted = candidateData.isNotEmpty;
            return Semantics(
              button: true,
              label: hasError
                  ? 'Sticker $position of $total, needs fixing'
                  : 'Sticker $position of $total',
              onTap: onTap,
              child: _EntryScale(
                animate: animateIn,
                child: AnimatedContainer(
                  duration: animationsOn ? _highlightDuration : Duration.zero,
                  transform: isTargeted
                      ? Matrix4.translationValues(0, -AppSpacing.x1, 0)
                      : Matrix4.identity(),
                  decoration: BoxDecoration(
                    color: colors.surfaceRaised,
                    borderRadius: BorderRadius.circular(AppRadii.card),
                    border: Border.all(
                      color: isTargeted
                          ? colors.accent
                          : colors.ink.withValues(alpha: _inkHairlineAlpha),
                      width: _highlightBorderWidth,
                    ),
                  ),
                  child: LongPressDraggable<String>(
                    data: sticker.id,
                    onDragStarted: HapticFeedback.lightImpact,
                    onDragCompleted: HapticFeedback.lightImpact,
                    feedback: SizedBox(
                      width: constraints.maxWidth,
                      height: constraints.maxHeight,
                      child: Opacity(
                        opacity: _dragFeedbackOpacity,
                        child: Transform.scale(
                          scale: _dragFeedbackScale,
                          child: thumbnail,
                        ),
                      ),
                    ),
                    childWhenDragging: Opacity(
                      opacity: _draggingOpacity,
                      child: thumbnail,
                    ),
                    child: GestureDetector(onTap: onTap, child: thumbnail),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _StickerThumbnail extends StatelessWidget {
  const _StickerThumbnail({required this.sticker, required this.hasError});

  final Sticker sticker;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return DieCutThumbnail(
      seedId: sticker.id,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.x2),
            child: Image.file(
              File(sticker.filePath),
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: colors.inkMuted,
                ),
              ),
            ),
          ),
          if (hasError)
            const Positioned(
              top: AppSpacing.x2,
              right: AppSpacing.x2,
              child: _ErrorDot(),
            ),
        ],
      ),
    );
  }
}

class _ErrorDot extends StatelessWidget {
  const _ErrorDot();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: AppSpacing.x2,
      height: AppSpacing.x2,
      decoration: BoxDecoration(
        color: colors.danger,
        shape: BoxShape.circle,
        border: Border.all(color: colors.surfaceRaised),
      ),
    );
  }
}

/// One-shot 200 ms scale-in for cells that just arrived. Honors the platform's
/// "reduce motion" setting by landing on the final scale immediately.
class _EntryScale extends StatefulWidget {
  const _EntryScale({required this.animate, required this.child});

  final bool animate;
  final Widget child;

  @override
  State<_EntryScale> createState() => _EntryScaleState();
}

class _EntryScaleState extends State<_EntryScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _entryDuration,
    value: widget.animate ? 0 : 1,
  );

  late final Animation<double> _scale = Tween<double>(
    begin: _entryScaleBegin,
    end: 1,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));

  bool _startHandled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_startHandled) return;
    _startHandled = true;
    if (!widget.animate) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(scale: _scale, child: widget.child);
  }
}

class _AddStickerTile extends StatelessWidget {
  const _AddStickerTile({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Semantics(
      button: true,
      label: 'Add sticker',
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: AppSizes.minTouchTarget,
            minHeight: AppSizes.minTouchTarget,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.card),
            child: ColoredBox(
              color: colors.surfaceRaised,
              child: CustomPaint(
                painter: _DashedBorderPainter(
                  color: colors.ink.withValues(alpha: _inkHairlineAlpha),
                ),
                child: Center(
                  child: Icon(
                    Icons.add,
                    size: AppSpacing.x8,
                    color: colors.accent,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dashed rounded outline, drawn by walking the rounded rect's path metrics —
/// keeps the "cut here" feel of the add tile without a new dependency.
class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter({required this.color});

  final Color color;

  static const double strokeWidth = _hairlineWidth;
  static const double radius = AppRadii.card;
  static const double dashLength = AppSpacing.x2;
  static const double gapLength = AppSpacing.x1;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = strokeWidth / 2;
    final bounds = Rect.fromLTWH(
      inset,
      inset,
      math.max(0, size.width - strokeWidth),
      math.max(0, size.height - strokeWidth),
    );
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(bounds, Radius.circular(radius)));
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance = end + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) =>
      color != oldDelegate.color;
}
