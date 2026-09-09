/// Frame-by-frame editor for animated stickers: transform (extras), cutout,
/// outline, draw, play/pause, and a timeline. Talks only through
/// [animatedEditorControllerProvider].
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/di.dart';
import '../../app/theme/tokens.dart';
import 'animated_editor_state.dart';
import 'editor_project.dart';
import 'editor_screen.dart'
    show
        editorAdjustBrightnessSlider,
        editorAdjustContrastSlider,
        editorAdjustSaturationSlider,
        editorFeatherMaskButton,
        editorInvertMaskButton;
import 'editor_state.dart';
import 'mask_ops.dart' show BrushMode;
import 'playback_mode.dart';
import 'widgets/export_size_meter.dart';
import 'widgets/frame_editor_canvas.dart';

const frameEditorTimeline = Key('frameEditorTimeline');
const frameEditorSaveButton = Key('frameEditorSaveButton');
const frameEditorPlayButton = Key('frameEditorPlayButton');
const frameEditorCutoutTool = Key('frameEditorCutoutTool');
const frameEditorOutlineTool = Key('frameEditorOutlineTool');
const frameEditorDrawTool = Key('frameEditorDrawTool');
const frameEditorTransformTool = Key('frameEditorTransformTool');
const frameEditorTrimBar = Key('frameEditorTrimBar');
const frameEditorTrimStartSlider = Key('frameEditorTrimStartSlider');
const frameEditorTrimEndSlider = Key('frameEditorTrimEndSlider');
const frameEditorTrimApplyButton = Key('frameEditorTrimApplyButton');
const frameEditorTrimRangeSlider = Key('frameEditorTrimRangeSlider');
const frameEditorTrimResetButton = Key('frameEditorTrimResetButton');
const frameEditorHideExtraOnFrameButton = Key(
  'frameEditorHideExtraOnFrameButton',
);
const frameEditorShowExtraOnFrameButton = Key(
  'frameEditorShowExtraOnFrameButton',
);
const frameEditorPlaybackMode = Key('frameEditorPlaybackMode');
const frameEditorPlaybackSpeed = Key('frameEditorPlaybackSpeed');
const frameEditorOnionSkinToggle = Key('frameEditorOnionSkinToggle');
const frameEditorKeepComponentButton = Key('frameEditorKeepComponentButton');

Key frameEditorExtraChip(String id) => Key('frameEditorExtraChip_$id');

Key frameEditorFrameKey(int index) => Key('frameEditorFrame_$index');

/// Tool panel height as a fraction of the body's available height.
const double _toolPanelHeightFraction = 0.28;
const double _minToolPanelHeight = 180.0;
const double _maxToolPanelHeight = 232.0;

List<int> _swatchPalette(BuildContext context) {
  final colors = context.colors;
  return <int>[
    0xFFFFFFFF,
    0xFF000000,
    colors.ink.toARGB32(),
    colors.accent.toARGB32(),
    colors.pop.toARGB32(),
  ];
}

class FrameEditorScreen extends StatelessWidget {
  const FrameEditorScreen({
    super.key,
    required this.packIdentifier,
    required this.stickerId,
  });

  final String packIdentifier;
  final String stickerId;

  @override
  Widget build(BuildContext context) {
    final args = AnimatedEditorArgs(
      packIdentifier: packIdentifier,
      stickerId: stickerId,
    );
    return Consumer(
      builder: (context, ref, _) {
        final sessionAsync = ref.watch(animatedEditorControllerProvider(args));
        return sessionAsync.when(
          loading: () => const _LoadingScaffold(),
          error: (error, stackTrace) =>
              _ErrorScaffold(message: _asyncErrorMessage(error)),
          data: (session) => _FrameEditorScaffold(args: args, session: session),
        );
      },
    );
  }
}

String _asyncErrorMessage(Object error) {
  if (error is StateError) return error.message;
  return "This sticker couldn't be opened";
}

class _LoadingScaffold extends StatelessWidget {
  const _LoadingScaffold();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Edit frames')),
      body: const Center(child: CircularProgressIndicator()),
    );
  }
}

class _ErrorScaffold extends StatelessWidget {
  const _ErrorScaffold({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Edit frames')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.x6),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
      ),
    );
  }
}

class _FrameEditorScaffold extends ConsumerStatefulWidget {
  const _FrameEditorScaffold({required this.args, required this.session});

  final AnimatedEditorArgs args;
  final AnimatedEditorSession session;

  @override
  ConsumerState<_FrameEditorScaffold> createState() =>
      _FrameEditorScaffoldState();
}

class _FrameEditorScaffoldState extends ConsumerState<_FrameEditorScaffold> {
  RangeValues? _previewTrim;

  @override
  void didUpdateWidget(_FrameEditorScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.session.project;
    final next = widget.session.project;
    if (previous.trimStartMs != next.trimStartMs ||
        previous.trimEndMs != next.trimEndMs) {
      _previewTrim = null;
    }
  }

  RangeValues get _trimSliderValues {
    if (_previewTrim != null) return _previewTrim!;
    final project = widget.session.project;
    return RangeValues(
      project.trimStartMs.toDouble(),
      project.effectiveTrimEndMs.toDouble(),
    );
  }

  int get _displayStartMs => _trimSliderValues.start.round();

  int get _displayEndMs => _trimSliderValues.end.round();

  bool get _previewIsNarrowed {
    final preview = _previewTrim;
    if (preview == null) return false;
    final total = widget.session.project.totalDurationMs;
    return preview.start.round() != 0 || preview.end.round() != total;
  }

  void _onTrimChanged(RangeValues values) {
    setState(() {
      _previewTrim = values;
    });
  }

  void _onTrimChangeEnd(
    RangeValues values,
    AnimatedEditorController controller,
  ) {
    final total = widget.session.project.totalDurationMs;
    final startMs = values.start.round().clamp(0, total);
    final endMs = values.end.round().clamp(0, total);
    setState(() {
      _previewTrim = null;
    });
    controller.setTrimRange(startMs: startMs, endMs: endMs);
  }

  void _onResetTrim(AnimatedEditorController controller) {
    setState(() {
      _previewTrim = null;
    });
    controller.resetTrim();
  }

  Future<void> _saveAndPop(AnimatedEditorController controller) async {
    try {
      await controller.save();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final args = widget.args;
    final session = widget.session;
    final controller = ref.read(animatedEditorControllerProvider(args).notifier);
    final lastError = session.lastError;
    final sliderValues = _trimSliderValues;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit frames'),
        actions: [
          IconButton(
            key: frameEditorPlayButton,
            icon: Icon(session.isPlaying ? Icons.pause : Icons.play_arrow),
            tooltip: session.isPlaying ? 'Pause' : 'Play',
            onPressed: controller.togglePlayback,
          ),
          IconButton(
            key: frameEditorOnionSkinToggle,
            tooltip: 'Onion skin',
            isSelected: session.onionSkinEnabled,
            icon: const Icon(Icons.layers_outlined),
            selectedIcon: const Icon(Icons.layers),
            onPressed: () =>
                controller.setOnionSkinEnabled(!session.onionSkinEnabled),
          ),
          IconButton(
            icon: const Icon(Icons.undo),
            tooltip: 'Undo',
            onPressed: session.canUndo ? controller.undo : null,
          ),
          IconButton(
            icon: const Icon(Icons.redo),
            tooltip: 'Redo',
            onPressed: session.canRedo ? controller.redo : null,
          ),
          ExportSizeMeter(
            encodedBytes: session.lastEncodedBytes,
            maxBytes: ExportSizeMeter.animatedCap(),
          ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.x2),
            child: TextButton(
              key: frameEditorSaveButton,
              onPressed: (!session.isDirty || session.isSaving)
                  ? null
                  : () => _saveAndPop(controller),
              child: const Text('Save'),
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(AppSizes.minTouchTarget),
          child: _PlaybackChrome(session: session, controller: controller),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final panelHeight = (constraints.maxHeight * _toolPanelHeightFraction)
              .clamp(_minToolPanelHeight, _maxToolPanelHeight);
          return Column(
            children: [
              if (lastError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.x4,
                    AppSpacing.x2,
                    AppSpacing.x4,
                    0,
                  ),
                  child: Text(lastError),
                ),
              Expanded(
                child: Stack(
                  children: [
                    FrameEditorCanvas(args: args),
                    if (session.isSegmenting) const _SegmentingOverlay(),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Material(
                  color: context.colors.surfaceRaised,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(AppRadii.sheet),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: context.colors.ink.withValues(alpha: 0.06),
                        ),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Timeline(
                          session: session,
                          controller: controller,
                          trimStartMs: _displayStartMs,
                          trimEndMs: _displayEndMs,
                        ),
                        _TrimBar(
                          startMs: _displayStartMs,
                          endMs: _displayEndMs,
                          sliderValues: sliderValues,
                          totalMs: session.project.totalDurationMs,
                          enabled:
                              session.project.totalDurationMs > 0 &&
                              !session.isSaving &&
                              !session.isPlaying,
                          resetEnabled:
                              session.isTrimmed || _previewIsNarrowed,
                          onChanged: _onTrimChanged,
                          onChangeEnd: (values) =>
                              _onTrimChangeEnd(values, controller),
                          onReset: () => _onResetTrim(controller),
                        ),
                        _ImageChrome(session: session, controller: controller),
                        _ToolRail(session: session, controller: controller),
                        SizedBox(
                          height: panelHeight,
                          child: _ToolPanel(
                            session: session,
                            controller: controller,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SegmentingOverlay extends StatelessWidget {
  const _SegmentingOverlay();

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Material(
          color: context.colors.surfaceRaised.withValues(alpha: 0.85),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const LinearProgressIndicator(minHeight: 2),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.x1),
                child: Text(
                  'Finding the subject…',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _formatTrimSeconds(int ms) => '${(ms / 1000).toStringAsFixed(1)}s';

String _playbackSpeedLabel(double speed) {
  if (speed == speed.roundToDouble()) return '${speed.toInt()}×';
  return '$speed×';
}

bool _frameOverlapsPendingTrim({
  required List<int> durationsMs,
  required int index,
  required int startMs,
  required int endMs,
}) {
  var frameStart = 0;
  for (var i = 0; i < index; i++) {
    frameStart += i < durationsMs.length ? durationsMs[i] : 0;
  }
  final duration = index < durationsMs.length ? durationsMs[index] : 0;
  final frameEnd = frameStart + duration;
  return frameStart < endMs && frameEnd > startMs;
}

class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.session,
    required this.controller,
    required this.trimStartMs,
    required this.trimEndMs,
  });

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;
  final int trimStartMs;
  final int trimEndMs;

  @override
  Widget build(BuildContext context) {
    final frameCount = session.project.frames.length;
    final durationsMs = session.project.durationsMs;
    return SizedBox(
      key: frameEditorTimeline,
      height: AppSizes.minTouchTarget + AppSpacing.x2,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.x4,
          vertical: AppSpacing.x1,
        ),
        itemCount: frameCount,
        separatorBuilder: (context, index) =>
            const SizedBox(width: AppSpacing.x2),
        itemBuilder: (context, index) {
          final selected = index == session.frameIndex;
          final overlaps = _frameOverlapsPendingTrim(
            durationsMs: durationsMs,
            index: index,
            startMs: trimStartMs,
            endMs: trimEndMs,
          );
          return Opacity(
            opacity: overlaps ? 1.0 : 0.4,
            child: _FrameWell(
              index: index,
              selected: selected,
              onTap: () {
                if (session.isPlaying) controller.stopPlayback();
                controller.selectFrame(index);
              },
            ),
          );
        },
      ),
    );
  }
}

class _TrimBar extends StatelessWidget {
  const _TrimBar({
    required this.startMs,
    required this.endMs,
    required this.sliderValues,
    required this.totalMs,
    required this.enabled,
    required this.resetEnabled,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onReset,
  });

  final int startMs;
  final int endMs;
  final RangeValues sliderValues;
  final int totalMs;
  final bool enabled;
  final bool resetEnabled;
  final ValueChanged<RangeValues> onChanged;
  final ValueChanged<RangeValues> onChangeEnd;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final sliderMax = totalMs <= 0 ? 1.0 : totalMs.toDouble();
    final startValue = sliderValues.start.clamp(0.0, sliderMax);
    final endValue = sliderValues.end.clamp(startValue, sliderMax);
    return Padding(
      key: frameEditorTrimBar,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.x4,
        AppSpacing.x1,
        AppSpacing.x4,
        0,
      ),
      child: Row(
        children: [
          SizedBox(
            width: AppSpacing.x10,
            child: Text(
              _formatTrimSeconds(startMs),
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          Expanded(
            child: RangeSlider(
              key: frameEditorTrimRangeSlider,
              min: 0,
              max: sliderMax,
              values: RangeValues(startValue, endValue),
              onChanged: enabled ? onChanged : null,
              onChangeEnd: enabled ? onChangeEnd : null,
            ),
          ),
          SizedBox(
            width: AppSpacing.x10,
            child: Text(
              _formatTrimSeconds(endMs),
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          TextButton(
            key: frameEditorTrimResetButton,
            onPressed: resetEnabled ? onReset : null,
            child: const Text('Reset'),
          ),
        ],
      ),
    );
  }
}

class _PlaybackChrome extends StatelessWidget {
  const _PlaybackChrome({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppSizes.minTouchTarget,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.x4),
        child: Row(
          children: [
            SegmentedButton<PlaybackMode>(
              key: frameEditorPlaybackMode,
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: PlaybackMode.forward,
                  label: Text('Forward'),
                ),
                ButtonSegment(
                  value: PlaybackMode.reverse,
                  label: Text('Reverse'),
                ),
                ButtonSegment(
                  value: PlaybackMode.boomerang,
                  label: Text('Boomerang'),
                ),
              ],
              selected: {session.project.playbackMode},
              onSelectionChanged: (selection) =>
                  controller.setPlaybackMode(selection.first),
            ),
            const SizedBox(width: AppSpacing.x3),
            SegmentedButton<double>(
              key: frameEditorPlaybackSpeed,
              showSelectedIcon: false,
              segments: [
                for (final speed in kAllowedPlaybackSpeeds)
                  ButtonSegment(
                    value: speed,
                    label: Text(_playbackSpeedLabel(speed)),
                  ),
              ],
              selected: {session.project.playbackSpeed},
              onSelectionChanged: (selection) =>
                  controller.setPlaybackSpeed(selection.first),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolRail extends StatelessWidget {
  const _ToolRail({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  static const _railTools = {
    EditorTool.transform,
    EditorTool.cutout,
    EditorTool.outline,
    EditorTool.draw,
  };

  static const _railItems = <({
    EditorTool tool,
    IconData icon,
    String label,
    Key key,
  })>[
    (
      tool: EditorTool.transform,
      icon: Icons.open_with,
      label: 'Transform',
      key: frameEditorTransformTool,
    ),
    (
      tool: EditorTool.cutout,
      icon: Icons.content_cut,
      label: 'Cutout',
      key: frameEditorCutoutTool,
    ),
    (
      tool: EditorTool.outline,
      icon: Icons.border_all,
      label: 'Outline',
      key: frameEditorOutlineTool,
    ),
    (
      tool: EditorTool.draw,
      icon: Icons.brush,
      label: 'Draw',
      key: frameEditorDrawTool,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final selected = _railTools.contains(session.tool)
        ? session.tool
        : EditorTool.cutout;
    return Material(
      color: context.colors.surfaceRaised,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.x4,
          vertical: AppSpacing.x3,
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < _railItems.length; i++) ...[
                if (i > 0) const SizedBox(width: AppSpacing.x2),
                _ToolChip(
                  toolKey: _railItems[i].key,
                  icon: _railItems[i].icon,
                  label: _railItems[i].label,
                  selected: selected == _railItems[i].tool,
                  onTap: () {
                    if (session.isPlaying) controller.stopPlayback();
                    controller.selectTool(_railItems[i].tool);
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolChip extends StatelessWidget {
  const _ToolChip({
    required this.toolKey,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Key toolKey;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = selected ? Colors.white : colors.ink;
    return Material(
      color: selected ? colors.accent : colors.surfaceRaised,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected ? colors.accent : colors.ink.withValues(alpha: 0.10),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.x3,
            vertical: AppSpacing.x2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: AppSpacing.x5, color: foreground),
              const SizedBox(width: AppSpacing.x1),
              Text(
                label,
                key: toolKey,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FrameWell extends StatelessWidget {
  const _FrameWell({
    required this.index,
    required this.selected,
    required this.onTap,
  });

  final int index;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = selected ? Colors.white : colors.ink;
    return Material(
      color: selected ? colors.accent : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.chip),
        side: BorderSide(
          color: selected ? colors.accent : colors.ink.withValues(alpha: 0.10),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: frameEditorFrameKey(index),
        onTap: onTap,
        child: SizedBox(
          width: AppSizes.minTouchTarget,
          height: AppSizes.minTouchTarget,
          child: Center(
            child: Text(
              '${index + 1}',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolPanel extends StatelessWidget {
  const _ToolPanel({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    switch (session.tool) {
      case EditorTool.transform:
        return _TransformPanel(session: session, controller: controller);
      case EditorTool.outline:
        return _OutlinePanel(session: session, controller: controller);
      case EditorTool.draw:
        return _DrawPanel(session: session, controller: controller);
      case EditorTool.cutout:
      case EditorTool.crop:
      case EditorTool.text:
      case EditorTool.image:
        return _CutoutPanel(session: session, controller: controller);
    }
  }
}

class _ImageChrome extends ConsumerWidget {
  const _ImageChrome({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = session.selectedImageSubjectId;
    final extras = session.project.imageSubjects;
    final hideShowLocked = session.isPlaying || session.isSaving;
    final selectedVisible = selected == null
        ? true
        : session.isExtraVisibleOnCurrentFrame(selected);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.x4,
        AppSpacing.x2,
        AppSpacing.x4,
        0,
      ),
      child: Wrap(
        spacing: AppSpacing.x3,
        runSpacing: AppSpacing.x2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            key: const Key('editorAddImageButton'),
            onPressed: session.isSegmenting
                ? null
                : () => _addImage(ref, controller),
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Add image'),
          ),
          for (var index = 0; index < extras.length; index++)
            _extraChip(
              subject: extras[index],
              index: index,
              selected: selected == extras[index].id,
            ),
          if (selected != null)
            OutlinedButton(
              key: const Key('editorRemoveImageButton'),
              onPressed: () => controller.removeImageSubject(selected),
              child: const Text('Remove'),
            ),
          if (selected != null && selectedVisible)
            OutlinedButton(
              key: frameEditorHideExtraOnFrameButton,
              onPressed: hideShowLocked
                  ? null
                  : () => controller.setExtraVisibleOnCurrentFrame(false),
              child: const Text('Hide on this frame'),
            ),
          if (selected != null && !selectedVisible)
            OutlinedButton(
              key: frameEditorShowExtraOnFrameButton,
              onPressed: hideShowLocked
                  ? null
                  : () => controller.setExtraVisibleOnCurrentFrame(true),
              child: const Text('Show on this frame'),
            ),
        ],
      ),
    );
  }

  Widget _extraChip({
    required ImageSubject subject,
    required int index,
    required bool selected,
  }) {
    final visible = session.isExtraVisibleOnCurrentFrame(subject.id);
    final chip = ChoiceChip(
      key: frameEditorExtraChip(subject.id),
      label: Text('Image ${index + 1}'),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => controller.selectImageSubject(subject.id),
    );
    return Opacity(opacity: visible ? 1.0 : 0.4, child: chip);
  }

  Future<void> _addImage(
    WidgetRef ref,
    AnimatedEditorController controller,
  ) async {
    final bytes = await ref.read(imagePickServiceProvider).pickImageBytes();
    if (bytes == null) return;
    await controller.addImageSubject(bytes);
  }
}

class _TransformPanel extends StatelessWidget {
  const _TransformPanel({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    final extraId = session.selectedImageSubjectId;
    if (extraId == null) {
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.x4),
        child: Text(
          'Add an image to move it.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
    }

    final extra = _extraById(session, extraId);
    final transform = extra?.subject.transform ?? const LayerTransform();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Flip and reset',
            style: Theme.of(context).textTheme.labelMedium,
          ),
          const SizedBox(height: AppSpacing.x3),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('editorFlipHorizontalButton'),
                  onPressed: () => controller.setSubjectTransform(
                    transform.copyWith(flipH: !transform.flipH),
                  ),
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Flip horizontal'),
                ),
              ),
              const SizedBox(width: AppSpacing.x3),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('editorFlipVerticalButton'),
                  onPressed: () => controller.setSubjectTransform(
                    transform.copyWith(flipV: !transform.flipV),
                  ),
                  icon: const Icon(Icons.swap_vert),
                  label: const Text('Flip vertical'),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.x3),
          OutlinedButton.icon(
            key: const Key('editorResetTransformButton'),
            onPressed: () =>
                controller.setSubjectTransform(const LayerTransform()),
            icon: const Icon(Icons.restart_alt),
            label: const Text('Reset'),
          ),
        ],
      ),
    );
  }
}

ImageSubjectView? _extraById(AnimatedEditorSession session, String id) {
  for (final extra in session.extraSubjects) {
    if (extra.subject.id == id) return extra;
  }
  return null;
}

class _DrawPanel extends StatelessWidget {
  const _DrawPanel({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    final isEraser = session.drawBrushKind == DrawBrushKind.eraser;
    final frame = session.project.frames[session.frameIndex];
    final hasStrokes = frame.drawStrokes.isNotEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Brush', style: Theme.of(context).textTheme.labelMedium),
          Wrap(
            spacing: AppSpacing.x2,
            children: [
              ChoiceChip(
                key: const Key('editorDrawBrushPen'),
                label: const Text('Pen'),
                selected: session.drawBrushKind == DrawBrushKind.pen,
                onSelected: (_) =>
                    controller.setDrawBrushKind(DrawBrushKind.pen),
              ),
              ChoiceChip(
                key: const Key('editorDrawBrushMarker'),
                label: const Text('Marker'),
                selected: session.drawBrushKind == DrawBrushKind.marker,
                onSelected: (_) =>
                    controller.setDrawBrushKind(DrawBrushKind.marker),
              ),
              ChoiceChip(
                key: const Key('editorDrawBrushEraser'),
                label: const Text('Eraser'),
                selected: isEraser,
                onSelected: (_) =>
                    controller.setDrawBrushKind(DrawBrushKind.eraser),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.x2),
          Text('Width', style: Theme.of(context).textTheme.labelMedium),
          Slider(
            key: const Key('editorDrawWidthSlider'),
            min: 2,
            max: 40,
            value: session.drawBrushWidth.clamp(2, 40),
            onChanged: controller.setDrawBrushWidth,
          ),
          if (!isEraser) ...[
            const SizedBox(height: AppSpacing.x2),
            Text('Color', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: AppSpacing.x2),
            _ColorSwatchRow(
              colorsArgb: _swatchPalette(context),
              selected: session.drawColorArgb,
              onSelected: controller.setDrawColor,
            ),
          ],
          const SizedBox(height: AppSpacing.x2),
          OutlinedButton.icon(
            key: const Key('editorClearDrawButton'),
            onPressed: hasStrokes ? () => controller.clearDrawStrokes() : null,
            icon: const Icon(Icons.layers_clear),
            label: const Text('Clear drawings'),
          ),
        ],
      ),
    );
  }
}

class _CutoutPanel extends StatelessWidget {
  const _CutoutPanel({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    final adjust = session.editingAdjust;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<BrushMode>(
            key: const Key('editorBrushModeSelector'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: BrushMode.erase,
                label: Text('Erase'),
                icon: Icon(Icons.auto_fix_high),
              ),
              ButtonSegment(
                value: BrushMode.restore,
                label: Text('Restore'),
                icon: Icon(Icons.restore),
              ),
            ],
            selected: {session.brushMode},
            onSelectionChanged: (selection) =>
                controller.setBrushMode(selection.first),
          ),
          const SizedBox(height: AppSpacing.x3),
          Text('Brush size', style: Theme.of(context).textTheme.labelMedium),
          Slider(
            key: const Key('editorBrushRadiusSlider'),
            min: 8,
            max: 96,
            value: session.brushRadius.clamp(8, 96),
            onChanged: controller.setBrushRadius,
          ),
          const SizedBox(height: AppSpacing.x2),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('editorAutoCutoutButton'),
                  onPressed: session.isSegmenting
                      ? null
                      : () => controller.rerunSegmentation(),
                  icon: session.isSegmenting
                      ? const SizedBox(
                          width: AppSpacing.x4,
                          height: AppSpacing.x4,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_fix_normal),
                  label: const Text('Auto cutout'),
                ),
              ),
              const SizedBox(width: AppSpacing.x3),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('editorClearCutoutButton'),
                  onPressed: () => controller.clearMask(),
                  icon: const Icon(Icons.layers_clear),
                  label: const Text('Clear'),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.x3),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: editorInvertMaskButton,
                  onPressed: () => controller.invertSelectedMask(),
                  icon: const Icon(Icons.invert_colors),
                  label: const Text('Invert'),
                ),
              ),
              const SizedBox(width: AppSpacing.x3),
              Expanded(
                child: OutlinedButton.icon(
                  key: editorFeatherMaskButton,
                  onPressed: () => controller.featherSelectedMask(),
                  icon: const Icon(Icons.blur_on),
                  label: const Text('Feather'),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.x3),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: frameEditorKeepComponentButton,
              onPressed: () => controller.setKeepComponentArmed(
                !session.keepComponentArmed,
              ),
              icon: const Icon(Icons.filter_center_focus),
              label: Text(
                session.keepComponentArmed
                    ? 'Tap the part to keep'
                    : 'Keep area',
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.x3),
          Text('Brightness', style: Theme.of(context).textTheme.labelMedium),
          Slider(
            key: editorAdjustBrightnessSlider,
            min: -1,
            max: 1,
            value: adjust.brightness.clamp(-1, 1),
            onChanged: (value) => controller.setSubjectAdjust(
              adjust.copyWith(brightness: value),
            ),
          ),
          Text('Contrast', style: Theme.of(context).textTheme.labelMedium),
          Slider(
            key: editorAdjustContrastSlider,
            min: 0,
            max: 2,
            value: adjust.contrast.clamp(0, 2),
            onChanged: (value) =>
                controller.setSubjectAdjust(adjust.copyWith(contrast: value)),
          ),
          Text('Saturation', style: Theme.of(context).textTheme.labelMedium),
          Slider(
            key: editorAdjustSaturationSlider,
            min: 0,
            max: 2,
            value: adjust.saturation.clamp(0, 2),
            onChanged: (value) => controller.setSubjectAdjust(
              adjust.copyWith(saturation: value),
            ),
          ),
        ],
      ),
    );
  }
}

class _OutlinePanel extends StatelessWidget {
  const _OutlinePanel({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    final outline = session.editingOutline;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Outline',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              Switch(
                key: const Key('editorOutlineEnabledSwitch'),
                value: outline.enabled,
                onChanged: (value) =>
                    controller.setOutline(outline.copyWith(enabled: value)),
              ),
            ],
          ),
          Text('Width', style: Theme.of(context).textTheme.labelMedium),
          Slider(
            key: const Key('editorOutlineWidthSlider'),
            min: 2,
            max: 24,
            value: outline.width.clamp(2, 24),
            onChanged: outline.enabled
                ? (value) =>
                      controller.setOutline(outline.copyWith(width: value))
                : null,
          ),
          const SizedBox(height: AppSpacing.x2),
          Text('Color', style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: AppSpacing.x2),
          _ColorSwatchRow(
            colorsArgb: _swatchPalette(context),
            selected: outline.colorArgb,
            onSelected: outline.enabled
                ? (argb) =>
                      controller.setOutline(outline.copyWith(colorArgb: argb))
                : null,
          ),
        ],
      ),
    );
  }
}

class _ColorSwatchRow extends StatelessWidget {
  const _ColorSwatchRow({
    required this.colorsArgb,
    required this.selected,
    required this.onSelected,
  });

  final List<int> colorsArgb;
  final int selected;
  final ValueChanged<int>? onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Wrap(
      children: [
        for (final argb in colorsArgb)
          Semantics(
            button: true,
            selected: argb == selected,
            label: 'Color',
            child: SizedBox(
              width: AppSizes.minTouchTarget,
              height: AppSizes.minTouchTarget,
              child: InkWell(
                key: Key('editorColorSwatch_${argb.toRadixString(16)}'),
                onTap: onSelected == null ? null : () => onSelected!(argb),
                child: Center(
                  child: Container(
                    width: AppSpacing.x8,
                    height: AppSpacing.x8,
                    decoration: BoxDecoration(
                      color: Color(argb),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: argb == selected ? colors.accent : colors.inkMuted,
                        width: argb == selected ? 3 : 1,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
