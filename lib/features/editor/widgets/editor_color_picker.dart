/// Shared HSV color picker. Text fill/stroke and the draw tool both call
/// [showEditorColorPicker] / [EditorColorPickerButton] — no new packages.
library;

import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';

/// Opens a dialog of hue / saturation / value sliders. Returns the chosen
/// ARGB, or null if the user cancels.
Future<int?> showEditorColorPicker(
  BuildContext context, {
  required int initialArgb,
}) {
  return showDialog<int>(
    context: context,
    builder: (context) => _EditorColorPickerDialog(initialArgb: initialArgb),
  );
}

/// Circle button that opens [showEditorColorPicker] and reports the result.
class EditorColorPickerButton extends StatelessWidget {
  const EditorColorPickerButton({
    super.key,
    required this.colorArgb,
    required this.onPicked,
  });

  final int colorArgb;
  final ValueChanged<int> onPicked;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      label: 'Custom color',
      child: SizedBox(
        width: AppSizes.minTouchTarget,
        height: AppSizes.minTouchTarget,
        child: InkWell(
          key: const Key('editorColorPickerButton'),
          onTap: () async {
            final picked = await showEditorColorPicker(
              context,
              initialArgb: colorArgb,
            );
            if (picked != null) onPicked(picked);
          },
          child: Center(
            child: Container(
              width: AppSpacing.x8,
              height: AppSpacing.x8,
              decoration: BoxDecoration(
                color: Color(colorArgb),
                shape: BoxShape.circle,
                border: Border.all(color: colors.accent, width: 2),
              ),
              child: Icon(
                Icons.colorize,
                size: AppSpacing.x4,
                color: _contrastInk(colorArgb),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EditorColorPickerDialog extends StatefulWidget {
  const _EditorColorPickerDialog({required this.initialArgb});

  final int initialArgb;

  @override
  State<_EditorColorPickerDialog> createState() =>
      _EditorColorPickerDialogState();
}

class _EditorColorPickerDialogState extends State<_EditorColorPickerDialog> {
  late HSVColor _hsv;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(Color(widget.initialArgb));
  }

  int get _argb => _hsv.toColor().toARGB32();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('editorColorPickerDialog'),
      title: const Text('Pick a color'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: AppSpacing.x10,
            decoration: BoxDecoration(
              color: Color(_argb),
              borderRadius: BorderRadius.circular(AppRadii.card / 2),
              border: Border.all(color: context.colors.inkMuted),
            ),
          ),
          const SizedBox(height: AppSpacing.x3),
          _SliderRow(
            key: const Key('editorColorPickerHueSlider'),
            label: 'Hue',
            value: _hsv.hue,
            max: 360,
            onChanged: (value) => setState(() => _hsv = _hsv.withHue(value)),
          ),
          _SliderRow(
            key: const Key('editorColorPickerSatSlider'),
            label: 'Saturation',
            value: _hsv.saturation,
            max: 1,
            onChanged: (value) =>
                setState(() => _hsv = _hsv.withSaturation(value)),
          ),
          _SliderRow(
            key: const Key('editorColorPickerValueSlider'),
            label: 'Brightness',
            value: _hsv.value,
            max: 1,
            onChanged: (value) => setState(() => _hsv = _hsv.withValue(value)),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('editorColorPickerConfirm'),
          onPressed: () => Navigator.of(context).pop(_argb),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 88, child: Text(label)),
        Expanded(
          child: Slider(value: value, max: max, onChanged: onChanged),
        ),
      ],
    );
  }
}

Color _contrastInk(int argb) {
  final color = Color(argb);
  final luminance = color.computeLuminance();
  return luminance > 0.45 ? const Color(0xFF17181C) : const Color(0xFFF2F2F5);
}
