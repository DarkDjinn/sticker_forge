/// Shared color picker. Text fill/stroke and the draw tool both call
/// [showEditorColorPicker] / [EditorColorPickerButton] — no new packages.
///
/// Dialog chrome (frozen keys):
/// - [editorColorPickerDialogKey] / [editorColorPickerConfirmKey]
/// - [editorColorPickerSvPadKey] — 2D saturation (x) × value (y, up = bright)
/// - [editorColorPickerHueBarKey] — horizontal hue spectrum
/// - [editorColorPickerRedFieldKey] / Green / Blue — 0–255 integer fields
library;

import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';

const Key editorColorPickerDialogKey = Key('editorColorPickerDialog');
const Key editorColorPickerConfirmKey = Key('editorColorPickerConfirm');
const Key editorColorPickerSvPadKey = Key('editorColorPickerSvPad');
const Key editorColorPickerHueBarKey = Key('editorColorPickerHueBar');
const Key editorColorPickerRedFieldKey = Key('editorColorPickerRedField');
const Key editorColorPickerGreenFieldKey = Key('editorColorPickerGreenField');
const Key editorColorPickerBlueFieldKey = Key('editorColorPickerBlueField');

/// Opens a dialog with a visual SV pad, hue bar, and RGB fields. Returns the
/// chosen ARGB, or null if the user cancels. Alpha is kept from [initialArgb].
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
  late final double _alpha;
  late final TextEditingController _redController;
  late final TextEditingController _greenController;
  late final TextEditingController _blueController;

  @override
  void initState() {
    super.initState();
    final initial = Color(widget.initialArgb);
    _alpha = initial.a;
    _hsv = HSVColor.fromColor(initial);
    final channels = _rgbChannels(_hsv);
    _redController = TextEditingController(text: '${channels.$1}');
    _greenController = TextEditingController(text: '${channels.$2}');
    _blueController = TextEditingController(text: '${channels.$3}');
  }

  @override
  void dispose() {
    _redController.dispose();
    _greenController.dispose();
    _blueController.dispose();
    super.dispose();
  }

  int get _argb => _hsv.toColor().withValues(alpha: _alpha).toARGB32();

  (int, int, int) _rgbChannels(HSVColor hsv) {
    final argb = hsv.toColor().toARGB32();
    return ((argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF);
  }

  void _syncRgbFields() {
    final channels = _rgbChannels(_hsv);
    _setControllerText(_redController, '${channels.$1}');
    _setControllerText(_greenController, '${channels.$2}');
    _setControllerText(_blueController, '${channels.$3}');
  }

  void _setControllerText(TextEditingController controller, String text) {
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _setHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      _syncRgbFields();
    });
  }

  int? _parseChannel(String raw) {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null) return null;
    return parsed.clamp(0, 255);
  }

  void _applyRgbFromFields() {
    final red = _parseChannel(_redController.text);
    final green = _parseChannel(_greenController.text);
    final blue = _parseChannel(_blueController.text);
    if (red == null || green == null || blue == null) return;
    final next = HSVColor.fromColor(
      Color.fromARGB(
        ((_alpha * 255.0).round()).clamp(0, 255),
        red,
        green,
        blue,
      ),
    );
    setState(() => _hsv = next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      key: editorColorPickerDialogKey,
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
      title: Text('Pick a color', style: textTheme.titleLarge),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: AppSpacing.x10,
                decoration: BoxDecoration(
                  color: Color(_argb),
                  borderRadius: BorderRadius.circular(AppRadii.chip),
                  border: Border.all(color: colors.inkMuted),
                ),
              ),
              const SizedBox(height: AppSpacing.x3),
              _SvPad(
                hue: _hsv.hue,
                saturation: _hsv.saturation,
                value: _hsv.value,
                borderColor: colors.inkMuted,
                onChanged: (saturation, value) {
                  _setHsv(_hsv.withSaturation(saturation).withValue(value));
                },
              ),
              const SizedBox(height: AppSpacing.x3),
              _HueBar(
                hue: _hsv.hue,
                borderColor: colors.inkMuted,
                onChanged: (hue) => _setHsv(_hsv.withHue(hue)),
              ),
              const SizedBox(height: AppSpacing.x3),
              Row(
                children: [
                  _RgbField(
                    fieldKey: editorColorPickerRedFieldKey,
                    label: 'R',
                    controller: _redController,
                    onChanged: _applyRgbFromFields,
                  ),
                  const SizedBox(width: AppSpacing.x2),
                  _RgbField(
                    fieldKey: editorColorPickerGreenFieldKey,
                    label: 'G',
                    controller: _greenController,
                    onChanged: _applyRgbFromFields,
                  ),
                  const SizedBox(width: AppSpacing.x2),
                  _RgbField(
                    fieldKey: editorColorPickerBlueFieldKey,
                    label: 'B',
                    controller: _blueController,
                    onChanged: _applyRgbFromFields,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: editorColorPickerConfirmKey,
          onPressed: () {
            _applyRgbFromFields();
            Navigator.of(context).pop(_argb);
          },
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _RgbField extends StatelessWidget {
  const _RgbField({
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.onChanged,
  });

  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: TextField(
        key: fieldKey,
        controller: controller,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        onChanged: (_) => onChanged(),
      ),
    );
  }
}

class _SvPad extends StatelessWidget {
  const _SvPad({
    required this.hue,
    required this.saturation,
    required this.value,
    required this.borderColor,
    required this.onChanged,
  });

  final double hue;
  final double saturation;
  final double value;
  final Color borderColor;
  final void Function(double saturation, double value) onChanged;

  void _apply(Offset local, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final nextSaturation = (local.dx / size.width).clamp(0.0, 1.0);
    final nextValue = (1.0 - local.dy / size.height).clamp(0.0, 1.0);
    onChanged(nextSaturation, nextValue);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppSizes.minTouchTarget * 3,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          return GestureDetector(
            key: editorColorPickerSvPadKey,
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) => _apply(details.localPosition, size),
            onPanDown: (details) => _apply(details.localPosition, size),
            onPanUpdate: (details) => _apply(details.localPosition, size),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.chip),
                border: Border.all(color: borderColor),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.chip),
                child: CustomPaint(
                  size: size,
                  painter: _SvPadPainter(
                    hue: hue,
                    saturation: saturation,
                    value: value,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _HueBar extends StatelessWidget {
  const _HueBar({
    required this.hue,
    required this.borderColor,
    required this.onChanged,
  });

  final double hue;
  final Color borderColor;
  final ValueChanged<double> onChanged;

  void _apply(Offset local, Size size) {
    if (size.width <= 0) return;
    onChanged((local.dx / size.width).clamp(0.0, 1.0) * 360.0);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppSizes.minTouchTarget,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          return GestureDetector(
            key: editorColorPickerHueBarKey,
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) => _apply(details.localPosition, size),
            onPanDown: (details) => _apply(details.localPosition, size),
            onPanUpdate: (details) => _apply(details.localPosition, size),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.chip),
                border: Border.all(color: borderColor),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.chip),
                child: CustomPaint(
                  size: size,
                  painter: _HueBarPainter(hue: hue),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SvPadPainter extends CustomPainter {
  const _SvPadPainter({
    required this.hue,
    required this.saturation,
    required this.value,
  });

  final double hue;
  final double saturation;
  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hueColor = HSVColor.fromAHSV(1, hue, 1, 1).toColor();

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(colors: [const Color(0xFFFFFFFF), hueColor])
            .createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xFF000000)],
        ).createShader(rect),
    );

    final thumb = Offset(saturation * size.width, (1 - value) * size.height);
    canvas.drawCircle(
      thumb,
      AppSpacing.x2,
      Paint()
        ..color = const Color(0xFF000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawCircle(
      thumb,
      AppSpacing.x2,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _SvPadPainter oldDelegate) {
    return oldDelegate.hue != hue ||
        oldDelegate.saturation != saturation ||
        oldDelegate.value != value;
  }
}

class _HueBarPainter extends CustomPainter {
  const _HueBarPainter({required this.hue});

  final double hue;

  static const _stops = <Color>[
    Color(0xFFFF0000),
    Color(0xFFFFFF00),
    Color(0xFF00FF00),
    Color(0xFF00FFFF),
    Color(0xFF0000FF),
    Color(0xFFFF00FF),
    Color(0xFFFF0000),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()..shader = const LinearGradient(colors: _stops).createShader(rect),
    );

    final x = (hue / 360.0).clamp(0.0, 1.0) * size.width;
    final indicator = Rect.fromCenter(
      center: Offset(x, size.height / 2),
      width: AppSpacing.x1,
      height: size.height,
    );
    canvas.drawRect(
      indicator.inflate(1),
      Paint()
        ..color = const Color(0xFF000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawRect(
      indicator,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _HueBarPainter oldDelegate) {
    return oldDelegate.hue != hue;
  }
}

Color _contrastInk(int argb) {
  final color = Color(argb);
  final luminance = color.computeLuminance();
  return luminance > 0.45 ? const Color(0xFF17181C) : const Color(0xFFF2F2F5);
}
