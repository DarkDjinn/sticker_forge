/// The sticker editor screen: tool rail, per-tool panels, and the save flow.
/// Filled in M5 round 3 (T8; the canvas widget itself is T7's
/// lib/features/editor/widgets/editor_canvas.dart).
///
/// Navigation contract (see router.dart):
/// - New sticker: pack detail picks image bytes, mints a draft sticker uuid,
///   then pushNamed('stickerEditor', pathParameters: {'id': packId,
///   'stickerId': draftId}, extra: pickedBytes).
/// - Re-edit: same route with the existing sticker id and extra == null
///   (the controller loads projectJson).
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/di.dart';
import '../../app/theme/tokens.dart';
import '../../common/widgets/chat_sticker_preview.dart';
import '../../common/widgets/stored_image.dart';
import '../../domain/models.dart';
import 'editor_export_service.dart';
import 'editor_layer_summary.dart';
import 'editor_project.dart';
import 'editor_state.dart';
import 'mask_ops.dart' show BrushMode;
import 'widgets/editor_canvas.dart';
import 'widgets/editor_color_picker.dart';
import 'widgets/export_size_meter.dart';

const editorLayersButton = Key('editorLayersButton');
const editorLayersSheet = Key('editorLayersSheet');
const editorChatPreviewButton = Key('editorChatPreviewButton');
const editorDuplicateLayerButton = Key('editorDuplicateLayerButton');
const editorAlignCenterButton = Key('editorAlignCenterButton');
const editorAdjustBrightnessSlider = Key('editorAdjustBrightnessSlider');
const editorAdjustContrastSlider = Key('editorAdjustContrastSlider');
const editorAdjustSaturationSlider = Key('editorAdjustSaturationSlider');
const editorInvertMaskButton = Key('editorInvertMaskButton');
const editorFeatherMaskButton = Key('editorFeatherMaskButton');
const editorKeepComponentButton = Key('editorKeepComponentButton');

/// Tool panel height as a fraction of the body's available height, clamped
/// between [_minToolPanelHeight] and [_maxToolPanelHeight]. Tall viewports
/// hit the max (the old fixed height, so no visual change there); short or
/// narrow viewports shrink the panel instead of squeezing the canvas.
const double _toolPanelHeightFraction = 0.28;
const double _minToolPanelHeight = 180.0;
const double _maxToolPanelHeight = 232.0;

/// A neutral swatch set shared by the outline and text color rows: white,
/// black, then a few theme accents so choices stay on-brand.
List<int> _swatchPalette(BuildContext context) {
  final colors = context.colors;
  return <int>[
    0xFFFFFFFF,
    0xFF000000,
    colors.ink.toARGB32(),
    colors.accent.toARGB32(),
    colors.pop.toARGB32(),
    colors.success.toARGB32(),
  ];
}

/// Whether the on-device segmentation engine is usable at all, independent
/// of any particular editor session — drives whether 'Auto cutout' shows.
final _segmentationAvailabilityProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(segmentationServiceProvider).isAvailable,
);

class EditorScreen extends ConsumerWidget {
  const EditorScreen({
    super.key,
    required this.packIdentifier,
    required this.stickerId,
    this.initialImageBytes,
  });

  final String packIdentifier;
  final String stickerId;
  final Uint8List? initialImageBytes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final args = EditorArgs(
      packIdentifier: packIdentifier,
      stickerId: stickerId,
      initialImageBytes: initialImageBytes,
    );
    final sessionAsync = ref.watch(editorControllerProvider(args));

    return sessionAsync.when(
      loading: () => const _LoadingScaffold(),
      error: (error, stackTrace) =>
          _ErrorScaffold(message: _sessionErrorMessage(error)),
      data: (session) => _EditorScaffold(args: args, session: session),
    );
  }
}

String _sessionErrorMessage(Object error) {
  if (error is StateError) return error.message;
  return "This sticker couldn't be opened";
}

class _LoadingScaffold extends StatelessWidget {
  const _LoadingScaffold();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}

class _ErrorScaffold extends StatelessWidget {
  const _ErrorScaffold({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => context.pop(),
        ),
      ),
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

/// The loaded editor: a quiet header, contextual canvas toolbar, and a
/// responsive inspector. Tool panels keep their independent scroll position.
class _EditorScaffold extends ConsumerStatefulWidget {
  const _EditorScaffold({required this.args, required this.session});

  final EditorArgs args;
  final EditorSession session;

  @override
  ConsumerState<_EditorScaffold> createState() => _EditorScaffoldState();
}

class _EditorScaffoldState extends ConsumerState<_EditorScaffold> {
  bool _chatPreview = false;
  bool _chatPreviewDark = false;

  @override
  Widget build(BuildContext context) {
    final args = widget.args;
    final session = widget.session;
    final controller = ref.read(editorControllerProvider(args).notifier);

    Widget canvas = EditorCanvas(args: args);
    if (_chatPreview) {
      canvas = ChatStickerPreview(
        dark: _chatPreviewDark,
        onDarkChanged: (value) => setState(() => _chatPreviewDark = value),
        child: canvas,
      );
    }

    // Same dirty-close guard as the frame editor: a system back gesture on
    // a dirty session routes through the discard sheet instead of popping.
    return PopScope(
      canPop: !session.isDirty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleClose(context, session));
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            key: const Key('editorCloseButton'),
            icon: const Icon(Icons.close),
            tooltip: 'Close editor',
            onPressed: () => _handleClose(context, session),
          ),
          title: const Text('Edit sticker'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.x2),
              child: _SaveButton(args: args),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final sideInspector =
                  constraints.maxWidth >= AppLayout.editorBreakpoint ||
                  (constraints.maxWidth >= 700 && constraints.maxHeight < 500);
              final panelHeight =
                  (constraints.maxHeight * _toolPanelHeightFraction).clamp(
                    _minToolPanelHeight,
                    _maxToolPanelHeight,
                  );
              Widget workspace = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Material(
                    color: context.colors.surfaceRaised,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.x3,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            key: editorLayersButton,
                            icon: const Icon(Icons.layers_outlined),
                            tooltip: 'Layers',
                            onPressed: () =>
                                _showLayersSheet(context, controller),
                          ),
                          IconButton(
                            key: editorChatPreviewButton,
                            icon: Icon(
                              _chatPreview
                                  ? Icons.chat_bubble
                                  : Icons.chat_bubble_outline,
                            ),
                            tooltip: 'Chat preview',
                            onPressed: () =>
                                setState(() => _chatPreview = !_chatPreview),
                          ),
                          IconButton(
                            key: const Key('editorUndoButton'),
                            icon: const Icon(Icons.undo),
                            tooltip: 'Undo',
                            onPressed: session.canUndo
                                ? () => controller.undo()
                                : null,
                          ),
                          IconButton(
                            key: const Key('editorRedoButton'),
                            icon: const Icon(Icons.redo),
                            tooltip: 'Redo',
                            onPressed: session.canRedo
                                ? () => controller.redo()
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ),
                  _ImageChrome(args: args, session: session),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.x4,
                      vertical: AppSpacing.x2,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Pinch to zoom · Drag to position',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        ExportSizeMeter(
                          encodedBytes: session.lastEncodedBytes,
                          maxBytes: ExportSizeMeter.stillCap(),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.x4),
                      child: Stack(
                        children: [
                          canvas,
                          if (session.isSegmenting) const _SegmentingOverlay(),
                        ],
                      ),
                    ),
                  ),
                ],
              );
              final inspector = Material(
                key: sideInspector ? const Key('editorSideInspector') : null,
                color: context.colors.surfaceRaised,
                child: Column(
                  mainAxisSize: sideInspector
                      ? MainAxisSize.max
                      : MainAxisSize.min,
                  children: [
                    _ToolRail(
                      tool: session.tool,
                      onSelect: controller.selectTool,
                      expanded: sideInspector,
                    ),
                    const Divider(height: 1),
                    if (sideInspector)
                      Expanded(
                        child: _ToolPanel(args: args, session: session),
                      )
                    else
                      SizedBox(
                        key: const Key('editorToolPanelHeightBox'),
                        height: panelHeight,
                        child: _ToolPanel(args: args, session: session),
                      ),
                  ],
                ),
              );
              if (sideInspector) {
                return Row(
                  children: [
                    Expanded(child: workspace),
                    const VerticalDivider(width: 1),
                    SizedBox(width: AppLayout.inspectorWidth, child: inspector),
                  ],
                );
              }
              // Preserve a usable canvas on short windows: the entire mobile
              // workspace can scroll instead of handing a negative height to it.
              final minHeight = panelHeight + 380;
              if (constraints.maxHeight < minHeight) {
                return SingleChildScrollView(
                  child: SizedBox(
                    height: minHeight,
                    child: Column(
                      children: [
                        Expanded(child: workspace),
                        inspector,
                      ],
                    ),
                  ),
                );
              }
              return Column(
                children: [
                  Expanded(child: workspace),
                  inspector,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _showLayersSheet(
    BuildContext context,
    EditorController controller,
  ) {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => _LayersSheet(
        key: editorLayersSheet,
        args: widget.args,
        controller: controller,
      ),
    );
  }

  Future<void> _handleClose(BuildContext context, EditorSession session) async {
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

// --- Tool rail --------------------------------------------------------------

class _ToolRail extends StatelessWidget {
  const _ToolRail({
    required this.tool,
    required this.onSelect,
    this.expanded = false,
  });

  final bool expanded;

  final EditorTool tool;
  final ValueChanged<EditorTool> onSelect;

  static const _tools = <({EditorTool tool, String label, IconData icon})>[
    (tool: EditorTool.transform, label: 'Transform', icon: Icons.open_with),
    (tool: EditorTool.cutout, label: 'Cutout', icon: Icons.content_cut),
    (tool: EditorTool.crop, label: 'Crop', icon: Icons.crop),
    (tool: EditorTool.outline, label: 'Outline', icon: Icons.border_all),
    (tool: EditorTool.text, label: 'Text', icon: Icons.text_fields),
    (tool: EditorTool.draw, label: 'Draw', icon: Icons.brush_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final tools = [
      for (final item in _tools)
        _ToolChip(
          label: item.label,
          icon: item.icon,
          selected: tool == item.tool,
          onTap: () {
            if (tool != item.tool) onSelect(item.tool);
          },
        ),
    ];
    return Padding(
      key: const Key('editorToolRail'),
      padding: const EdgeInsets.all(AppSpacing.x2),
      child: expanded
          ? Wrap(
              spacing: AppSpacing.x1,
              runSpacing: AppSpacing.x1,
              children: tools,
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in tools)
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.x1),
                      child: item,
                    ),
                ],
              ),
            ),
    );
  }
}

/// A keyboard-focusable tool with a clear selected state.
class _ToolChip extends StatelessWidget {
  const _ToolChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = selected
        ? Theme.of(context).colorScheme.onPrimary
        : colors.ink;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? colors.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppSizes.minTouchTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.x3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: AppSpacing.x5, color: foreground),
                  const SizedBox(width: AppSpacing.x2),
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: foreground),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dispatches to the panel for the active tool; each panel fills the height
/// its parent hands it (see [_EditorScaffold.build]), so switching tools
/// never moves the canvas.
class _ToolPanel extends StatelessWidget {
  const _ToolPanel({required this.args, required this.session});

  final EditorArgs args;
  final EditorSession session;

  @override
  Widget build(BuildContext context) {
    switch (session.tool) {
      case EditorTool.cutout:
        return _CutoutPanel(args: args, session: session);
      case EditorTool.crop:
        return _CropPanel(args: args, session: session);
      case EditorTool.transform:
        return _TransformPanel(args: args, session: session);
      case EditorTool.outline:
        return _OutlinePanel(args: args, session: session);
      case EditorTool.text:
        return _TextPanel(args: args, session: session);
      case EditorTool.draw:
        return _DrawPanel(args: args, session: session);
      case EditorTool.image:
        return const SizedBox.shrink();
    }
  }
}

// --- Cutout panel ------------------------------------------------------------

/// Stateful only to hold the segmentation-failure banner: [EditorController
/// .takeLastError] clears on read, so it must be captured into local state
/// exactly once when segmentation finishes, not re-read on every rebuild.
class _CutoutPanel extends ConsumerStatefulWidget {
  const _CutoutPanel({required this.args, required this.session});

  final EditorArgs args;
  final EditorSession session;

  @override
  ConsumerState<_CutoutPanel> createState() => _CutoutPanelState();
}

class _CutoutPanelState extends ConsumerState<_CutoutPanel> {
  String? _bannerError;
  late bool _wasSegmenting;

  @override
  void initState() {
    super.initState();
    _wasSegmenting = widget.session.isSegmenting;
    // Covers mounting after a segmentation run already finished while this
    // panel was not on screen (its error is still waiting to be read).
    _maybeCaptureError();
  }

  @override
  void didUpdateWidget(_CutoutPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final isSegmenting = widget.session.isSegmenting;
    if (_wasSegmenting && !isSegmenting) _maybeCaptureError();
    _wasSegmenting = isSegmenting;
  }

  void _maybeCaptureError() {
    if (widget.session.isSegmenting) return;
    final error = ref
        .read(editorControllerProvider(widget.args).notifier)
        .takeLastError();
    if (error != null && mounted) setState(() => _bannerError = error);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final controller = ref.read(editorControllerProvider(widget.args).notifier);
    final segmentationAvailable =
        ref.watch(_segmentationAvailabilityProvider).value ?? false;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_bannerError != null) ...[
            _InlineBanner(
              message: _bannerError!,
              onDismiss: () => setState(() => _bannerError = null),
            ),
            const SizedBox(height: AppSpacing.x3),
          ],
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
              if (segmentationAvailable)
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
              if (segmentationAvailable) const SizedBox(width: AppSpacing.x3),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('editorClearCutoutButton'),
                  onPressed: () => controller.clearMask(),
                  icon: const Icon(Icons.layers_clear),
                  label: const Text('Clear cutout'),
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
          OutlinedButton.icon(
            key: editorKeepComponentButton,
            onPressed: () =>
                controller.setKeepComponentArmed(!session.keepComponentArmed),
            icon: const Icon(Icons.filter_center_focus),
            label: Text(
              session.keepComponentArmed ? 'Tap the part to keep' : 'Keep area',
            ),
          ),
        ],
      ),
    );
  }
}

class _InlineBanner extends StatelessWidget {
  const _InlineBanner({required this.message, this.onDismiss});

  final String message;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Material(
      color: colors.surfaceRaised,
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.x3),
        child: Row(
          children: [
            Icon(Icons.info_outline, color: colors.inkMuted),
            const SizedBox(width: AppSpacing.x3),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            if (onDismiss != null)
              IconButton(
                icon: const Icon(Icons.close),
                iconSize: AppSpacing.x4,
                tooltip: 'Dismiss',
                onPressed: onDismiss,
              ),
          ],
        ),
      ),
    );
  }
}

// --- Crop panel ---------------------------------------------------------------

class _CropPanel extends ConsumerWidget {
  const _CropPanel({required this.args, required this.session});

  final EditorArgs args;
  final EditorSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(editorControllerProvider(args).notifier);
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

// --- Transform panel ---------------------------------------------------------

class _TransformPanel extends ConsumerWidget {
  const _TransformPanel({required this.args, required this.session});

  final EditorArgs args;
  final EditorSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(editorControllerProvider(args).notifier);
    final transform = session.editingTransform;
    final adjust = session.editingAdjust;
    final canDuplicate =
        session.selectedImageSubjectId != null ||
        session.selectedTextLayerId != null;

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
          const SizedBox(height: AppSpacing.x2),
          // Each drag previews live and lands as a single undo entry — see
          // EditorController.previewSubjectAdjust.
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
          const SizedBox(height: AppSpacing.x2),
          OutlinedButton.icon(
            key: editorDuplicateLayerButton,
            onPressed: canDuplicate
                ? () => controller.duplicateSelectedLayer()
                : null,
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Duplicate'),
          ),
        ],
      ),
    );
  }
}

// --- Outline panel ------------------------------------------------------------

class _OutlinePanel extends ConsumerWidget {
  const _OutlinePanel({required this.args, required this.session});

  final EditorArgs args;
  final EditorSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(editorControllerProvider(args).notifier);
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
            onChangeEnd: (_) => controller.endPreviewGesture(),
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
            trailing: EditorColorPickerButton(
              colorArgb: outline.colorArgb,
              onPicked: (argb) =>
                  controller.setOutline(outline.copyWith(colorArgb: argb)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of tappable color circles, each meeting [AppSizes.minTouchTarget]
/// even though the visible swatch is smaller.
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

// --- Extra-image chrome (above the tool rail) --------------------------------

class _ImageChrome extends ConsumerWidget {
  const _ImageChrome({required this.args, required this.session});

  final EditorArgs args;
  final EditorSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(editorControllerProvider(args).notifier);
    final selected = session.selectedImageSubjectId;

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

  Future<void> _addImage(WidgetRef ref, EditorController controller) async {
    final bytes = await ref.read(imagePickServiceProvider).pickImageBytes();
    if (bytes == null) return;
    await controller.addImageSubject(bytes);
  }
}

const List<({TextBackgroundKind kind, String key, String label})>
_textBackgroundOptions = [
  (
    kind: TextBackgroundKind.none,
    key: 'editorTextBackgroundNone',
    label: 'None',
  ),
  (
    kind: TextBackgroundKind.white,
    key: 'editorTextBackgroundWhite',
    label: 'White',
  ),
  (
    kind: TextBackgroundKind.dark,
    key: 'editorTextBackgroundDark',
    label: 'Dark',
  ),
  (
    kind: TextBackgroundKind.textColor,
    key: 'editorTextBackgroundTextColor',
    label: 'Text color',
  ),
  (
    kind: TextBackgroundKind.custom,
    key: 'editorTextBackgroundCustom',
    label: 'Custom',
  ),
];

// --- Text panel ---------------------------------------------------------------

class _TextPanel extends ConsumerWidget {
  const _TextPanel({required this.args, required this.session});

  final EditorArgs args;
  final EditorSession session;

  TextLayer? _selectedLayer() {
    final id = session.selectedTextLayerId;
    if (id == null) return null;
    for (final layer in session.project.textLayers) {
      if (layer.id == id) return layer;
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(editorControllerProvider(args).notifier);
    final layer = _selectedLayer();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton.icon(
            key: const Key('editorAddTextButton'),
            onPressed: () => controller.addTextLayer(),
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
            _TextLayerEditor(args: args, layer: layer),
        ],
      ),
    );
  }
}

class _TextLayerEditor extends ConsumerWidget {
  const _TextLayerEditor({required this.args, required this.layer});

  final EditorArgs args;
  final TextLayer layer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(editorControllerProvider(args).notifier);
    final hasStroke = layer.strokeColorArgb != null && layer.strokeWidth > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(layer.text, overflow: TextOverflow.ellipsis)),
            IconButton(
              key: const Key('editorEditTextButton'),
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit text',
              onPressed: () => _editText(context, controller),
            ),
            IconButton(
              key: const Key('editorDeleteTextButton'),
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
                key: Key('editorFontChoice_$family'),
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
            key: const Key('editorTextFillColorPicker'),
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
              key: const Key('editorStrokeSwitch'),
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

  Future<void> _editText(
    BuildContext context,
    EditorController controller,
  ) async {
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _TextEditDialog(initialText: layer.text),
    );
    if (result != null) {
      controller.updateTextLayer(layer.copyWith(text: result));
    }
  }
}

/// Tap-to-edit dialog for a text layer's contents; a dedicated
/// [StatefulWidget] so its [TextEditingController] is disposed with the
/// dialog rather than leaking on every open.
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
      title: const Text('Edit text'),
      content: TextField(
        key: const Key('editorTextLayerField'),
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

// --- Draw panel ---------------------------------------------------------------

class _DrawPanel extends ConsumerWidget {
  const _DrawPanel({required this.args, required this.session});

  final EditorArgs args;
  final EditorSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(editorControllerProvider(args).notifier);
    final isEraser = session.drawBrushKind == DrawBrushKind.eraser;
    final hasStrokes = session.project.drawStrokes.isNotEmpty;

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
              trailing: EditorColorPickerButton(
                colorArgb: session.drawColorArgb,
                onPicked: controller.setDrawColor,
              ),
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

// --- Save flow ---------------------------------------------------------------

class _SaveButton extends ConsumerStatefulWidget {
  const _SaveButton({required this.args});

  final EditorArgs args;

  @override
  ConsumerState<_SaveButton> createState() => _SaveButtonState();
}

class _SaveButtonState extends ConsumerState<_SaveButton> {
  /// Guards a save already in flight against a second tap landing before it
  /// resolves — same pattern as pack_detail_screen's `_sending`. Not
  /// surfaced through `setState`: the modal progress dialog already tells
  /// the user something is happening.
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      key: const Key('editorSaveButton'),
      onPressed: _handleTap,
      child: const Text('Save'),
    );
  }

  Future<void> _handleTap() async {
    if (_saving) return;
    _saving = true;
    try {
      await _save();
    } finally {
      _saving = false;
    }
  }

  Future<void> _save() async {
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => const _SavingDialog(),
      ),
    );

    final controller = ref.read(editorControllerProvider(widget.args).notifier);
    EditorExportException? failure;
    Sticker? saved;
    try {
      final project = await controller.persistWorkingState();
      saved = await ref
          .read(editorExportServiceProvider)
          .renderAndSave(
            packIdentifier: widget.args.packIdentifier,
            stickerId: widget.args.stickerId,
            project: project,
          );
    } on EditorExportException catch (error) {
      failure = error;
    } finally {
      if (navigator.mounted) navigator.pop();
    }

    if (!mounted) return;

    if (failure != null) {
      final retry = await _showSaveFailure(failure);
      if (retry == true && mounted) await _save();
      return;
    }

    final sticker = saved!;
    // Only now — file written and row upserted — is the session clean, so a
    // failed export above leaves Close asking to discard.
    controller.markSaved();
    controller.rememberEncodedBytes(await File(sticker.filePath).length());

    await _playPeelAnimation(sticker);

    if (!mounted) return;
    context.pop(true);
  }

  /// Plays the "peel off the sheet" celebration before the editor pops —
  /// skipped entirely under reduced motion. The overlay only ever exists
  /// here, on the success path, so a failed save can never strand it.
  Future<void> _playPeelAnimation(Sticker sticker) async {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) return;

    final overlayState = Overlay.of(context, rootOverlay: true);
    final completer = Completer<void>();
    final entry = OverlayEntry(
      builder: (context) => _PeelToSaveOverlay(
        sticker: sticker,
        onFinished: () {
          if (!completer.isCompleted) completer.complete();
        },
      ),
    );
    overlayState.insert(entry);
    try {
      await completer.future;
    } finally {
      entry.remove();
    }
  }

  Future<bool?> _showSaveFailure(EditorExportException failure) {
    return showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => EditorSheetShell(
        title: 'This sticker did not save',
        children: [
          Text(
            failure.message,
            style: Theme.of(sheetContext).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.x5),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  key: const Key('editorSaveFailureCloseButton'),
                  onPressed: () => Navigator.of(sheetContext).pop(false),
                  child: const Text('Close'),
                ),
              ),
              const SizedBox(width: AppSpacing.x3),
              Expanded(
                child: FilledButton(
                  key: const Key('editorSaveFailureRetryButton'),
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
}

class _SavingDialog extends StatelessWidget {
  const _SavingDialog();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.x5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: AppSpacing.x6,
                height: AppSpacing.x6,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: AppSpacing.x4),
              Flexible(
                child: Text(
                  'Saving sticker',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A brief "peel off the sticker sheet" celebration shown after a
/// successful save: the sticker lifts and rotates slightly (phase 1), then
/// flies down off-screen while shrinking and fading (phase 2). Fires
/// [onFinished] once, when phase 2 completes.
class _PeelToSaveOverlay extends StatefulWidget {
  const _PeelToSaveOverlay({required this.sticker, required this.onFinished});

  /// The row just written; its [Sticker.updatedAt] is the cache-busting
  /// version, without which the overlay would show the pre-save decode of
  /// the overwritten file (see [StoredImage]).
  final Sticker sticker;

  final VoidCallback onFinished;

  @override
  State<_PeelToSaveOverlay> createState() => _PeelToSaveOverlayState();
}

class _PeelToSaveOverlayState extends State<_PeelToSaveOverlay>
    with SingleTickerProviderStateMixin {
  static const _peelDuration = Duration(milliseconds: 180);
  static const _flyDuration = Duration(milliseconds: 270);
  static final double _peelWeight =
      _peelDuration.inMicroseconds /
      (_peelDuration + _flyDuration).inMicroseconds;

  late final AnimationController _controller;
  late final Animation<double> _scale;
  late final Animation<double> _rotationDegrees;
  late final Animation<double> _flyProgress;
  late final Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _peelDuration + _flyDuration,
    );

    _scale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(
          begin: 1.0,
          end: 1.06,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: _peelWeight,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.06,
          end: 0.7,
        ).chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 1 - _peelWeight,
      ),
    ]).animate(_controller);

    _rotationDegrees = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(
          begin: 0.0,
          end: -4.0,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: _peelWeight,
      ),
      TweenSequenceItem(tween: ConstantTween(-4.0), weight: 1 - _peelWeight),
    ]).animate(_controller);

    _flyProgress = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween(0.0), weight: _peelWeight),
      TweenSequenceItem(
        tween: Tween(
          begin: 0.0,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 1 - _peelWeight,
      ),
    ]).animate(_controller);

    _opacity = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween(1.0), weight: _peelWeight),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.0,
          end: 0.0,
        ).chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 1 - _peelWeight,
      ),
    ]).animate(_controller);

    // Fire-and-forget: the pop must never wait on the platform channel.
    unawaited(HapticFeedback.mediumImpact());
    _controller.addStatusListener(_handleStatusChange);
    _controller.forward();
  }

  void _handleStatusChange(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    unawaited(HapticFeedback.lightImpact());
    widget.onFinished();
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatusChange);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = MediaQuery.sizeOf(context);
    final side = math.min(size.width, size.height) * 0.6;
    // Far enough to clear the bottom of the screen from a centered start.
    final flyDistance = size.height / 2 + side;

    return KeyedSubtree(
      key: const Key('editorPeelOverlay'),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          return Stack(
            children: [
              ModalBarrier(
                dismissible: false,
                color: colors.ink.withValues(alpha: 0.32),
              ),
              Center(
                child: Opacity(
                  opacity: _opacity.value,
                  child: Transform.translate(
                    offset: Offset(0, _flyProgress.value * flyDistance),
                    child: Transform.rotate(
                      angle: _rotationDegrees.value * math.pi / 180,
                      child: Transform.scale(scale: _scale.value, child: child),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
        child: SizedBox(
          width: side,
          height: side,
          child: Material(
            color: colors.surfaceRaised,
            borderRadius: BorderRadius.circular(AppRadii.card),
            clipBehavior: Clip.antiAlias,
            child: StoredImage(
              path: widget.sticker.filePath,
              version: widget.sticker.updatedAt,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) =>
                  ColoredBox(color: colors.surfaceRaised),
            ),
          ),
        ),
      ),
    );
  }
}

class _LayersSheet extends ConsumerWidget {
  const _LayersSheet({super.key, required this.args, required this.controller});

  final EditorArgs args;
  final EditorController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(editorControllerProvider(args)).requireValue;
    final rows = editorLayerSummaries(session);
    return EditorSheetShell(
      title: 'Layers',
      children: [
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          onReorderItem: (oldIndex, newIndex) {
            final displayIds = [for (final row in rows) row.id];
            final moved = displayIds.removeAt(oldIndex);
            displayIds.insert(newIndex, moved);
            controller.setLayerOrder(displayIds.reversed.toList());
          },
          children: [
            for (final row in rows)
              ListTile(
                key: Key('editorLayerRow_${row.id}'),
                title: Text(row.label),
                selected: row.selected,
                enabled: row.selectable,
                onTap: row.selectable
                    ? () {
                        selectEditorLayer(controller, row);
                        Navigator.of(context).pop();
                      }
                    : null,
              ),
          ],
        ),
      ],
    );
  }
}

/// "Discard changes?" confirmation shared by the still and frame editors.
/// Pops `true` to discard, `false` to keep editing.
class EditorDiscardChangesSheet extends StatelessWidget {
  const EditorDiscardChangesSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return EditorSheetShell(
      title: 'Discard changes?',
      children: [
        Text(
          "Changes you haven't saved will be lost.",
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppSpacing.x5),
        Row(
          children: [
            Expanded(
              child: TextButton(
                key: const Key('editorKeepEditingButton'),
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Keep editing'),
              ),
            ),
            const SizedBox(width: AppSpacing.x3),
            Expanded(
              child: TextButton(
                key: const Key('editorDiscardButton'),
                onPressed: () => Navigator.of(context).pop(true),
                style: TextButton.styleFrom(foregroundColor: colors.danger),
                child: const Text('Discard'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Shared bottom-sheet frame: title, padded scrollable body, safe bottom —
/// mirrors pack_detail_screen's `_SheetShell` convention. Public so the
/// frame editor's sheets read as the same author.
class EditorSheetShell extends StatelessWidget {
  const EditorSheetShell({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    // Drag handle + sheet radius come from bottomSheetTheme — no custom handle.
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.x5,
          AppSpacing.x4,
          AppSpacing.x5,
          AppSpacing.x5,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.x4),
            ...children,
          ],
        ),
      ),
    );
  }
}
