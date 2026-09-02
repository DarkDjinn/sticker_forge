import 'dart:ui';

import 'editor_project.dart';

/// Live-preview [ColorFilter] matching [applyAdjustInPlace] (brightness,
/// then contrast, then saturation). Null when [adjust] is identity.
ColorFilter? colorFilterForAdjust(SubjectAdjust adjust) {
  if (adjust.isIdentity) return null;
  return ColorFilter.matrix(_adjustMatrix(adjust));
}

List<double> _adjustMatrix(SubjectAdjust adjust) {
  final c = adjust.contrast;
  final b = adjust.brightness;
  final translate = c * b * 255 + 128 * (1 - c);
  final bc = <double>[
    c, 0, 0, 0, translate,
    0, c, 0, 0, translate,
    0, 0, c, 0, translate,
    0, 0, 0, 1, 0,
  ];
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final s = adjust.saturation;
  final inv = 1 - s;
  final sat = <double>[
    lr * inv + s, lg * inv, lb * inv, 0, 0,
    lr * inv, lg * inv + s, lb * inv, 0, 0,
    lr * inv, lg * inv, lb * inv + s, 0, 0,
    0, 0, 0, 1, 0,
  ];
  return _multiplyColorMatrix(sat, bc);
}

List<double> _multiplyColorMatrix(List<double> a, List<double> b) {
  final out = List<double>.filled(20, 0);
  for (var row = 0; row < 4; row++) {
    for (var col = 0; col < 5; col++) {
      var sum = 0.0;
      for (var k = 0; k < 4; k++) {
        sum += a[row * 5 + k] * b[k * 5 + col];
      }
      if (col == 4) sum += a[row * 5 + 4];
      out[row * 5 + col] = sum;
    }
  }
  return out;
}
