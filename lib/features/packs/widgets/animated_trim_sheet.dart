/// Start/end trim dialog. Returns a range or null if cancelled.
/// T13 fills the UI; keys and return type are frozen.
library;

import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';

const animatedTrimSheet = Key('animatedTrimSheet');
const animatedTrimStartSlider = Key('animatedTrimStartSlider');
const animatedTrimEndSlider = Key('animatedTrimEndSlider');
const animatedTrimConfirm = Key('animatedTrimConfirm');
const animatedTrimCancel = Key('animatedTrimCancel');

class AnimatedTrimRange {
  final int startMs;
  final int endMs;

  const AnimatedTrimRange({required this.startMs, required this.endMs});
}

/// Inclusive [startMs], exclusive [endMs], in `0..totalDurationMs`.
/// Confirm is enabled only when `endMs > startMs`.
Future<AnimatedTrimRange?> showAnimatedTrimSheet({
  required BuildContext context,
  required int totalDurationMs,
}) {
  final safeTotal = totalDurationMs < 1 ? 1 : totalDurationMs;
  return showDialog<AnimatedTrimRange>(
    context: context,
    builder: (context) => _AnimatedTrimDialog(totalDurationMs: safeTotal),
  );
}

class _AnimatedTrimDialog extends StatefulWidget {
  const _AnimatedTrimDialog({required this.totalDurationMs});

  final int totalDurationMs;

  @override
  State<_AnimatedTrimDialog> createState() => _AnimatedTrimDialogState();
}

class _AnimatedTrimDialogState extends State<_AnimatedTrimDialog> {
  late double _start;
  late double _end;

  @override
  void initState() {
    super.initState();
    _start = 0;
    _end = widget.totalDurationMs.toDouble();
  }

  double get _total => widget.totalDurationMs.toDouble();

  double get _maxStart => (_end - 1).clamp(0, _total);

  double get _minEnd => (_start + 1).clamp(0, _total);

  bool get _canConfirm => _end.round() > _start.round();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      key: animatedTrimSheet,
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
      title: Text('Trim animation', style: textTheme.titleLarge),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${((_end - _start) / 1000).toStringAsFixed(2)} s selected',
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.x2),
            Text(
              'Choose the part of the animation to keep.',
              style: textTheme.bodyMedium?.copyWith(
                color: context.colors.inkMuted,
              ),
            ),
            const SizedBox(height: AppSpacing.x5),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [const Text('Start'), Text('${_start.round()} ms')],
            ),
            Slider(
              key: animatedTrimStartSlider,
              value: _start.clamp(0, _maxStart),
              min: 0,
              max: _maxStart,
              label: '${_start.round()} ms',
              onChanged: (value) => setState(() {
                _start = value.clamp(0, _maxStart);
              }),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [const Text('End'), Text('${_end.round()} ms')],
            ),
            Slider(
              key: animatedTrimEndSlider,
              value: _end.clamp(_minEnd, _total),
              min: _minEnd,
              max: _total,
              label: '${_end.round()} ms',
              onChanged: (value) => setState(() {
                _end = value.clamp(_minEnd, _total);
              }),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: animatedTrimCancel,
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: animatedTrimConfirm,
          onPressed: _canConfirm
              ? () => Navigator.of(context).pop(
                  AnimatedTrimRange(
                    startMs: _start.round(),
                    endMs: _end.round(),
                  ),
                )
              : null,
          child: const Text('Trim'),
        ),
      ],
    );
  }
}
