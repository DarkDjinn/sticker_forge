/// Frame-by-frame editor for animated stickers: transform, crop, cutout,
/// outline, text, draw, play/pause, and a timeline. Talks only through
/// [animatedEditorControllerProvider].
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/di.dart';
import '../../app/theme/tokens.dart';
import 'animated_editor_export_service.dart';
import 'animated_editor_state.dart';
import 'editor_project.dart';
import 'editor_screen.dart'
    show
        EditorDiscardChangesSheet,
        EditorSheetShell,
        editorAdjustBrightnessSlider,
        editorAdjustContrastSlider,
        editorAdjustSaturationSlider,
        editorAlignCenterButton,
        editorFeatherMaskButton,
        editorInvertMaskButton;
import 'editor_state.dart';
import 'mask_ops.dart' show BrushMode;
import 'playback_mode.dart';
import 'widgets/editor_color_picker.dart';
import 'widgets/export_size_meter.dart';
import 'widgets/frame_editor_canvas.dart';

const frameEditorTimeline = Key('frameEditorTimeline');
const frameEditorCloseButton = Key('frameEditorCloseButton');
const frameEditorSaveButton = Key('frameEditorSaveButton');
const frameEditorPlayButton = Key('frameEditorPlayButton');
const frameEditorCutoutTool = Key('frameEditorCutoutTool');
const frameEditorCropTool = Key('frameEditorCropTool');
const frameEditorPrimaryChip = Key('frameEditorPrimaryChip');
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
const frameEditorTextTool = Key('frameEditorTextTool');
const frameEditorAddTextButton = Key('frameEditorAddTextButton');
const frameEditorSaveFailureClose = Key('frameEditorSaveFailureClose');
const frameEditorSaveFailureRetry = Key('frameEditorSaveFailureRetry');

/// Shown when a save fails for a reason the export service did not name.
const String _genericSaveFailure =
    'Something went wrong while saving — try again';

Key frameEditorExtraChip(String id) => Key('frameEditorExtraChip_$id');

Key frameEditorFrameKey(int index) => Key('frameEditorFrame_$index');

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
    String? failure;
    try {
      await controller.save();
    } on AnimatedEditorExportException catch (error) {
      failure = error.message;
    } catch (_) {
      failure = _genericSaveFailure;
    }
    if (!mounted) return;
    if (failure != null) {
      final retry = await _showSaveFailure(failure);
      if (retry == true && mounted) await _saveAndPop(controller);
      return;
    }
    context.pop(true);
  }

  Future<bool?> _showSaveFailure(String message) {
    return showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => EditorSheetShell(
        title: 'This sticker did not save',
        children: [
          Text(message, style: Theme.of(sheetContext).textTheme.bodyMedium),
          const SizedBox(height: AppSpacing.x5),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  key: frameEditorSaveFailureClose,
                  onPressed: () => Navigator.of(sheetContext).pop(false),
                  child: const Text('Close'),
                ),
              ),
              const SizedBox(width: AppSpacing.x3),
              Expanded(
                child: FilledButton(
                  key: frameEditorSaveFailureRetry,
                  onPressed: () => Navigator.of(sheetContext).pop(true),
                  child: const Text('Try again'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Pops straight away on a clean session; otherwise asks first.
  Future<void> _handleClose(
    BuildContext context,
    AnimatedEditorSession session,
  ) async {
    if (!session.isDirty) {
      context.pop();
      return;
    }
    final discard = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => const EditorDiscardChangesSheet(),
    );
    if (discard == true && context.mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final args = widget.args;
    final session = widget.session;
    final controller = ref.read(
      animatedEditorControllerProvider(args).notifier,
    );
    final lastError = session.lastError;
    final sliderValues = _trimSliderValues;

    final transport = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _PlaybackChrome(session: session, controller: controller),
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
          resetEnabled: session.isTrimmed || _previewIsNarrowed,
          onChanged: _onTrimChanged,
          onChangeEnd: (values) => _onTrimChangeEnd(values, controller),
          onReset: () => _onResetTrim(controller),
        ),
      ],
    );
    final canvas = Column(
      key: const Key('frameEditorCanvasWorkspace'),
      children: [
        Expanded(
          child: Stack(
            children: [
              FrameEditorCanvas(args: args),
              if (session.isSegmenting) const _SegmentingOverlay(),
            ],
          ),
        ),
        Material(color: context.colors.surfaceRaised, child: transport),
      ],
    );
    final inspector = Material(
      key: const Key('frameEditorInspector'),
      color: context.colors.surfaceRaised,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ToolRail(session: session, controller: controller),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ImageChrome(session: session, controller: controller),
                  _ToolPanel(session: session, controller: controller),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return PopScope(
      canPop: !session.isDirty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleClose(context, session));
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            key: frameEditorCloseButton,
            tooltip: 'Close editor',
            icon: const Icon(Icons.close),
            onPressed: () => _handleClose(context, session),
          ),
          title: const Text('Edit frames'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.x3),
              child: FilledButton(
                key: frameEditorSaveButton,
                onPressed: (!session.isDirty || session.isSaving)
                    ? null
                    : () => _saveAndPop(controller),
                child: const Text('Save'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color: context.colors.surfaceRaised,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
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
                      IconButton(
                        key: frameEditorOnionSkinToggle,
                        tooltip: 'Onion skin',
                        isSelected: session.onionSkinEnabled,
                        icon: const Icon(Icons.layers_outlined),
                        selectedIcon: const Icon(Icons.layers),
                        onPressed: () => controller.setOnionSkinEnabled(
                          !session.onionSkinEnabled,
                        ),
                      ),
                      ExportSizeMeter(
                        encodedBytes: session.lastEncodedBytes,
                        maxBytes: ExportSizeMeter.animatedCap(),
                      ),
                    ],
                  ),
                ),
              ),
              if (lastError != null)
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.x2),
                  child: Text(lastError),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final sideInspector =
                        constraints.maxWidth >= AppLayout.editorBreakpoint ||
                        (constraints.maxWidth >= 700 &&
                            constraints.maxHeight < 500);
                    final textScale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    final minimumHeight = sideInspector
                        ? 420.0
                        : 620.0 + (textScale - 1).clamp(0, 2) * 90;
                    final workspace = sideInspector
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: canvas),
                              const VerticalDivider(width: 1),
                              SizedBox(
                                width: AppLayout.inspectorWidth,
                                child: inspector,
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              Expanded(flex: 5, child: canvas),
                              const Divider(height: 1),
                              Expanded(flex: 4, child: inspector),
                            ],
                          );
                    if (constraints.maxHeight < minimumHeight) {
                      return SingleChildScrollView(
                        child: SizedBox(
                          height: minimumHeight,
                          child: workspace,
                        ),
                      );
                    }
                    return workspace;
                  },
                ),
              ),
            ],
          ),
        ),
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
            width: 44,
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
            width: 44,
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
      height: 56 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.x4),
        child: Row(
          children: [
            IconButton(
              key: frameEditorPlayButton,
              tooltip: session.isPlaying ? 'Pause' : 'Play',
              icon: Icon(session.isPlaying ? Icons.pause : Icons.play_arrow),
              onPressed: controller.togglePlayback,
            ),
            const Text('Playback'),
            const SizedBox(width: AppSpacing.x2),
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
            const Text('Speed'),
            const SizedBox(width: AppSpacing.x2),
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
    EditorTool.crop,
    EditorTool.outline,
    EditorTool.text,
    EditorTool.draw,
  };

  static const _railItems =
      <({EditorTool tool, IconData icon, String label, Key key})>[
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
          tool: EditorTool.crop,
          icon: Icons.crop,
          label: 'Crop',
          key: frameEditorCropTool,
        ),
        (
          tool: EditorTool.outline,
          icon: Icons.border_all,
          label: 'Outline',
          key: frameEditorOutlineTool,
        ),
        (
          tool: EditorTool.text,
          icon: Icons.text_fields,
          label: 'Text',
          key: frameEditorTextTool,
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
    final tools = [
      for (final item in _railItems)
        _ToolChip(
          toolKey: item.key,
          icon: item.icon,
          label: item.label,
          selected: selected == item.tool,
          onTap: () {
            if (session.isPlaying) controller.stopPlayback();
            controller.selectTool(item.tool);
          },
        ),
    ];
    final wide = MediaQuery.sizeOf(context).width >= AppLayout.editorBreakpoint;
    return Material(
      color: context.colors.surfaceRaised,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.x4,
          vertical: AppSpacing.x3,
        ),
        child: wide
            ? Wrap(
                spacing: AppSpacing.x2,
                runSpacing: AppSpacing.x2,
                children: tools,
              )
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < tools.length; i++) ...[
                      if (i > 0) const SizedBox(width: AppSpacing.x2),
                      tools[i],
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
    return Semantics(
      selected: selected,
      child: OutlinedButton.icon(
        key: toolKey,
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: selected
              ? Theme.of(context).colorScheme.onPrimary
              : context.colors.ink,
          backgroundColor: selected ? context.colors.accent : null,
          side: BorderSide(
            color: selected
                ? context.colors.accent
                : context.colors.ink.withValues(alpha: 0.14),
          ),
        ),
        icon: Icon(icon, size: 20),
        label: Text(label),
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
    final foreground = selected
        ? Theme.of(context).colorScheme.onPrimary
        : colors.ink;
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
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: foreground),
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
      case EditorTool.crop:
        return _CropPanel(session: session, controller: controller);
      case EditorTool.outline:
        return _OutlinePanel(session: session, controller: controller);
      case EditorTool.draw:
        return _DrawPanel(session: session, controller: controller);
      case EditorTool.text:
        return _TextPanel(session: session, controller: controller);
      case EditorTool.cutout:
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
          ChoiceChip(
            key: frameEditorPrimaryChip,
            label: const Text('Animation'),
            selected: selected == null,
            showCheckmark: false,
            onSelected: (_) => controller.selectImageSubject(null),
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
    final transform = session.editingTransform;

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
          const SizedBox(height: AppSpacing.x3),
          Text('Align', style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: AppSpacing.x2),
          OutlinedButton.icon(
            key: editorAlignCenterButton,
            onPressed: () =>
                controller.alignSelectedSubject(SubjectAlign.center),
            icon: const Icon(Icons.center_focus_strong),
            label: const Text('Align center'),
          ),
          Wrap(
            children: [
              IconButton(
                tooltip: 'Align left',
                icon: const Icon(Icons.align_horizontal_left),
                onPressed: () =>
                    controller.alignSelectedSubject(SubjectAlign.left),
              ),
              IconButton(
                tooltip: 'Align right',
                icon: const Icon(Icons.align_horizontal_right),
                onPressed: () =>
                    controller.alignSelectedSubject(SubjectAlign.right),
              ),
              IconButton(
                tooltip: 'Align top',
                icon: const Icon(Icons.vertical_align_top),
                onPressed: () =>
                    controller.alignSelectedSubject(SubjectAlign.top),
              ),
              IconButton(
                tooltip: 'Align bottom',
                icon: const Icon(Icons.vertical_align_bottom),
                onPressed: () =>
                    controller.alignSelectedSubject(SubjectAlign.bottom),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CropPanel extends StatelessWidget {
  const _CropPanel({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    final hasCrop = session.editingCropRect != null;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Drag the corners to crop. Two fingers move the view.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.x3),
          OutlinedButton.icon(
            key: const Key('editorResetCropButton'),
            onPressed: hasCrop ? () => controller.setCropRect(null) : null,
            icon: const Icon(Icons.restart_alt),
            label: const Text('Reset crop'),
          ),
        ],
      ),
    );
  }
}

class _DrawPanel extends StatelessWidget {
  const _DrawPanel({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    final isEraser = session.drawBrushKind == DrawBrushKind.eraser;
    final hasStrokes = session.drawStrokes.isNotEmpty;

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
              onPressed: () =>
                  controller.setKeepComponentArmed(!session.keepComponentArmed),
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
            onChanged: (value) => controller.previewSubjectAdjust(
              adjust.copyWith(brightness: value),
            ),
            onChangeEnd: (_) => controller.endPreviewGesture(),
          ),
          Text('Contrast', style: Theme.of(context).textTheme.labelMedium),
          Slider(
            key: editorAdjustContrastSlider,
            min: 0,
            max: 2,
            value: adjust.contrast.clamp(0, 2),
            onChanged: (value) => controller.previewSubjectAdjust(
              adjust.copyWith(contrast: value),
            ),
            onChangeEnd: (_) => controller.endPreviewGesture(),
          ),
          Text('Saturation', style: Theme.of(context).textTheme.labelMedium),
          Slider(
            key: editorAdjustSaturationSlider,
            min: 0,
            max: 2,
            value: adjust.saturation.clamp(0, 2),
            onChanged: (value) => controller.previewSubjectAdjust(
              adjust.copyWith(saturation: value),
            ),
            onChangeEnd: (_) => controller.endPreviewGesture(),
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
                      controller.previewOutline(outline.copyWith(width: value))
                : null,
            onChangeEnd: outline.enabled
                ? (_) => controller.endPreviewGesture()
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
    this.trailing,
  });

  final List<int> colorsArgb;
  final int selected;
  final ValueChanged<int>? onSelected;
  final Widget? trailing;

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
                        color: argb == selected
                            ? colors.accent
                            : colors.inkMuted,
                        width: argb == selected ? 3 : 1,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ?trailing,
      ],
    );
  }
}

const List<({TextBackgroundKind kind, String key, String label})>
_textBackgroundOptions = [
  (
    kind: TextBackgroundKind.none,
    key: 'frameEditorTextBackgroundNone',
    label: 'None',
  ),
  (
    kind: TextBackgroundKind.white,
    key: 'frameEditorTextBackgroundWhite',
    label: 'White',
  ),
  (
    kind: TextBackgroundKind.dark,
    key: 'frameEditorTextBackgroundDark',
    label: 'Dark',
  ),
  (
    kind: TextBackgroundKind.textColor,
    key: 'frameEditorTextBackgroundTextColor',
    label: 'Text color',
  ),
  (
    kind: TextBackgroundKind.custom,
    key: 'frameEditorTextBackgroundCustom',
    label: 'Custom',
  ),
];

class _TextPanel extends StatelessWidget {
  const _TextPanel({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  TextLayer? _selectedLayer() {
    final id = session.selectedTextLayerId;
    if (id == null) return null;
    for (final layer in session.textLayers) {
      if (layer.id == id) return layer;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final layer = _selectedLayer();
    final addLocked = session.isPlaying || session.isSaving;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton.icon(
            key: frameEditorAddTextButton,
            onPressed: addLocked ? null : () => controller.addTextLayer(),
            icon: const Icon(Icons.text_fields),
            label: const Text('Add text'),
          ),
          const SizedBox(height: AppSpacing.x3),
          if (layer == null)
            Text(
              'Select a text layer on the canvas to edit it',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: context.colors.inkMuted),
            )
          else
            _TextLayerEditor(layer: layer, controller: controller),
        ],
      ),
    );
  }
}

class _TextLayerEditor extends StatelessWidget {
  const _TextLayerEditor({required this.layer, required this.controller});

  final TextLayer layer;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    final hasStroke = layer.strokeColorArgb != null && layer.strokeWidth > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(layer.text, overflow: TextOverflow.ellipsis)),
            IconButton(
              key: const Key('frameEditorEditTextButton'),
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit text',
              onPressed: () => _editText(context),
            ),
            IconButton(
              key: const Key('frameEditorDeleteTextButton'),
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete layer',
              onPressed: () => controller.removeTextLayer(layer.id),
            ),
          ],
        ),
        Text('Font', style: Theme.of(context).textTheme.labelMedium),
        Wrap(
          spacing: AppSpacing.x2,
          children: [
            for (final family in EditorFonts.families)
              ChoiceChip(
                key: Key('frameEditorFontChoice_$family'),
                label: Text(family),
                selected: layer.fontFamily == family,
                onSelected: (_) => controller.updateTextLayer(
                  layer.copyWith(fontFamily: family),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.x2),
        Text('Color', style: Theme.of(context).textTheme.labelMedium),
        _ColorSwatchRow(
          colorsArgb: _swatchPalette(context),
          selected: layer.colorArgb,
          onSelected: (argb) =>
              controller.updateTextLayer(layer.copyWith(colorArgb: argb)),
          trailing: EditorColorPickerButton(
            key: const Key('frameEditorTextFillColorPicker'),
            colorArgb: layer.colorArgb,
            onPicked: (argb) =>
                controller.updateTextLayer(layer.copyWith(colorArgb: argb)),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                'Stroke',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            Switch(
              key: const Key('frameEditorStrokeSwitch'),
              value: hasStroke,
              onChanged: (value) => controller.updateTextLayer(
                layer.copyWith(
                  strokeColorArgb: () => value ? 0xFF000000 : null,
                  strokeWidth: value ? 4.0 : 0.0,
                ),
              ),
            ),
          ],
        ),
        if (hasStroke)
          _ColorSwatchRow(
            colorsArgb: _swatchPalette(context),
            selected: layer.strokeColorArgb!,
            onSelected: (argb) => controller.updateTextLayer(
              layer.copyWith(strokeColorArgb: () => argb),
            ),
            trailing: EditorColorPickerButton(
              colorArgb: layer.strokeColorArgb!,
              onPicked: (argb) => controller.updateTextLayer(
                layer.copyWith(strokeColorArgb: () => argb),
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.x2),
        Text('Background', style: Theme.of(context).textTheme.labelMedium),
        Wrap(
          spacing: AppSpacing.x2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final option in _textBackgroundOptions)
              ChoiceChip(
                key: Key(option.key),
                label: Text(option.label),
                selected: layer.backgroundKind == option.kind,
                onSelected: (_) => controller.updateTextLayer(
                  layer.copyWith(backgroundKind: option.kind),
                ),
              ),
            EditorColorPickerButton(
              colorArgb: layer.backgroundArgb,
              onPicked: (argb) => controller.updateTextLayer(
                layer.copyWith(
                  backgroundKind: TextBackgroundKind.custom,
                  backgroundArgb: argb,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _editText(BuildContext context) async {
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _TextEditDialog(initialText: layer.text),
    );
    if (result != null) {
      controller.updateTextLayer(layer.copyWith(text: result));
    }
  }
}

class _TextEditDialog extends StatefulWidget {
  const _TextEditDialog({required this.initialText});

  final String initialText;

  @override
  State<_TextEditDialog> createState() => _TextEditDialogState();
}

class _TextEditDialogState extends State<_TextEditDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Edit text'),
      content: TextField(
        key: const Key('frameEditorTextLayerField'),
        controller: _controller,
        autofocus: true,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
