/// FROZEN SHELL — the interactive editor canvas. Implemented in M5 T7.
///
/// Owns everything inside the drawing area: checkerboard backdrop, the
/// subject composited through SubjectGeometry (source x mask via saveLayer +
/// BlendMode.srcIn), outline preview, text layers, viewport pinch-zoom/pan,
/// and tool-dependent gestures (brush strokes -> controller.commitStroke
/// with 512-space points; transform drags in the transform tool; text layer
/// drag/scale/rotate + tap-to-select in the text tool).
///
/// The chrome (tool rail, panels, app bar) lives in EditorScreen (T8), which
/// embeds this widget and communicates with it ONLY through the shared
/// EditorController — no constructor callbacks, no keys.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../editor_state.dart';

class EditorCanvas extends ConsumerWidget {
  const EditorCanvas({super.key, required this.args});

  /// Same args as the screen's controller — the canvas watches
  /// editorControllerProvider(args) itself.
  final EditorArgs args;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const SizedBox.shrink();
  }
}
