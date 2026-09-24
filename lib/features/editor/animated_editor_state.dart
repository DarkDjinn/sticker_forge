/// Session controller for frame-by-frame animated editing.
///
/// Holds one decoded frame (+ mask) at a time. Selecting another frame
/// persists the current frame's mask PNG then loads the next.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../app/di.dart';
import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import 'animated_editor_bootstrap.dart';
import 'animated_editor_export_service.dart';
import 'animated_editor_project.dart';
import 'editor_project.dart';
import 'editor_state.dart';
import 'mask_ops.dart';
import 'onion_skin.dart';
import 'playback_mode.dart';
import 'segmentation_service.dart';
import 'subject_geometry.dart';

/// Undo depth; the oldest entry is dropped once the stack is full.
const int _historyLimit = 20;

/// Longest-side cap when decoding a picked extra (same as the static editor).
const int _maxSourceDimension = 2048;

const double _defaultBrushRadius = 24.0;

const String _defaultTextLayerText = 'Tap to edit';

/// Brush edge feathering, in the same space as the radius handed to
/// [bakeStroke]; capped at the radius so a small brush still reaches full
/// coverage at its centre.
const double _maxBrushSoftness = 2.0;

/// Shown when segmentation fails in a way the engine didn't describe itself.
const String _genericSegmentationFailure =
    'Auto cutout failed — you can still cut out manually.';

/// Shown when the engine ran but found no foreground subject.
const String _noSubjectFoundMessage =
    'Couldn\'t find a subject — erase the background yourself.';

class AnimatedEditorArgs {
  const AnimatedEditorArgs({
    required this.packIdentifier,
    required this.stickerId,
  });

  final String packIdentifier;
  final String stickerId;

  @override
  bool operator ==(Object other) =>
      other is AnimatedEditorArgs &&
      other.packIdentifier == packIdentifier &&
      other.stickerId == stickerId;

  @override
  int get hashCode => Object.hash(packIdentifier, stickerId);
}

class AnimatedEditorSession {
  const AnimatedEditorSession({
    required this.project,
    required this.frameIndex,
    required this.frameImage,
    required this.maskImage,
    required this.tool,
    required this.brushMode,
    required this.brushRadius,
    required this.canUndo,
    required this.canRedo,
    required this.isSegmenting,
    required this.isDirty,
    required this.isSaving,
    this.lastError,
    this.isPlaying = false,
    this.extraSubjects = const [],
    this.selectedImageSubjectId,
    this.drawStrokes = const [],
    this.textLayers = const [],
    this.selectedTextLayerId,
    this.editingTextLayerId,
    this.drawBrushKind = DrawBrushKind.pen,
    this.drawBrushWidth = defaultDrawBrushWidth,
    this.drawColorArgb = 0xFFFFFFFF,
    this.lastEncodedBytes,
    this.onionSkinEnabled = false,
    this.keepComponentArmed = false,
    this.onionPreviousImage,
    this.onionNextImage,
  });

  final AnimatedEditorProject project;
  final int frameIndex;
  final ui.Image frameImage;
  final ui.Image? maskImage;
  final EditorTool tool;
  final BrushMode brushMode;
  final double brushRadius;
  final bool canUndo;
  final bool canRedo;
  final bool isSegmenting;
  final bool isDirty;
  final bool isSaving;
  final String? lastError;
  final bool isPlaying;
  final List<ImageSubjectView> extraSubjects;
  final String? selectedImageSubjectId;

  /// Resolved hold value for the current frame ([AnimatedEditorProject.drawStrokesOnFrame]).
  final List<DrawStroke> drawStrokes;

  /// Resolved hold value for the current frame ([AnimatedEditorProject.textLayersOnFrame]).
  final List<TextLayer> textLayers;
  final String? selectedTextLayerId;
  final String? editingTextLayerId;
  final DrawBrushKind drawBrushKind;
  final double drawBrushWidth;
  final int drawColorArgb;
  final int? lastEncodedBytes;
  final bool onionSkinEnabled;
  final bool keepComponentArmed;
  final ui.Image? onionPreviousImage;
  final ui.Image? onionNextImage;

  SubjectAdjust get editingAdjust => project.frames[frameIndex].adjust;

  OutlineSettings get editingOutline => project.outline;

  /// Selected extra's crop, or the primary [AnimatedEditorProject.cropRect].
  CropRect? get editingCropRect {
    final id = selectedImageSubjectId;
    if (id == null) return project.cropRect;
    for (final extra in extraSubjects) {
      if (extra.subject.id == id) return extra.subject.cropRect;
    }
    return null;
  }

  /// Selected extra's held transform, or the primary
  /// [AnimatedEditorProject.subjectTransform].
  LayerTransform get editingTransform {
    final id = selectedImageSubjectId;
    if (id == null) return project.subjectTransform;
    return project.extraTransformOnFrame(id, frameIndex);
  }

  bool get isTrimmed => project.isTrimmed;

  bool isExtraVisibleOnCurrentFrame(String id) =>
      project.isExtraVisibleOnFrame(id, frameIndex);
}

class AnimatedEditorController extends AsyncNotifier<AnimatedEditorSession> {
  AnimatedEditorController(this.arg);

  final AnimatedEditorArgs arg;

  late PackDao _dao;
  late FileStorageService _storage;
  late SegmentationService _segmentation;
  late AnimatedEditorBootstrap _bootstrap;
  late AnimatedEditorExportService _export;

  AnimatedEditorProject? _project;
  ui.Image? _frameImage;
  ui.Image? _maskImage;

  /// Live mask in the current frame's pixel space. Null = no cutout.
  Uint8List? _mask;

  int _frameIndex = 0;
  EditorTool _tool = EditorTool.cutout;
  BrushMode _brushMode = BrushMode.erase;
  double _brushRadius = _defaultBrushRadius;
  bool _isSegmenting = false;
  bool _isDirty = false;
  bool _isSaving = false;
  String? _lastError;
  bool _disposed = false;
  bool _isPlaying = false;
  Timer? _playTimer;
  List<ImageSubjectView> _extraSubjectViews = [];
  String? _selectedImageSubjectId;
  String? _selectedTextLayerId;
  String? _editingTextLayerId;

  /// Live extra masks in each extra's source-pixel space. Null value = no
  /// cutout for that extra. Same contract as [EditorController]'s map.
  final Map<String, Uint8List?> _extraMasks = {};
  DrawBrushKind _drawBrushKind = DrawBrushKind.pen;
  double _drawBrushWidth = defaultDrawBrushWidth;
  int _drawColorArgb = 0xFFFFFFFF;
  int? _lastEncodedBytes;
  bool _onionSkinEnabled = false;
  bool _keepComponentArmed = false;
  ui.Image? _onionPreviousImage;
  ui.Image? _onionNextImage;

  /// Live undo/redo for [_frameIndex]. Switching frames stashes these
  /// lists in [_historyByFrame] and swaps in the destination frame's
  /// stacks (empty if that frame has not been edited yet).
  List<_HistorySnapshot> _undoStack = [];
  List<_HistorySnapshot> _redoStack = [];
  final Map<int, _FrameHistory> _historyByFrame = {};

  /// True between the first `preview*` call of a slider drag and
  /// [endPreviewGesture]: the whole drag shares that one history entry.
  bool _previewGestureOpen = false;

  /// Mask mutations read-modify-write the live buffer across `await`s, so
  /// they run one at a time in call order.
  Future<void> _mutations = Future<void>.value();

  @override
  Future<AnimatedEditorSession> build() async {
    _resetSessionState();
    _dao = AnimatedEditorDeps.dao(ref);
    _storage = AnimatedEditorDeps.storage(ref);
    _segmentation = AnimatedEditorDeps.segmentation(ref);
    _bootstrap = AnimatedEditorDeps.bootstrap(ref);
    _export = AnimatedEditorDeps.export(ref);
    ref.onDispose(_handleDispose);

    final pack = await _dao.getPack(arg.packIdentifier);
    if (pack == null) {
      throw StateError(
        'No sticker pack "${arg.packIdentifier}" to re-edit a sticker of',
      );
    }
    final matches = pack.stickers.where(
      (sticker) => sticker.id == arg.stickerId,
    );
    if (matches.isEmpty) {
      throw StateError(
        'No sticker "${arg.stickerId}" in pack "${arg.packIdentifier}"',
      );
    }
    final sticker = matches.first;
    final bytes = await _storage.readBytes(sticker.filePath);

    _project = await _bootstrap.loadOrCreate(
      packIdentifier: arg.packIdentifier,
      stickerId: arg.stickerId,
      imageBytes: bytes,
      existingProjectJson: sticker.projectJson,
    );
    _frameIndex = 0;
    await _loadFrameAssets(0);
    await _loadExistingExtraViews();
    _lastEncodedBytes = bytes.length;

    final projectJson = sticker.projectJson;
    _isDirty = projectJson == null || projectJson.isEmpty;
    return _snapshot();
  }

  /// Writes the current mask PNG (if any), then loads [index]. History is
  /// per frame: stacks are stashed and swapped, not pushed.
  Future<void> selectFrame(int index) {
    stopPlayback();
    return _serialize(() => _selectFrame(index));
  }

  void selectTool(EditorTool tool) {
    stopPlayback();
    if (_tool == tool) return;
    _tool = tool;
    _publish();
  }

  void setBrushMode(BrushMode mode) {
    if (_brushMode == mode) return;
    _brushMode = mode;
    _publish();
  }

  void setBrushRadius(double radius) {
    if (!radius.isFinite || radius <= 0) {
      throw ArgumentError.value(radius, 'radius', 'must be finite and > 0');
    }
    if (_brushRadius == radius) return;
    _brushRadius = radius;
    _publish();
  }

  /// Writes [adjust] on the current frame only. One history entry.
  void setSubjectAdjust(SubjectAdjust adjust) {
    _mutateProject((project) {
      final frames = [...project.frames];
      frames[_frameIndex] = frames[_frameIndex].copyWith(adjust: adjust);
      return project.copyWith(frames: frames);
    });
  }

  /// Writes the project-wide outline. One history entry (on this frame).
  void setOutline(OutlineSettings outline) {
    _mutateProject((project) => project.copyWith(outline: outline));
  }

  /// Live slider preview of the current frame's adjust (same target rule as
  /// [setSubjectAdjust]). The first preview call after the last
  /// [endPreviewGesture] — or since any other history-pushing edit — pushes
  /// exactly one history entry capturing the pre-drag state; the rest of the
  /// drag pushes none. Marks dirty, publishes.
  void previewSubjectAdjust(SubjectAdjust adjust) {
    _openPreviewGesture();
    final project = _requireProject();
    final frames = [...project.frames];
    frames[_frameIndex] = frames[_frameIndex].copyWith(adjust: adjust);
    _project = project.copyWith(frames: frames);
    _isDirty = true;
    _publish();
  }

  /// Same contract as [previewSubjectAdjust], for the project-wide outline.
  void previewOutline(OutlineSettings outline) {
    _openPreviewGesture();
    _project = _requireProject().copyWith(outline: outline);
    _isDirty = true;
    _publish();
  }

  /// Closes the open preview gesture so the next preview starts a new
  /// history entry. Safe to call when no gesture is open; pushes no history
  /// and does not publish.
  void endPreviewGesture() {
    _previewGestureOpen = false;
  }

  /// Bakes a finished brush stroke (512-space points) into the current
  /// frame's mask.
  Future<void> commitStroke(List<double> points) {
    if (points.isEmpty || points.length.isOdd) {
      throw ArgumentError.value(
        points.length,
        'points.length',
        'must be even and >= 2 (flat x,y pairs in 512-space)',
      );
    }
    for (final coordinate in points) {
      if (!coordinate.isFinite) {
        throw ArgumentError.value(coordinate, 'points', 'must all be finite');
      }
    }
    stopPlayback();
    return _serialize(() => _commitStroke(points));
  }

  /// [invertMask] on the selected extra, or the current frame when none
  /// is selected. If there is no mask yet, start from a full-255 mask.
  Future<void> invertSelectedMask() {
    stopPlayback();
    return _serialize(
      () => _mutateSelectedMask(
        createIfMissing: true,
        mutate: (mask, _, _) => invertMask(mask),
      ),
    );
  }

  /// [featherMask] radius 8 on the selected mask. No-op (no history) if
  /// there is no mask.
  Future<void> featherSelectedMask() {
    stopPlayback();
    return _serialize(
      () => _mutateSelectedMask(
        createIfMissing: false,
        mutate: (mask, width, height) =>
            featherMask(mask, width, height, radius: 8),
      ),
    );
  }

  /// Re-runs auto segmentation on the current frame only.
  Future<void> rerunSegmentation() {
    stopPlayback();
    return _serialize(_rerunSegmentation);
  }

  /// Clears the current frame's cutout (fully opaque / no mask).
  Future<void> clearMask() {
    stopPlayback();
    return _serialize(_clearMask);
  }

  /// Restores the previous history entry for the current frame.
  ///
  /// The current frame's edit state, project-wide outline / playback /
  /// extras / primary transform / crop, and the mask buffer are applied
  /// immediately so [canUndo] is observable without awaiting. Other
  /// frames are untouched. The mask image regenerates after.
  void undo() {
    if (_undoStack.isEmpty) return;
    stopPlayback();
    final entry = _undoStack.removeLast();
    _redoStack.add(_captureHistory());
    _applyHistorySnapshot(entry);
    _isDirty = true;
    _publish();
    unawaited(
      _serialize(() async {
        await _regenerateMaskImage();
        await _regenerateExtraMaskImages();
        await _reloadMissingExtraViews();
        _publish();
      }),
    );
  }

  /// Re-applies the next history entry for the current frame. See [undo].
  void redo() {
    if (_redoStack.isEmpty) return;
    stopPlayback();
    final entry = _redoStack.removeLast();
    _undoStack.add(_captureHistory());
    if (_undoStack.length > _historyLimit) {
      _undoStack.removeAt(0);
    }
    _applyHistorySnapshot(entry);
    _isDirty = true;
    _publish();
    unawaited(
      _serialize(() async {
        await _regenerateMaskImage();
        await _regenerateExtraMaskImages();
        await _reloadMissingExtraViews();
        _publish();
      }),
    );
  }

  /// Flushes the current mask to disk, then encodes via export.
  Future<void> save() {
    stopPlayback();
    return _serialize(_save);
  }

  /// Project-wide playback direction. One history entry.
  void setPlaybackMode(PlaybackMode mode) {
    if (_requireProject().playbackMode == mode) return;
    _mutateProject((project) => project.copyWith(playbackMode: mode));
  }

  /// Snaps to [kAllowedPlaybackSpeeds]. One history entry.
  void setPlaybackSpeed(double speed) {
    final snapped = normalizePlaybackSpeed(speed);
    if (_requireProject().playbackSpeed == snapped) return;
    _mutateProject((project) => project.copyWith(playbackSpeed: snapped));
  }

  /// Session-only; no history. Reloads onion neighbor images when enabled.
  void setOnionSkinEnabled(bool enabled) {
    if (_onionSkinEnabled == enabled) return;
    _onionSkinEnabled = enabled;
    if (!enabled) {
      _disposeOnionImages();
      _publish();
      return;
    }
    _publish();
    if (_isPlaying) return;
    unawaited(_serialize(_loadOnionNeighbors));
  }

  /// Session-only; no history.
  void setKeepComponentArmed(bool armed) {
    if (_keepComponentArmed == armed) return;
    _keepComponentArmed = armed;
    _publish();
  }

  /// [keepConnectedComponent] at source pixel ([seedX], [seedY]). No-op if
  /// no mask. Disarm keep after.
  Future<void> keepSelectedMaskComponent(int seedX, int seedY) {
    stopPlayback();
    return _serialize(() async {
      await _mutateSelectedMask(
        createIfMissing: false,
        mutate: (mask, width, height) =>
            keepConnectedComponent(mask, width, height, seedX, seedY),
      );
      if (!_keepComponentArmed) return;
      _keepComponentArmed = false;
      _publish();
    });
  }

  /// Starts cycling [AnimatedEditorProject.playbackSequenceIndices] using
  /// [AnimatedEditorProject.scaledPlaybackDurationMs] when stopped; stops
  /// when already playing. Jumps to the first sequence index when the
  /// current index is outside the sequence. Does not decode the saved WebP.
  Future<void> togglePlayback() {
    if (_isPlaying) {
      stopPlayback();
      return Future<void>.value();
    }
    return _serialize(() async {
      if (_isPlaying || _disposed) return;
      await _flushCurrentMask();
      await _flushExtraMasks();
      if (_disposed) return;
      final sequence = _requireProject().playbackSequenceIndices;
      if (sequence.isNotEmpty && !sequence.contains(_frameIndex)) {
        final next = sequence.first;
        _stashCurrentHistory();
        _frameIndex = next;
        _restoreHistoryFor(next);
        await _loadFrameAssets(next);
        if (_disposed) return;
        await _loadExtraMasksForCurrentFrame();
        if (_disposed) return;
      }
      _isPlaying = true;
      _publish();
      _schedulePlaybackTick();
    });
  }

  /// Cancels the play timer and sets [AnimatedEditorSession.isPlaying] false.
  void stopPlayback() {
    final wasPlaying = _isPlaying;
    _cancelPlayTimer();
    if (!wasPlaying) return;
    _isPlaying = false;
    _publish();
  }

  /// Picks bytes become a new extra: decode (max 2048), save
  /// `subject_{id}.png`, append centered (default [LayerTransform]), select
  /// it, switch to [EditorTool.transform], run auto-cutout. One history
  /// entry covers add + cutout.
  Future<String> addImageSubject(Uint8List bytes) {
    stopPlayback();
    return _serialize(() => _addImageSubject(bytes));
  }

  /// Null selects the primary frame (no extra). No history entry.
  void selectImageSubject(String? id) {
    if (id != null) {
      _requireImageSubjectIndex(id);
    }
    if (_selectedImageSubjectId == id) return;
    _selectedImageSubjectId = id;
    _publish();
  }

  /// Removes [id] from [AnimatedEditorProject.imageSubjects]. Assets stay
  /// on disk so undo can reload. One history entry.
  void removeImageSubject(String id) {
    _requireImageSubjectIndex(id);
    if (_selectedImageSubjectId == id) {
      _selectedImageSubjectId = null;
    }
    _extraMasks.remove(id);
    _disposeExtraViewById(id);
    _mutateProject((project) {
      final layers = [...project.imageSubjects];
      layers.removeWhere((subject) => subject.id == id);
      final frames = [
        for (final frame in project.frames)
          frame.copyWith(
            extraPlacements: {
              for (final entry in frame.extraPlacements.entries)
                if (entry.key != id) entry.key: entry.value,
            },
          ),
      ];
      return project.copyWith(imageSubjects: layers, frames: frames);
    });
  }

  /// Writes the selected extra's transform, or the primary
  /// [AnimatedEditorProject.subjectTransform] when none is selected.
  ///
  /// Frame 0 extras update [ImageSubject.transform] (the inherited default).
  /// If a placement already exists on frame 0, its transform is updated too —
  /// a placement is not created for transform alone. Frame N>0 writes or
  /// updates [ExtraFramePlacement] on that frame only. One history entry.
  void setSubjectTransform(LayerTransform transform) {
    final id = _selectedImageSubjectId;
    if (id == null) {
      _mutateProject(
        (project) => project.copyWith(subjectTransform: transform),
      );
      return;
    }
    _requireImageSubjectIndex(id);
    _mutateProject((project) {
      if (_frameIndex == 0) {
        final extras = [
          for (final row in project.imageSubjects)
            row.id == id ? row.copyWith(transform: transform) : row,
        ];
        final current = project.frames[0];
        final existing = current.extraPlacements[id];
        if (existing == null) {
          return project.copyWith(imageSubjects: extras);
        }
        final frames = [...project.frames];
        frames[0] = current.copyWith(
          extraPlacements: {
            ...current.extraPlacements,
            id: existing.copyWith(transform: transform),
          },
        );
        return project.copyWith(imageSubjects: extras, frames: frames);
      }

      final current = project.frames[_frameIndex];
      final existing = current.extraPlacements[id];
      final frames = [...project.frames];
      frames[_frameIndex] = current.copyWith(
        extraPlacements: {
          ...current.extraPlacements,
          id: existing == null
              ? ExtraFramePlacement(transform: transform)
              : existing.copyWith(transform: transform),
        },
      );
      return project.copyWith(frames: frames);
    });
  }

  /// Writes the selected extra's [ImageSubject.cropRect], or the primary
  /// [AnimatedEditorProject.cropRect] when none is selected. Validates like
  /// [EditorController.setCropRect]. One history entry.
  void setCropRect(CropRect? rect) {
    if (rect != null &&
        (!rect.left.isFinite ||
            !rect.top.isFinite ||
            !(rect.width > 0) ||
            !(rect.height > 0))) {
      throw ArgumentError.value(
        rect,
        'rect',
        'must have finite origin and positive width/height',
      );
    }
    final id = _selectedImageSubjectId;
    if (id == null) {
      _mutateProject((project) => project.copyWith(cropRect: () => rect));
      return;
    }
    _requireImageSubjectIndex(id);
    _mutateProject((project) {
      final extras = [
        for (final row in project.imageSubjects)
          row.id == id ? row.copyWith(cropRect: () => rect) : row,
      ];
      return project.copyWith(imageSubjects: extras);
    });
  }

  /// Nudges the selected subject's [LayerTransform.offset] so destRect
  /// aligns to the 512 frame. Primary uses project transform + the current
  /// frame image; extras use extra source + held transform. Copy still
  /// [EditorController.alignSelectedSubject]. No-op when already aligned.
  void alignSelectedSubject(SubjectAlign align) {
    final extraId = _selectedImageSubjectId;
    if (extraId != null) {
      final extra = _selectedExtraView();
      if (extra == null) {
        throw StateError('No decoded extra "$extraId" to align');
      }
      final current = _requireProject().extraTransformOnFrame(
        extraId,
        _frameIndex,
      );
      final geometry = SubjectGeometry(
        sourceWidth: extra.sourceImage.width,
        sourceHeight: extra.sourceImage.height,
        cropRect: extra.subject.cropRect,
        transform: current,
      );
      final next = current.copyWith(
        offset: _alignedOffset(current, geometry, align),
      );
      if (_sameOffset(next.offset, current.offset)) return;
      setSubjectTransform(next);
      return;
    }

    final project = _requireProject();
    final geometry = SubjectGeometry.of(
      project.toEditorProject(_frameIndex),
      _requireFrameImage(),
    );
    final next = project.subjectTransform.copyWith(
      offset: _alignedOffset(project.subjectTransform, geometry, align),
    );
    if (_sameOffset(next.offset, project.subjectTransform.offset)) return;
    setSubjectTransform(next);
  }

  void setDrawBrushKind(DrawBrushKind kind) {
    if (_drawBrushKind == kind) return;
    _drawBrushKind = kind;
    _publish();
  }

  void setDrawBrushWidth(double width) {
    if (!width.isFinite || width <= 0) {
      throw ArgumentError.value(width, 'width', 'must be finite and > 0');
    }
    if (_drawBrushWidth == width) return;
    _drawBrushWidth = width;
    _publish();
  }

  void setDrawColor(int colorArgb) {
    if (_drawColorArgb == colorArgb) return;
    _drawColorArgb = colorArgb;
    _publish();
  }

  /// Appends [stroke] to the current frame's [FrameEditState.drawStrokes].
  /// One history entry. Does not touch the cutout mask.
  void addDrawStroke(DrawStroke stroke) {
    if (stroke.points.length < 2 || stroke.points.length.isOdd) {
      throw ArgumentError.value(
        stroke.points.length,
        'stroke.points.length',
        'must be even and >= 2 (flat x,y pairs in 512-space)',
      );
    }
    for (final coordinate in stroke.points) {
      if (!coordinate.isFinite) {
        throw ArgumentError.value(
          coordinate,
          'stroke.points',
          'must all be finite',
        );
      }
    }
    if (!stroke.width.isFinite || stroke.width <= 0) {
      throw ArgumentError.value(
        stroke.width,
        'stroke.width',
        'must be finite and > 0',
      );
    }
    _mutateProject((project) {
      final frames = [...project.frames];
      frames[_frameIndex] = frames[_frameIndex].copyWith(
        drawStrokes: () => [...project.drawStrokesOnFrame(_frameIndex), stroke],
      );
      return project.copyWith(frames: frames);
    });
  }

  /// Makes the current frame an explicit empty draw list (later frames
  /// inherit that empty hold). No-op (no history) when already empty.
  void clearDrawStrokes() {
    if (_requireProject().drawStrokesOnFrame(_frameIndex).isEmpty) return;
    _mutateProject((project) {
      final frames = [...project.frames];
      frames[_frameIndex] = frames[_frameIndex].copyWith(
        drawStrokes: () => const [],
      );
      return project.copyWith(frames: frames);
    });
  }

  /// Copy-on-write: materializes inherited text onto this frame, appends a
  /// default layer ('Tap to edit', first [EditorFonts] family, centered),
  /// selects it for editing. Returns the new id. One history entry.
  String addTextLayer() {
    final id = const Uuid().v4();
    final layer = TextLayer(
      id: id,
      text: _defaultTextLayerText,
      fontFamily: EditorFonts.families.first,
      transform: const LayerTransform(
        offset: ui.Offset(
          SubjectGeometry.canvasCentre,
          SubjectGeometry.canvasCentre,
        ),
      ),
    );
    _selectedTextLayerId = id;
    _editingTextLayerId = id;
    _mutateProject((project) {
      final frames = [...project.frames];
      frames[_frameIndex] = frames[_frameIndex].copyWith(
        textLayers: () => [...project.textLayersOnFrame(_frameIndex), layer],
      );
      return project.copyWith(frames: frames);
    });
    return id;
  }

  void updateTextLayer(TextLayer layer) {
    final index = _requireTextLayerIndex(layer.id);
    _mutateProject((project) {
      final frames = [...project.frames];
      final layers = [...project.textLayersOnFrame(_frameIndex)];
      layers[index] = layer;
      frames[_frameIndex] = frames[_frameIndex].copyWith(
        textLayers: () => layers,
      );
      return project.copyWith(frames: frames);
    });
  }

  void removeTextLayer(String id) {
    final index = _requireTextLayerIndex(id);
    if (_selectedTextLayerId == id) {
      _selectedTextLayerId = null;
    }
    if (_editingTextLayerId == id) {
      _editingTextLayerId = null;
    }
    _mutateProject((project) {
      final frames = [...project.frames];
      final layers = [...project.textLayersOnFrame(_frameIndex)];
      layers.removeAt(index);
      frames[_frameIndex] = frames[_frameIndex].copyWith(
        textLayers: () => layers,
      );
      return project.copyWith(frames: frames);
    });
  }

  void selectTextLayer(String? id) {
    if (id != null) _requireTextLayerIndex(id);
    final nextEditing = id != null && id == _editingTextLayerId
        ? _editingTextLayerId
        : null;
    if (_selectedTextLayerId == id && _editingTextLayerId == nextEditing) {
      return;
    }
    _selectedTextLayerId = id;
    _editingTextLayerId = nextEditing;
    _publish();
  }

  /// Selects [id] and opens the on-canvas text field (keyboard).
  void beginEditingTextLayer(String id) {
    _requireTextLayerIndex(id);
    if (_selectedTextLayerId == id && _editingTextLayerId == id) return;
    _selectedTextLayerId = id;
    _editingTextLayerId = id;
    _publish();
  }

  void endEditingTextLayer() {
    if (_editingTextLayerId == null) return;
    _editingTextLayerId = null;
    _publish();
  }

  /// Stores a non-destructive in/out window. Does not slice frames, clear
  /// history, or change [AnimatedEditorSession.frameIndex]. Validates with
  /// [AnimatedEditorProject.trimmedToRange]; on [FormatException] sets
  /// [AnimatedEditorSession.lastError] and does not mutate. Full-range
  /// input is stored as untrimmed (`trimStartMs: 0`, `trimEndMs: null`).
  /// Not a history entry — [resetTrim] is the undo. Marks dirty.
  void setTrimRange({required int startMs, required int endMs}) {
    stopPlayback();
    final project = _requireProject();
    final AnimatedEditorProject trimmed;
    try {
      trimmed = project.trimmedToRange(startMs: startMs, endMs: endMs);
    } on FormatException catch (error) {
      _lastError = error.message;
      _publish();
      return;
    }

    final totalMs = project.totalDurationMs;
    final clampedStart = _clampTrimMs(startMs, totalMs);
    final clampedEnd = _clampTrimMs(endMs, totalMs);
    final isFullRange =
        trimmed.frames.length == project.frames.length &&
        _sameDurations(trimmed.durationsMs, project.durationsMs);
    final nextStart = isFullRange ? 0 : clampedStart;
    final nextEnd = isFullRange ? null : clampedEnd;
    if (project.trimStartMs == nextStart && project.trimEndMs == nextEnd) {
      return;
    }

    _project = project.copyWith(
      trimStartMs: nextStart,
      trimEndMs: () => nextEnd,
    );
    _isDirty = true;
    _lastError = null;
    _publish();
  }

  /// Restores the full timeline (`trimStartMs: 0`, `trimEndMs: null`).
  /// No-op when [AnimatedEditorProject.isTrimmed] is already false.
  /// Not a history entry. Marks dirty when it changes the window.
  void resetTrim() {
    stopPlayback();
    final project = _requireProject();
    if (!project.isTrimmed) return;
    _project = project.copyWith(trimStartMs: 0, trimEndMs: () => null);
    _isDirty = true;
    _publish();
  }

  /// Sets visibility of the selected extra on the current frame only.
  /// Remembers the current transform so showing it again keeps position.
  /// No-op (no history) when no extra is selected or visibility is
  /// already [visible]. One history entry otherwise.
  void setExtraVisibleOnCurrentFrame(bool visible) {
    final id = _selectedImageSubjectId;
    if (id == null) return;
    final project = _requireProject();
    if (project.isExtraVisibleOnFrame(id, _frameIndex) == visible) return;
    final transform = project.extraTransformOnFrame(id, _frameIndex);
    _mutateProject((current) {
      final frames = [...current.frames];
      final frame = frames[_frameIndex];
      final existing = frame.extraPlacements[id];
      frames[_frameIndex] = frame.copyWith(
        extraPlacements: {
          ...frame.extraPlacements,
          id: ExtraFramePlacement(
            transform: transform,
            visible: visible,
            maskOverridden: existing?.maskOverridden ?? false,
            maskImageName: existing?.maskImageName,
          ),
        },
      );
      return current.copyWith(frames: frames);
    });
  }

  void _cancelPlayTimer() {
    _playTimer?.cancel();
    _playTimer = null;
  }

  void _schedulePlaybackTick() {
    if (!_isPlaying || _disposed) return;
    final project = _requireProject();
    final delayMs = project.scaledPlaybackDurationMs(_frameIndex);
    _playTimer = Timer(Duration(milliseconds: delayMs), () {
      unawaited(_onPlaybackTick());
    });
  }

  /// Advances to the next sequence frame without rewriting the outgoing mask PNG.
  Future<void> _onPlaybackTick() async {
    if (!_isPlaying || _disposed) return;
    await _serialize(() async {
      if (!_isPlaying || _disposed) return;
      final sequence = _requireProject().playbackSequenceIndices;
      if (sequence.isEmpty) return;
      final currentPos = sequence.indexOf(_frameIndex);
      final next = currentPos < 0
          ? sequence.first
          : sequence[(currentPos + 1) % sequence.length];
      _stashCurrentHistory();
      _frameIndex = next;
      _restoreHistoryFor(next);
      await _loadFrameAssets(next);
      if (_disposed) return;
      await _loadExtraMasksForCurrentFrame();
      if (_disposed) return;
      await _loadOnionNeighbors();
      if (_disposed) return;
      _publish();
    });
    if (_isPlaying && !_disposed) {
      _schedulePlaybackTick();
    }
  }

  int _clampTrimMs(int ms, int totalMs) {
    if (ms < 0) return 0;
    if (ms > totalMs) return totalMs;
    return ms;
  }

  bool _sameDurations(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) return false;
    }
    return true;
  }

  // --- Frame load / switch ------------------------------------------------

  Future<void> _selectFrame(int index) async {
    final project = _requireProject();
    if (index < 0 || index >= project.frames.length) {
      throw RangeError.index(index, project.frames, 'index');
    }
    if (index == _frameIndex) return;

    await _flushCurrentMask();
    await _flushExtraMasks();
    _stashCurrentHistory();
    _frameIndex = index;
    _restoreHistoryFor(index);
    await _loadFrameAssets(index);
    if (_disposed) return;
    await _loadExtraMasksForCurrentFrame();
    if (_disposed) return;
    await _loadOnionNeighbors();
    if (_disposed) return;
    _publish();
  }

  /// Writes the live mask buffer to `frame_NNN_mask.png` when a cutout
  /// exists and points that frame's [FrameEditState.maskImageName] at it.
  /// Adjust is already on [_project]; nothing extra to persist.
  Future<void> _flushCurrentMask() async {
    final mask = _mask;
    if (mask == null) return;
    final source = _requireFrameImage();
    final name = animatedFrameMaskAssetName(_frameIndex);
    await _storage.saveEditorAssetBytes(
      arg.packIdentifier,
      arg.stickerId,
      name,
      await encodeRgbaToPng(_maskToRgba(mask), source.width, source.height),
    );
    final frames = [..._requireProject().frames];
    if (frames[_frameIndex].maskImageName != name) {
      frames[_frameIndex] = frames[_frameIndex].copyWith(
        maskImageName: () => name,
      );
      _project = _requireProject().copyWith(frames: frames);
    }
  }

  /// Persists live extra masks for the current frame: the shared default
  /// (`subject_{id}_mask.png`) when leaving frame 0, or any
  /// [ExtraFramePlacement.maskOverridden] files when leaving frame N>0.
  Future<void> _flushExtraMasks() async {
    if (_frameIndex == 0) {
      await _flushDefaultExtraMasks();
    } else {
      await _flushOverriddenExtraMasks();
    }
  }

  /// Writes every non-null extra mask to `subject_{id}_mask.png` and
  /// fills in [ImageSubject.maskImageName] when it is missing. Frame
  /// [_flushCurrentMask] stays frame-only.
  Future<void> _flushDefaultExtraMasks() async {
    var extras = _requireProject().imageSubjects;
    var changed = false;
    for (final extra in extras) {
      final extraMask = _extraMasks[extra.id];
      if (extraMask == null) continue;
      final view = _extraViewById(extra.id);
      if (view == null) continue;
      final name = extra.maskImageName ?? 'subject_${extra.id}_mask.png';
      await _writeExtraMaskAsset(fileName: name, mask: extraMask, view: view);
      if (extra.maskImageName != name) {
        extras = [
          for (final row in extras)
            row.id == extra.id ? row.copyWith(maskImageName: () => name) : row,
        ];
        changed = true;
      }
    }
    if (changed) {
      _project = _requireProject().copyWith(imageSubjects: extras);
      _syncExtraViewsWithProject();
    }
  }

  Future<void> _flushOverriddenExtraMasks() async {
    final project = _requireProject();
    final placements = project.frames[_frameIndex].extraPlacements;
    for (final extra in project.imageSubjects) {
      final placement = placements[extra.id];
      if (placement == null || !placement.maskOverridden) continue;
      final extraMask = _extraMasks[extra.id];
      if (extraMask == null) continue;
      final view = _extraViewById(extra.id);
      if (view == null) continue;
      final name =
          placement.maskImageName ??
          animatedExtraFrameMaskAssetName(extra.id, _frameIndex);
      await _writeExtraMaskAsset(fileName: name, mask: extraMask, view: view);
    }
  }

  Future<void> _writeExtraMaskAsset({
    required String fileName,
    required Uint8List mask,
    required ImageSubjectView view,
  }) async {
    await _storage.saveEditorAssetBytes(
      arg.packIdentifier,
      arg.stickerId,
      fileName,
      await encodeRgbaToPng(
        _maskToRgba(mask),
        view.sourceImage.width,
        view.sourceImage.height,
      ),
    );
  }

  /// Reloads [_extraMasks] and extra view mask images for [_frameIndex]:
  /// override file when [ExtraFramePlacement.maskOverridden], otherwise
  /// the shared [ImageSubject] default.
  Future<void> _loadExtraMasksForCurrentFrame() async {
    final project = _requireProject();
    for (final extra in project.imageSubjects) {
      final view = _extraViewById(extra.id);
      Uint8List? mask;
      final maskName = project.extraMaskImageNameOnFrame(extra.id, _frameIndex);
      if (maskName != null && view != null) {
        try {
          mask = await _readMaskAsset(maskName, view.sourceImage);
        } catch (_) {
          mask = null;
        }
      }
      _extraMasks[extra.id] = mask;
    }
    if (_disposed) return;
    await _regenerateExtraMaskImages();
  }

  Future<void> _loadFrameAssets(int index) async {
    final frame = _requireProject().frames[index];
    final image = await _decodeImage(
      await _readEditorAsset(frame.sourceImageName),
    );
    Uint8List? mask;
    ui.Image? maskImage;
    final maskName = frame.maskImageName;
    try {
      if (maskName != null) {
        mask = await _readMaskAsset(maskName, image);
        maskImage = await _maskToImage(mask, image.width, image.height);
      }
    } catch (_) {
      image.dispose();
      maskImage?.dispose();
      rethrow;
    }
    if (_disposed) {
      image.dispose();
      maskImage?.dispose();
      return;
    }
    _frameImage?.dispose();
    _maskImage?.dispose();
    _frameImage = image;
    _maskImage = maskImage;
    _mask = mask;
  }

  Future<Uint8List> _readMaskAsset(String fileName, ui.Image source) async {
    final decoded = await decodePngToRgba(await _readEditorAsset(fileName));
    if (decoded.width != source.width || decoded.height != source.height) {
      throw StateError(
        'Mask asset "$fileName" is ${decoded.width}x${decoded.height} but '
        'its source image is ${source.width}x${source.height}',
      );
    }
    return maskFromDecodedRgba(decoded.rgba, decoded.width, decoded.height);
  }

  Future<Uint8List> _readEditorAsset(String fileName) async {
    final path = await _storage.editorAssetPath(
      arg.packIdentifier,
      arg.stickerId,
      fileName,
    );
    return _storage.readBytes(path);
  }

  /// Decodes [bytes]; when [maxDimension] is set and the intrinsic size
  /// exceeds it, decodes straight to a downscaled frame (aspect preserved).
  Future<ui.Image> _decodeImage(Uint8List bytes, {int? maxDimension}) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      final longestSide = math.max(width, height);
      if (maxDimension != null && longestSide > maxDimension) {
        final scale = maxDimension / longestSide;
        codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (width * scale).round()),
          targetHeight: math.max(1, (height * scale).round()),
        );
      } else {
        codec = await descriptor.instantiateCodec();
      }
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  Future<Uint8List> _encodePng(ui.Image image) async {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('Could not re-encode the picked image as PNG');
    }
    return byteData.buffer.asUint8List();
  }

  // --- Segmentation ------------------------------------------------------

  Future<void> _rerunSegmentation() async {
    _requireFrameImage();
    if (_isSegmenting) return;
    if (!await _segmentation.isAvailable) return;

    final extra = _selectedExtraView();
    _lastError = null;
    _isSegmenting = true;
    _publish();
    try {
      final mask = extra == null
          ? await _segmentFrame()
          : await _segmentImage(extra.sourceImage);
      if (_disposed) return;
      if (mask != null) {
        _pushHistory();
        if (extra == null) {
          _mask = mask;
          await _regenerateMaskImage();
        } else {
          await _applyExtraMask(extra.subject.id, mask);
        }
        _isDirty = true;
      } else {
        _lastError = _noSubjectFoundMessage;
      }
    } on SegmentationException catch (error) {
      _lastError = error.message;
    } catch (_) {
      _lastError = _genericSegmentationFailure;
    } finally {
      _isSegmenting = false;
      _publish();
    }
  }

  Future<Uint8List?> _segmentFrame() async {
    return _segmentImage(_requireFrameImage());
  }

  Future<Uint8List?> _segmentImage(ui.Image source) async {
    final byteData = await source.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (byteData == null) {
      throw const SegmentationException(
        'engine_failed',
        _genericSegmentationFailure,
      );
    }
    final result = await _segmentation.segmentSubject(
      byteData.buffer.asUint8List(),
      source.width,
      source.height,
    );
    if (result == null) return null;
    if (result.width != source.width ||
        result.height != source.height ||
        result.mask.length != source.width * source.height) {
      throw const SegmentationException(
        'engine_failed',
        _genericSegmentationFailure,
      );
    }
    return Uint8List.fromList(result.mask);
  }

  Future<String> _addImageSubject(Uint8List bytes) async {
    if (_isSegmenting) {
      throw StateError('Cannot add an image while cutout is still running');
    }
    _requireProject();

    final id = const Uuid().v4();
    final sourceName = 'subject_$id.png';
    final image = await _decodeImage(bytes, maxDimension: _maxSourceDimension);
    if (_disposed) {
      image.dispose();
      throw StateError('The editor session was disposed');
    }
    await _storage.saveEditorAssetBytes(
      arg.packIdentifier,
      arg.stickerId,
      sourceName,
      await _encodePng(image),
    );

    final subject = ImageSubject(id: id, sourceImageName: sourceName);
    _pushHistory();
    _project = _requireProject().copyWith(
      imageSubjects: [..._requireProject().imageSubjects, subject],
    );
    _selectedImageSubjectId = id;
    _tool = EditorTool.transform;
    _extraMasks[id] = null;
    _extraSubjectViews = [
      ..._extraSubjectViews,
      ImageSubjectView(subject: subject, sourceImage: image, maskImage: null),
    ];
    _isDirty = true;
    _publish();

    if (await _segmentation.isAvailable) {
      _isSegmenting = true;
      _publish();
      try {
        final mask = await _segmentImage(image);
        if (_disposed) return id;
        if (mask != null) {
          final maskName = 'subject_${id}_mask.png';
          await _storage.saveEditorAssetBytes(
            arg.packIdentifier,
            arg.stickerId,
            maskName,
            await encodeRgbaToPng(_maskToRgba(mask), image.width, image.height),
          );
          final masked = subject.copyWith(maskImageName: () => maskName);
          _project = _requireProject().copyWith(
            imageSubjects: [
              for (final row in _requireProject().imageSubjects)
                row.id == id ? masked : row,
            ],
          );
          _extraMasks[id] = mask;
          final maskImage = await _maskToImage(mask, image.width, image.height);
          if (_disposed) {
            maskImage.dispose();
            return id;
          }
          _extraSubjectViews = [
            for (final view in _extraSubjectViews)
              view.subject.id == id
                  ? ImageSubjectView(
                      subject: masked,
                      sourceImage: view.sourceImage,
                      maskImage: maskImage,
                    )
                  : view,
          ];
        } else {
          _lastError = _noSubjectFoundMessage;
        }
      } on SegmentationException catch (error) {
        _lastError = error.message;
      } catch (_) {
        _lastError = _genericSegmentationFailure;
      } finally {
        _isSegmenting = false;
        _publish();
      }
    }
    return id;
  }

  // --- Mask mutations ----------------------------------------------------

  Future<void> _commitStroke(List<double> points) async {
    final extra = _selectedExtraView();
    if (extra != null) {
      await _commitExtraStroke(extra, points);
      return;
    }

    final source = _requireFrameImage();
    if (_mask == null && _brushMode == BrushMode.restore) return;

    final stroke = _strokeThroughGeometry(
      points,
      SubjectGeometry.of(
        _requireProject().toEditorProject(_frameIndex),
        source,
      ),
    );
    if (stroke == null) return;

    final pixelCount = source.width * source.height;
    final previous = _mask;
    _pushHistory();
    final next = previous == null
        ? (Uint8List(pixelCount)..fillRange(0, pixelCount, 255))
        : Uint8List.fromList(previous);
    bakeStroke(
      next,
      source.width,
      source.height,
      points: stroke.points,
      radius: stroke.radius,
      mode: _brushMode,
      softness: math.min(_maxBrushSoftness, stroke.radius),
    );
    _mask = next;
    await _regenerateMaskImage();
    _isDirty = true;
    _publish();
  }

  Future<void> _commitExtraStroke(
    ImageSubjectView extra,
    List<double> points,
  ) async {
    final previous = _extraMasks[extra.subject.id];
    if (previous == null && _brushMode == BrushMode.restore) return;

    final geometry = SubjectGeometry(
      sourceWidth: extra.sourceImage.width,
      sourceHeight: extra.sourceImage.height,
      cropRect: extra.subject.cropRect,
      transform: _requireProject().extraTransformOnFrame(
        extra.subject.id,
        _frameIndex,
      ),
    );
    final stroke = _strokeThroughGeometry(points, geometry);
    if (stroke == null) return;

    final pixelCount = extra.sourceImage.width * extra.sourceImage.height;
    _pushHistory();
    final next = previous == null
        ? (Uint8List(pixelCount)..fillRange(0, pixelCount, 255))
        : Uint8List.fromList(previous);
    bakeStroke(
      next,
      extra.sourceImage.width,
      extra.sourceImage.height,
      points: stroke.points,
      radius: stroke.radius,
      mode: _brushMode,
      softness: math.min(_maxBrushSoftness, stroke.radius),
    );
    await _applyExtraMask(extra.subject.id, next);
    _isDirty = true;
    _publish();
  }

  Future<void> _clearMask() async {
    _requireFrameImage();
    final extra = _selectedExtraSubject();
    _pushHistory();
    if (extra == null) {
      _mask = null;
      final frames = [..._requireProject().frames];
      frames[_frameIndex] = frames[_frameIndex].copyWith(
        maskImageName: () => null,
      );
      _project = _requireProject().copyWith(frames: frames);
      await _regenerateMaskImage();
    } else {
      await _applyExtraMask(extra.id, null);
    }
    _isDirty = true;
    _publish();
  }

  /// Copy-on-write mask refine. [createIfMissing] starts from a full-255
  /// buffer (invert); otherwise a missing mask is a no-op.
  Future<void> _mutateSelectedMask({
    required bool createIfMissing,
    required void Function(Uint8List mask, int width, int height) mutate,
  }) async {
    final extra = _selectedExtraView();
    if (extra != null) {
      final previous = _extraMasks[extra.subject.id];
      if (previous == null && !createIfMissing) return;
      final width = extra.sourceImage.width;
      final height = extra.sourceImage.height;
      _pushHistory();
      final next = previous == null
          ? (Uint8List(width * height)..fillRange(0, width * height, 255))
          : Uint8List.fromList(previous);
      mutate(next, width, height);
      await _applyExtraMask(extra.subject.id, next);
      _isDirty = true;
      _publish();
      return;
    }

    final source = _requireFrameImage();
    final previous = _mask;
    if (previous == null && !createIfMissing) return;
    _pushHistory();
    final next = previous == null
        ? (Uint8List(source.width * source.height)
            ..fillRange(0, source.width * source.height, 255))
        : Uint8List.fromList(previous);
    mutate(next, source.width, source.height);
    _mask = next;
    await _regenerateMaskImage();
    _isDirty = true;
    _publish();
  }

  /// Writes [mask] into the extra's live buffer and view. A null mask
  /// clears the cutout. On frame 0, updates [ImageSubject.maskImageName]
  /// when the first mask appears or when the cutout is cleared. On frame
  /// N>0, copy-on-write: sets that frame's placement `maskOverridden` and
  /// writes `subject_{id}_frame_NNN_mask.png` without changing the default.
  /// Does not push history — callers push first.
  Future<void> _applyExtraMask(String id, Uint8List? mask) async {
    _extraMasks[id] = mask;
    if (_frameIndex == 0) {
      await _applyDefaultExtraMask(id, mask);
    } else {
      await _applyOverriddenExtraMask(id, mask);
    }
  }

  Future<void> _applyDefaultExtraMask(String id, Uint8List? mask) async {
    final subject =
        _requireProject().imageSubjects[_requireImageSubjectIndex(id)];
    final named = mask == null
        ? subject.copyWith(maskImageName: () => null)
        : subject.maskImageName == null
        ? subject.copyWith(maskImageName: () => 'subject_${id}_mask.png')
        : subject;
    if (!identical(named, subject)) {
      _project = _requireProject().copyWith(
        imageSubjects: [
          for (final row in _requireProject().imageSubjects)
            row.id == id ? named : row,
        ],
      );
    }
    await _replaceExtraViewMask(id, mask, subject: named);
  }

  Future<void> _applyOverriddenExtraMask(String id, Uint8List? mask) async {
    final name = mask == null
        ? null
        : animatedExtraFrameMaskAssetName(id, _frameIndex);
    final project = _requireProject();
    final frames = [...project.frames];
    final current = frames[_frameIndex];
    final existing = current.extraPlacements[id];
    frames[_frameIndex] = current.copyWith(
      extraPlacements: {
        ...current.extraPlacements,
        id: ExtraFramePlacement(
          transform:
              existing?.transform ??
              project.extraTransformOnFrame(id, _frameIndex),
          visible: existing?.visible ?? true,
          maskOverridden: true,
          maskImageName: name,
        ),
      },
    );
    _project = project.copyWith(frames: frames);

    final view = _extraViewById(id);
    if (view != null && mask != null && name != null) {
      await _writeExtraMaskAsset(fileName: name, mask: mask, view: view);
      if (_disposed) return;
    }
    await _replaceExtraViewMask(id, mask, subject: view?.subject);
  }

  Future<void> _replaceExtraViewMask(
    String id,
    Uint8List? mask, {
    ImageSubject? subject,
  }) async {
    final view = _extraViewById(id);
    if (view == null) return;
    final maskImage = mask == null
        ? null
        : await _maskToImage(
            mask,
            view.sourceImage.width,
            view.sourceImage.height,
          );
    if (_disposed) {
      maskImage?.dispose();
      return;
    }
    view.maskImage?.dispose();
    _extraSubjectViews = [
      for (final row in _extraSubjectViews)
        row.subject.id == id
            ? ImageSubjectView(
                subject: subject ?? row.subject,
                sourceImage: row.sourceImage,
                maskImage: maskImage,
              )
            : row,
    ];
  }

  /// Maps a 512-space stroke onto the frame-space mask by inverting the
  /// frozen render chain. Null when the subject transform is degenerate.
  _SourceSpaceStroke? _strokeThroughGeometry(
    List<double> points,
    SubjectGeometry geometry,
  ) {
    if (!geometry.isInvertible) return null;

    final mapped = Float64List(points.length);
    for (var i = 0; i < points.length; i += 2) {
      final mappedPoint = geometry.canvasToSource(
        ui.Offset(points[i], points[i + 1]),
      );
      mapped[i] = mappedPoint.dx;
      mapped[i + 1] = mappedPoint.dy;
    }
    return _SourceSpaceStroke(
      mapped,
      geometry.canvasLengthToSource(_brushRadius),
    );
  }

  Future<void> _regenerateMaskImage() async {
    final source = _requireFrameImage();
    final mask = _mask;
    final image = mask == null
        ? null
        : await _maskToImage(mask, source.width, source.height);
    if (_disposed) {
      image?.dispose();
      return;
    }
    _maskImage?.dispose();
    _maskImage = image;
  }

  /// Rebuilds each extra view's [ImageSubjectView.maskImage] from the live
  /// [_extraMasks] buffer so undo/redo cannot leave a stale decoded mask.
  Future<void> _regenerateExtraMaskImages() async {
    for (var i = 0; i < _extraSubjectViews.length; i++) {
      final view = _extraSubjectViews[i];
      final id = view.subject.id;
      if (!_extraMasks.containsKey(id)) continue;
      final mask = _extraMasks[id];
      final maskImage = mask == null
          ? null
          : await _maskToImage(
              mask,
              view.sourceImage.width,
              view.sourceImage.height,
            );
      if (_disposed) {
        maskImage?.dispose();
        return;
      }
      view.maskImage?.dispose();
      _extraSubjectViews = [
        for (var j = 0; j < _extraSubjectViews.length; j++)
          j == i
              ? ImageSubjectView(
                  subject: _extraSubjectViews[j].subject,
                  sourceImage: _extraSubjectViews[j].sourceImage,
                  maskImage: maskImage,
                )
              : _extraSubjectViews[j],
      ];
    }
  }

  Future<ui.Image> _maskToImage(Uint8List mask, int width, int height) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(_maskToRgba(mask));
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    ui.Codec? codec;
    try {
      codec = await descriptor.instantiateCodec();
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
  }

  Uint8List _maskToRgba(Uint8List mask) {
    final rgba = Uint8List(mask.length * 4);
    for (var i = 0; i < mask.length; i++) {
      final base = i * 4;
      rgba[base] = 255;
      rgba[base + 1] = 255;
      rgba[base + 2] = 255;
      rgba[base + 3] = mask[i];
    }
    return rgba;
  }

  // --- Project mutations + history --------------------------------------

  void _mutateProject(
    AnimatedEditorProject Function(AnimatedEditorProject project) mutate,
  ) {
    final project = _requireProject();
    _pushHistory();
    _project = mutate(project);
    _syncExtraViewsWithProject();
    _isDirty = true;
    _publish();
  }

  void _pushHistory() {
    stopPlayback();
    _previewGestureOpen = false;
    _undoStack.add(_captureHistory());
    if (_undoStack.length > _historyLimit) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  /// Starts a slider drag's single history entry, unless one is already open.
  void _openPreviewGesture() {
    if (_previewGestureOpen) return;
    _pushHistory();
    _previewGestureOpen = true;
  }

  _HistorySnapshot _captureHistory() {
    final project = _requireProject();
    final mask = _mask;
    return _HistorySnapshot(
      frame: project.frames[_frameIndex],
      outline: project.outline,
      playbackMode: project.playbackMode,
      playbackSpeed: project.playbackSpeed,
      mask: mask == null ? null : Uint8List.fromList(mask),
      imageSubjects: List<ImageSubject>.from(project.imageSubjects),
      extraMasks: {
        for (final entry in _extraMasks.entries)
          entry.key: entry.value == null
              ? null
              : Uint8List.fromList(entry.value!),
      },
      subjectTransform: project.subjectTransform,
      cropRect: project.cropRect,
    );
  }

  void _applyHistorySnapshot(_HistorySnapshot entry) {
    final project = _requireProject();
    final frames = [...project.frames];
    frames[_frameIndex] = entry.frame;
    _project = project.copyWith(
      frames: frames,
      outline: entry.outline,
      imageSubjects: entry.imageSubjects,
      playbackMode: entry.playbackMode,
      playbackSpeed: entry.playbackSpeed,
      subjectTransform: entry.subjectTransform,
      cropRect: () => entry.cropRect,
    );
    final mask = entry.mask;
    _mask = mask == null ? null : Uint8List.fromList(mask);
    _extraMasks
      ..clear()
      ..addAll({
        for (final row in entry.extraMasks.entries)
          row.key: row.value == null ? null : Uint8List.fromList(row.value!),
      });
    _syncExtraViewsWithProject();
    _dropMissingTextSelection();
  }

  /// Undo can restore a frame that predates the selected text layer; keeping
  /// the id would leave the canvas with a handle on nothing.
  void _dropMissingTextSelection() {
    final layers = _requireProject().textLayersOnFrame(_frameIndex);
    bool isMissing(String? id) =>
        id != null && !layers.any((layer) => layer.id == id);
    if (isMissing(_selectedTextLayerId)) {
      _selectedTextLayerId = null;
    }
    if (isMissing(_editingTextLayerId)) {
      _editingTextLayerId = null;
    }
  }

  void _stashCurrentHistory() {
    _previewGestureOpen = false;
    _historyByFrame[_frameIndex] = _FrameHistory(_undoStack, _redoStack);
  }

  void _restoreHistoryFor(int index) {
    _previewGestureOpen = false;
    final saved = _historyByFrame[index];
    if (saved != null) {
      _undoStack = saved.undo;
      _redoStack = saved.redo;
    } else {
      _undoStack = [];
      _redoStack = [];
    }
  }

  // --- Persistence -------------------------------------------------------

  Future<void> _save() async {
    _isSaving = true;
    _publish();
    try {
      await _flushCurrentMask();
      await _flushExtraMasks();
      final sticker = await _export.renderAndSave(
        packIdentifier: arg.packIdentifier,
        stickerId: arg.stickerId,
        project: _requireProject(),
      );
      final encoded = await _storage.readBytes(sticker.filePath);
      _lastEncodedBytes = encoded.length;
      _isDirty = false;
    } finally {
      _isSaving = false;
      _publish();
    }
  }

  // --- Plumbing ----------------------------------------------------------

  Future<T> _serialize<T>(Future<T> Function() action) {
    final previous = _mutations;
    final completer = Completer<void>();
    _mutations = completer.future;
    return previous.then((_) => action()).whenComplete(completer.complete);
  }

  void _publish() {
    if (_disposed) return;
    state = AsyncValue.data(_snapshot());
  }

  AnimatedEditorSession _snapshot() {
    final project = _requireProject();
    return AnimatedEditorSession(
      project: project,
      frameIndex: _frameIndex,
      frameImage: _requireFrameImage(),
      maskImage: _maskImage,
      tool: _tool,
      brushMode: _brushMode,
      brushRadius: _brushRadius,
      canUndo: _undoStack.isNotEmpty,
      canRedo: _redoStack.isNotEmpty,
      isSegmenting: _isSegmenting,
      isDirty: _isDirty,
      isSaving: _isSaving,
      lastError: _lastError,
      isPlaying: _isPlaying,
      extraSubjects: [
        for (final view in _extraSubjectViews)
          if (project.isExtraVisibleOnFrame(view.subject.id, _frameIndex))
            ImageSubjectView(
              subject: view.subject.copyWith(
                transform: project.extraTransformOnFrame(
                  view.subject.id,
                  _frameIndex,
                ),
                maskImageName: () => project.extraMaskImageNameOnFrame(
                  view.subject.id,
                  _frameIndex,
                ),
              ),
              sourceImage: view.sourceImage,
              maskImage: view.maskImage,
            ),
      ],
      selectedImageSubjectId: _selectedImageSubjectId,
      drawStrokes: project.drawStrokesOnFrame(_frameIndex),
      textLayers: project.textLayersOnFrame(_frameIndex),
      selectedTextLayerId: _selectedTextLayerId,
      editingTextLayerId: _editingTextLayerId,
      drawBrushKind: _drawBrushKind,
      drawBrushWidth: _drawBrushWidth,
      drawColorArgb: _drawColorArgb,
      lastEncodedBytes: _lastEncodedBytes,
      onionSkinEnabled: _onionSkinEnabled,
      keepComponentArmed: _keepComponentArmed,
      onionPreviousImage: _onionPreviousImage,
      onionNextImage: _onionNextImage,
    );
  }

  AnimatedEditorProject _requireProject() {
    final project = _project;
    if (project == null) {
      throw StateError('The editor session has no project loaded yet');
    }
    return project;
  }

  ui.Image _requireFrameImage() {
    final source = _frameImage;
    if (source == null) {
      throw StateError('The editor session has no frame image loaded yet');
    }
    return source;
  }

  int _requireTextLayerIndex(String id) {
    final index = _requireProject()
        .textLayersOnFrame(_frameIndex)
        .indexWhere((layer) => layer.id == id);
    if (index < 0) {
      throw StateError('No text layer "$id" in this editor project');
    }
    return index;
  }

  int _requireImageSubjectIndex(String id) {
    final index = _requireProject().imageSubjects.indexWhere(
      (row) => row.id == id,
    );
    if (index < 0) {
      throw StateError('No image subject "$id" in this editor project');
    }
    return index;
  }

  Future<void> _loadExistingExtraViews() async {
    final next = <ImageSubjectView>[];
    for (final subject in _requireProject().imageSubjects) {
      final view = await _tryLoadExtraView(subject);
      if (view == null) continue;
      if (_disposed) {
        view.sourceImage.dispose();
        view.maskImage?.dispose();
        for (final loaded in next) {
          loaded.sourceImage.dispose();
          loaded.maskImage?.dispose();
        }
        return;
      }
      next.add(view);
    }
    _disposeExtraViews();
    _extraSubjectViews = next;
  }

  Future<ImageSubjectView?> _tryLoadExtraView(ImageSubject subject) async {
    ui.Image? source;
    ui.Image? maskImage;
    try {
      source = await _decodeImage(
        await _readEditorAsset(subject.sourceImageName),
      );
      Uint8List? mask;
      if (_extraMasks.containsKey(subject.id)) {
        mask = _extraMasks[subject.id];
      } else {
        final maskName = subject.maskImageName;
        if (maskName != null) {
          try {
            mask = await _readMaskAsset(maskName, source);
            _extraMasks[subject.id] = mask;
          } catch (_) {
            // Source exists; a missing mask still shows the extra.
          }
        }
        if (!_extraMasks.containsKey(subject.id)) {
          _extraMasks[subject.id] = null;
        }
      }
      if (mask != null) {
        maskImage = await _maskToImage(mask, source.width, source.height);
      }
      return ImageSubjectView(
        subject: subject,
        sourceImage: source,
        maskImage: maskImage,
      );
    } catch (_) {
      source?.dispose();
      maskImage?.dispose();
      return null;
    }
  }

  void _syncExtraViewsWithProject() {
    final subjects = _requireProject().imageSubjects;
    final byId = <String, ImageSubjectView>{
      for (final view in _extraSubjectViews) view.subject.id: view,
    };
    final next = <ImageSubjectView>[];
    final kept = <String>{};
    for (final subject in subjects) {
      final view = byId[subject.id];
      if (view == null) continue;
      kept.add(subject.id);
      if (identical(view.subject, subject)) {
        next.add(view);
      } else {
        next.add(
          ImageSubjectView(
            subject: subject,
            sourceImage: view.sourceImage,
            maskImage: view.maskImage,
          ),
        );
      }
    }
    for (final view in _extraSubjectViews) {
      if (!kept.contains(view.subject.id)) {
        view.sourceImage.dispose();
        view.maskImage?.dispose();
      }
    }
    _extraSubjectViews = next;
    final selected = _selectedImageSubjectId;
    if (selected != null && !subjects.any((row) => row.id == selected)) {
      _selectedImageSubjectId = null;
    }
  }

  Future<void> _reloadMissingExtraViews() async {
    final subjects = _requireProject().imageSubjects;
    final have = {for (final view in _extraSubjectViews) view.subject.id};
    var changed = false;
    for (final subject in subjects) {
      if (have.contains(subject.id)) continue;
      final view = await _tryLoadExtraView(subject);
      if (view == null) continue;
      if (_disposed) {
        view.sourceImage.dispose();
        view.maskImage?.dispose();
        return;
      }
      if (!_requireProject().imageSubjects.any((row) => row.id == subject.id) ||
          _extraSubjectViews.any((row) => row.subject.id == subject.id)) {
        view.sourceImage.dispose();
        view.maskImage?.dispose();
        continue;
      }
      _extraSubjectViews = [..._extraSubjectViews, view];
      changed = true;
    }
    if (changed) {
      _syncExtraViewsWithProject();
    }
  }

  void _disposeExtraViewById(String id) {
    final index = _extraSubjectViews.indexWhere(
      (view) => view.subject.id == id,
    );
    if (index < 0) return;
    final view = _extraSubjectViews[index];
    _extraSubjectViews = [
      for (var i = 0; i < _extraSubjectViews.length; i++)
        if (i != index) _extraSubjectViews[i],
    ];
    view.sourceImage.dispose();
    view.maskImage?.dispose();
  }

  void _resetSessionState() {
    _cancelPlayTimer();
    _disposed = false;
    _frameImage?.dispose();
    _frameImage = null;
    _maskImage?.dispose();
    _maskImage = null;
    _mask = null;
    _project = null;
    _frameIndex = 0;
    _undoStack = [];
    _redoStack = [];
    _historyByFrame.clear();
    _previewGestureOpen = false;
    _tool = EditorTool.cutout;
    _brushMode = BrushMode.erase;
    _brushRadius = _defaultBrushRadius;
    _isSegmenting = false;
    _isDirty = false;
    _isSaving = false;
    _lastError = null;
    _isPlaying = false;
    _disposeExtraViews();
    _extraMasks.clear();
    _selectedImageSubjectId = null;
    _selectedTextLayerId = null;
    _editingTextLayerId = null;
    _drawBrushKind = DrawBrushKind.pen;
    _drawBrushWidth = defaultDrawBrushWidth;
    _drawColorArgb = 0xFFFFFFFF;
    _lastEncodedBytes = null;
    _onionSkinEnabled = false;
    _keepComponentArmed = false;
    _disposeOnionImages();
    _mutations = Future<void>.value();
  }

  void _disposeExtraViews() {
    for (final view in _extraSubjectViews) {
      view.sourceImage.dispose();
      view.maskImage?.dispose();
    }
    _extraSubjectViews = [];
  }

  void _disposeOnionImages() {
    _onionPreviousImage?.dispose();
    _onionPreviousImage = null;
    _onionNextImage?.dispose();
    _onionNextImage = null;
  }

  /// Loads previous/next **timeline** neighbors. No-op while playing or
  /// when onion skin is off. Callers already inside [_serialize] await
  /// this directly — do not re-enter [_serialize] from here.
  Future<void> _loadOnionNeighbors() async {
    if (!_onionSkinEnabled || _isPlaying || _disposed) return;
    final project = _requireProject();
    final playable = project.playableFrameIndices;
    final previousIndex = onionPreviousIndex(playable, _frameIndex);
    final nextIndex = onionNextIndex(playable, _frameIndex);

    final previous = previousIndex == null
        ? null
        : await _tryDecodeFrameSource(project, previousIndex);
    if (_disposed || !_onionSkinEnabled || _isPlaying) {
      previous?.dispose();
      return;
    }
    final next = nextIndex == null
        ? null
        : await _tryDecodeFrameSource(project, nextIndex);
    if (_disposed || !_onionSkinEnabled || _isPlaying) {
      previous?.dispose();
      next?.dispose();
      return;
    }

    _onionPreviousImage?.dispose();
    _onionNextImage?.dispose();
    _onionPreviousImage = previous;
    _onionNextImage = next;
    _publish();
  }

  Future<ui.Image?> _tryDecodeFrameSource(
    AnimatedEditorProject project,
    int index,
  ) async {
    try {
      return await _decodeImage(
        await _readEditorAsset(project.frames[index].sourceImageName),
      );
    } catch (_) {
      return null;
    }
  }

  void _handleDispose() {
    _cancelPlayTimer();
    _disposed = true;
    _isPlaying = false;
    _frameImage?.dispose();
    _frameImage = null;
    _maskImage?.dispose();
    _maskImage = null;
    _disposeOnionImages();
    _disposeExtraViews();
    _extraMasks.clear();
  }

  ImageSubjectView? _extraViewById(String id) {
    for (final view in _extraSubjectViews) {
      if (view.subject.id == id) return view;
    }
    return null;
  }

  ImageSubjectView? _selectedExtraView() {
    final id = _selectedImageSubjectId;
    if (id == null) return null;
    return _extraViewById(id);
  }

  ImageSubject? _selectedExtraSubject() {
    final id = _selectedImageSubjectId;
    if (id == null) return null;
    for (final row in _requireProject().imageSubjects) {
      if (row.id == id) return row;
    }
    return null;
  }

  /// Unrotated destRect approximation: [center] zeros the offset; edges
  /// set the axis so destRect + offset touches that side of the 512 frame.
  ui.Offset _alignedOffset(
    LayerTransform current,
    SubjectGeometry geometry,
    SubjectAlign align,
  ) {
    if (align == SubjectAlign.center) return ui.Offset.zero;
    final dest = geometry.destRect;
    var dx = current.offset.dx;
    var dy = current.offset.dy;
    switch (align) {
      case SubjectAlign.center:
        return ui.Offset.zero;
      case SubjectAlign.left:
        dx = 0 - dest.left;
      case SubjectAlign.right:
        dx = SubjectGeometry.canvasSide - dest.right;
      case SubjectAlign.top:
        dy = 0 - dest.top;
      case SubjectAlign.bottom:
        dy = SubjectGeometry.canvasSide - dest.bottom;
    }
    return ui.Offset(dx, dy);
  }

  bool _sameOffset(ui.Offset a, ui.Offset b) => a.dx == b.dx && a.dy == b.dy;
}

/// One undo/redo step for the active frame only: its [FrameEditState],
/// the project-wide outline / extras / primary transform / crop, and a
/// copy of the mask buffer.
class _HistorySnapshot {
  const _HistorySnapshot({
    required this.frame,
    required this.outline,
    required this.playbackMode,
    required this.playbackSpeed,
    required this.mask,
    required this.imageSubjects,
    required this.extraMasks,
    required this.subjectTransform,
    required this.cropRect,
  });

  final FrameEditState frame;
  final OutlineSettings outline;
  final PlaybackMode playbackMode;
  final double playbackSpeed;
  final Uint8List? mask;
  final List<ImageSubject> imageSubjects;
  final Map<String, Uint8List?> extraMasks;
  final LayerTransform subjectTransform;
  final CropRect? cropRect;
}

/// Stashed undo/redo stacks for one frame while another is active.
class _FrameHistory {
  const _FrameHistory(this.undo, this.redo);

  final List<_HistorySnapshot> undo;
  final List<_HistorySnapshot> redo;
}

/// A stroke mapped into frame-pixel space, with the brush radius converted
/// to match.
class _SourceSpaceStroke {
  const _SourceSpaceStroke(this.points, this.radius);

  final List<double> points;
  final double radius;
}

final animatedEditorControllerProvider = AsyncNotifierProvider.autoDispose
    .family<
      AnimatedEditorController,
      AnimatedEditorSession,
      AnimatedEditorArgs
    >(AnimatedEditorController.new);

abstract final class AnimatedEditorDeps {
  static PackDao dao(Ref ref) => ref.read(packDaoProvider);
  static FileStorageService storage(Ref ref) =>
      ref.read(fileStorageServiceProvider);
  static SegmentationService segmentation(Ref ref) =>
      ref.read(segmentationServiceProvider);
  static AnimatedEditorBootstrap bootstrap(Ref ref) =>
      ref.read(animatedEditorBootstrapProvider);
  static AnimatedEditorExportService export(Ref ref) =>
      ref.read(animatedEditorExportServiceProvider);
}
