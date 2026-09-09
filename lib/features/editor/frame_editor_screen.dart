/// Frame-by-frame editor for animated stickers: transform (extras), cutout,
/// outline, draw, play/pause, and a timeline. Talks only through
/// [animatedEditorControllerProvider].
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
import 'widgets/frame_editor_canvas.dart';

const frameEditorTimeline = Key('frameEditorTimeline');
const frameEditorSaveButton = Key('frameEditorSaveButton');
const frameEditorPlayButton = Key('frameEditorPlayButton');
const frameEditorCutoutTool = Key('frameEditorCutoutTool');
const frameEditorOutlineTool = Key('frameEditorOutlineTool');
const frameEditorDrawTool = Key('frameEditorDrawTool');
const frameEditorTransformTool = Key('frameEditorTransformTool');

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

class _FrameEditorScaffold extends ConsumerWidget {
  const _FrameEditorScaffold({required this.args, required this.session});

  final AnimatedEditorArgs args;
  final AnimatedEditorSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(animatedEditorControllerProvider(args).notifier);
    final lastError = session.lastError;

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
            icon: const Icon(Icons.undo),
            tooltip: 'Undo',
            onPressed: session.canUndo ? controller.undo : null,
          ),
          IconButton(
            icon: const Icon(Icons.redo),
            tooltip: 'Redo',
            onPressed: session.canRedo ? controller.redo : null,
          ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.x2),
            child: TextButton(
              key: frameEditorSaveButton,
              onPressed: (!session.isDirty || session.isSaving)
                  ? null
                  : () => controller.save(),
              child: const Text('Save'),
            ),
          ),
        ],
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
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Timeline(session: session, controller: controller),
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

class _Timeline extends StatelessWidget {
  const _Timeline({required this.session, required this.controller});

  final AnimatedEditorSession session;
  final AnimatedEditorController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final frameCount = session.project.frames.length;
    return SizedBox(
      key: frameEditorTimeline,
      height: AppSizes.minTouchTarget + AppSpacing.x2,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.x4),
        itemCount: frameCount,
        separatorBuilder: (context, index) =>
            const SizedBox(width: AppSpacing.x2),
        itemBuilder: (context, index) {
          final selected = index == session.frameIndex;
          return ChoiceChip(
            key: frameEditorFrameKey(index),
            label: Text('${index + 1}'),
            selected: selected,
            showCheckmark: false,
            side: BorderSide(
              color: selected ? colors.accent : colors.inkMuted,
              width: selected ? 2 : 1,
            ),
            onSelected: (_) {
              if (session.isPlaying) controller.stopPlayback();
              controller.selectFrame(index);
            },
          );
        },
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

  @override
  Widget build(BuildContext context) {
    final selected = _railTools.contains(session.tool)
        ? session.tool
        : EditorTool.cutout;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.x4,
        vertical: AppSpacing.x3,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SegmentedButton<EditorTool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: EditorTool.transform,
              label: Text('Transform', key: frameEditorTransformTool),
              icon: Icon(Icons.open_with),
            ),
            ButtonSegment(
              value: EditorTool.cutout,
              label: Text('Cutout', key: frameEditorCutoutTool),
              icon: Icon(Icons.content_cut),
            ),
            ButtonSegment(
              value: EditorTool.outline,
              label: Text('Outline', key: frameEditorOutlineTool),
              icon: Icon(Icons.border_all),
            ),
            ButtonSegment(
              value: EditorTool.draw,
              label: Text('Draw', key: frameEditorDrawTool),
              icon: Icon(Icons.brush),
            ),
          ],
          selected: {selected},
          onSelectionChanged: (selection) {
            if (session.isPlaying) controller.stopPlayback();
            controller.selectTool(selection.first);
          },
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

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.x4,
        AppSpacing.x2,
        AppSpacing.x4,
        0,
      ),
      child: Row(
        children: [
          OutlinedButton.icon(
            key: const Key('editorAddImageButton'),
            onPressed: session.isSegmenting
                ? null
                : () => _addImage(ref, controller),
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Add image'),
          ),
          if (selected != null) ...[
            const SizedBox(width: AppSpacing.x3),
            OutlinedButton(
              key: const Key('editorRemoveImageButton'),
              onPressed: () => controller.removeImageSubject(selected),
              child: const Text('Remove'),
            ),
          ],
        ],
      ),
    );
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
