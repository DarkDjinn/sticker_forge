/// FROZEN INTERFACE — the editor's session controller. Implemented in M5 T5.
///
/// Owns the in-memory working state (decoded source image, live mask buffer,
/// EditorProject document), the undo/redo stack, and persistence of editor
/// assets. UI widgets read [EditorSession] and call the mutation methods;
/// they never touch mask bytes directly.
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
import 'editor_project.dart';
import 'mask_ops.dart';
import 'segmentation_service.dart';
import 'subject_geometry.dart';

/// Editor asset file names (see [FileStorageService.saveEditorAssetBytes]).
const String _sourceAssetName = 'source.png';
const String _maskAssetName = 'mask.png';

/// Undo depth; the oldest entry is dropped once the stack is full.
const int _historyLimit = 20;

/// Longest-side cap for the decoded source image. Segmentation builds float
/// tensors over the whole frame — a 50MP camera photo needs a ~600MB
/// allocation, which OOM-kills the app on device. Export renders at 512, so
/// 2048 keeps 4x supersampling headroom. Applied at bootstrap (before
/// source.png is written), so masks and re-edit assets always match.
const int _maxSourceDimension = 2048;

const double _defaultBrushRadius = 24.0;

/// Brush edge feathering, in the same space as the radius handed to
/// [bakeStroke]; capped at the radius so a small brush still reaches full
/// coverage at its centre.
const double _maxBrushSoftness = 2.0;

const String _defaultTextLayerText = 'Tap to edit';

/// Shown when segmentation fails in a way the engine didn't describe itself.
const String _genericSegmentationFailure =
    'Auto cutout failed — you can still cut out manually.';

/// Shown when the engine ran but found no foreground subject.
const String _noSubjectFoundMessage =
    'Couldn\'t find a subject — erase the background yourself.';

/// Which tool is active; drives canvas gesture interpretation and the tool
/// panel shown.
///
/// [crop]: the canvas shows the FULL raw source (no mask/outline/text)
/// with the working crop rect overlaid; single-finger drags move/resize the
/// rect (corner/edge/inside, chosen at gesture start), two fingers navigate
/// the viewport, and each finished gesture commits exactly one
/// [EditorController.setCropRect]. The rect lives in SOURCE pixel space
/// (see [CropRect]), is clamped to the source bounds and to a minimum side
/// of [minCropSourcePx].
enum EditorTool { cutout, crop, transform, outline, text, draw, image }

/// Aligns the selected subject's destRect to an edge (or the centre) of the
/// 512 frame. [center] zeros [LayerTransform.offset]; edges set one axis so
/// the unrotated destRect touches that side.
enum SubjectAlign { center, left, right, top, bottom }

/// Minimum crop side, in source image pixels.
const double minCropSourcePx = 16.0;

/// Default draw-tool stroke width in 512-space.
const double defaultDrawBrushWidth = 12.0;

/// Immutable snapshot the UI renders each frame.
class EditorSession {
  const EditorSession({
    required this.project,
    required this.sourceImage,
    required this.maskImage,
    required this.tool,
    required this.brushMode,
    required this.brushRadius,
    required this.canUndo,
    required this.canRedo,
    required this.isSegmenting,
    required this.selectedTextLayerId,
    this.editingTextLayerId,
    this.selectedImageSubjectId,
    this.extraSubjects = const [],
    this.drawBrushKind = DrawBrushKind.pen,
    this.drawBrushWidth = defaultDrawBrushWidth,
    this.drawColorArgb = 0xFFFFFFFF,
    required this.isDirty,
    this.lastEncodedBytes,
    this.keepComponentArmed = false,
  });

  final EditorProject project;

  /// Decoded source (post-crop rendering happens in the painter).
  final ui.Image sourceImage;

  /// Live mask rendered as an image for compositing; regenerated after each
  /// baked stroke / segmentation / mask reset. Null = no cutout.
  final ui.Image? maskImage;

  final EditorTool tool;
  final BrushMode brushMode;
  final double brushRadius;
  final bool canUndo;
  final bool canRedo;
  final bool isSegmenting;
  final String? selectedTextLayerId;

  /// Layer whose on-canvas [TextField] is focused. Not persisted.
  final String? editingTextLayerId;

  /// Extra subject Cutout / Crop / Transform / Outline currently edit.
  /// Null = the primary subject (existing source/mask).
  final String? selectedImageSubjectId;

  /// Decoded extra subjects, same order as [EditorProject.imageSubjects].
  final List<ImageSubjectView> extraSubjects;

  /// Draw-tool brush; not a history entry.
  final DrawBrushKind drawBrushKind;
  final double drawBrushWidth;
  final int drawColorArgb;

  /// Unsaved changes exist (drives the save button / leave confirmation).
  final bool isDirty;

  /// Last successful encode size, or the on-disk sticker size after load.
  final int? lastEncodedBytes;

  /// Next cutout tap keeps that mask island. Session-only.
  final bool keepComponentArmed;

  /// The extra [selectedImageSubjectId] refers to, or null when editing
  /// the primary.
  ImageSubjectView? get selectedExtra {
    final id = selectedImageSubjectId;
    if (id == null) return null;
    for (final extra in extraSubjects) {
      if (extra.subject.id == id) return extra;
    }
    return null;
  }

  CropRect? get editingCropRect {
    final extra = selectedExtra;
    return extra == null ? project.cropRect : extra.subject.cropRect;
  }

  LayerTransform get editingTransform {
    final extra = selectedExtra;
    return extra == null ? project.subjectTransform : extra.subject.transform;
  }

  OutlineSettings get editingOutline {
    final extra = selectedExtra;
    return extra == null ? project.outline : extra.subject.outline;
  }

  /// Color grade for the selected extra, or the primary when none is selected.
  SubjectAdjust get editingAdjust {
    final extra = selectedExtra;
    return extra == null ? project.adjust : extra.subject.adjust;
  }
}

/// Runtime view of one [ImageSubject]: document row plus decoded images.
class ImageSubjectView {
  const ImageSubjectView({
    required this.subject,
    required this.sourceImage,
    required this.maskImage,
  });

  final ImageSubject subject;
  final ui.Image sourceImage;
  final ui.Image? maskImage;
}

/// One controller per open editor. Family arg: (packId, stickerId) where
/// stickerId is the DRAFT id for new stickers (uuid minted by the opener) —
/// editor assets are stored under it either way.
class EditorController extends AsyncNotifier<EditorSession> {
  EditorController(this.arg);

  final EditorArgs arg;

  late PackDao _dao;
  late FileStorageService _storage;
  late SegmentationService _segmentation;

  EditorProject? _project;
  ui.Image? _sourceImage;
  ui.Image? _maskImage;

  /// Live mask in SOURCE pixel space (same dims as [_sourceImage]), per the
  /// frozen render semantics. Null = no cutout.
  Uint8List? _mask;

  /// Live extra masks, keyed by [ImageSubject.id]. A present null value
  /// means "this extra has no cutout"; a missing key is loaded from disk
  /// the next time views are rebuilt.
  final Map<String, Uint8List?> _extraMasks = {};

  EditorTool _tool = EditorTool.cutout;
  BrushMode _brushMode = BrushMode.erase;
  double _brushRadius = _defaultBrushRadius;
  String? _selectedTextLayerId;
  String? _editingTextLayerId;
  DrawBrushKind _drawBrushKind = DrawBrushKind.pen;
  double _drawBrushWidth = defaultDrawBrushWidth;
  int _drawColorArgb = 0xFFFFFFFF;
  String? _selectedImageSubjectId;
  List<ImageSubjectView> _extraSubjectViews = const [];
  bool _isSegmenting = false;
  bool _isDirty = false;

  /// A slider drag is in progress, so its history entry already exists (see
  /// [previewSubjectAdjust]).
  bool _previewGestureOpen = false;
  String? _lastError;
  bool _disposed = false;
  int? _lastEncodedBytes;
  bool _keepComponentArmed = false;

  /// Undo entries hold the state BEFORE each mutation, so an empty stack is
  /// exactly "nothing to undo past the state [build] produced".
  final List<_HistorySnapshot> _undoStack = [];
  final List<_HistorySnapshot> _redoStack = [];

  /// Mask mutations read-modify-write the live buffer across `await`s (image
  /// regeneration), so they run one at a time in call order.
  Future<void> _mutations = Future<void>.value();

  /// Loads an existing sticker's projectJson (re-edit) or bootstraps a new
  /// project from [EditorArgs.initialImageBytes] (first open): decodes,
  /// stores source.png as an editor asset, runs auto-segmentation when
  /// available (isSegmenting true meanwhile; failure = no mask + surface
  /// via [takeLastError]).
  @override
  Future<EditorSession> build() async {
    _resetSessionState();
    _dao = EditorDeps.dao(ref);
    _storage = EditorDeps.storage(ref);
    _segmentation = EditorDeps.segmentation(ref);
    ref.onDispose(_handleDispose);

    final initialImageBytes = arg.initialImageBytes;
    if (initialImageBytes == null) {
      await _loadSavedProject();
      return _snapshot();
    }

    await _bootstrapNewProject(initialImageBytes);
    if (await _segmentation.isAvailable) {
      _isSegmenting = true;
      // Deferred to the event queue so the state Riverpod publishes for the
      // session returned below lands first — the segmentation result has to
      // supersede it, not the other way round.
      unawaited(Future<void>(() => _serialize(_runInitialSegmentation)));
    }
    return _snapshot();
  }

  // --- Tool + brush selection (no history entries) ---
  void selectTool(EditorTool tool) {
    if (_tool == tool) return;
    if (_tool == EditorTool.text && tool != EditorTool.text) {
      _editingTextLayerId = null;
    }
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

  // --- Mutations (each pushes ONE history entry) ---

  /// Bakes a finished brush stroke (512-space points) into the selected
  /// subject's mask (extra when [selectedImageSubjectId] is set).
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
    return _serialize(() => _commitStroke(points));
  }

  /// Re-runs auto segmentation on the selected subject.
  Future<void> rerunSegmentation() => _serialize(_rerunSegmentation);

  /// Clears the selected subject's cutout (fully opaque).
  Future<void> clearMask() => _serialize(_clearMask);

  /// Writes the selected extra's transform, or the primary when
  /// [selectedImageSubjectId] is null.
  void setSubjectTransform(LayerTransform transform) {
    final extra = _selectedExtraSubject();
    if (extra == null) {
      _mutateProject(
        (project) => project.copyWith(subjectTransform: transform),
      );
      return;
    }
    updateImageSubject(extra.copyWith(transform: transform));
  }

  /// Writes the selected extra's crop, or the primary when
  /// [selectedImageSubjectId] is null.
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
    final extra = _selectedExtraSubject();
    if (extra == null) {
      _mutateProject((project) => project.copyWith(cropRect: () => rect));
      return;
    }
    updateImageSubject(extra.copyWith(cropRect: () => rect));
  }

  /// Writes the selected extra's outline, or the primary when
  /// [selectedImageSubjectId] is null.
  void setOutline(OutlineSettings outline) {
    final extra = _selectedExtraSubject();
    if (extra == null) {
      _mutateProject((project) => project.copyWith(outline: outline));
      return;
    }
    updateImageSubject(extra.copyWith(outline: outline));
  }

  /// Adds a layer with default text 'Tap to edit' centered; returns its id
  /// and selects it.
  String addTextLayer() {
    final existing = _requireProject().textLayers;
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
    _mutateProject(
      (project) => project.copyWith(textLayers: [...existing, layer]),
    );
    return id;
  }

  void updateTextLayer(TextLayer layer) {
    final index = _requireTextLayerIndex(layer.id);
    _mutateProject((project) {
      final layers = [...project.textLayers];
      layers[index] = layer;
      return project.copyWith(textLayers: layers);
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
      final layers = [...project.textLayers];
      layers.removeAt(index);
      return project.copyWith(textLayers: layers);
    });
  }

  /// Picks bytes become a new extra subject: decode (max 2048), save
  /// `subject_{id}.png`, append centered (default [LayerTransform]), select
  /// it, run auto-cutout (same banners as the primary). Returns the id.
  ///
  /// One history entry covers the add **and** the following cutout, so undo
  /// returns to "no extra". Extra masks are written to disk at segment time;
  /// [persistWorkingState] still only persists the primary mask.
  Future<String> addImageSubject(Uint8List bytes) =>
      _serialize(() => _addImageSubject(bytes));

  /// Null selects the primary subject. No history entry.
  void selectImageSubject(String? id) {
    if (id != null) {
      _requireImageSubjectIndex(id);
    }
    if (_selectedImageSubjectId == id) return;
    _selectedImageSubjectId = id;
    _publish();
  }

  /// Appends a finished draw stroke. One history entry. Does not touch the
  /// cutout mask.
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
    _mutateProject(
      (project) =>
          project.copyWith(drawStrokes: [...project.drawStrokes, stroke]),
    );
  }

  void clearDrawStrokes() {
    if (_requireProject().drawStrokes.isEmpty) return;
    _mutateProject((project) => project.copyWith(drawStrokes: const []));
  }

  void updateImageSubject(ImageSubject subject) {
    final index = _requireImageSubjectIndex(subject.id);
    _mutateProject((project) {
      final layers = [...project.imageSubjects];
      layers[index] = subject;
      return project.copyWith(imageSubjects: layers);
    });
    if (_syncExtraView(index, subject)) _publish();
  }

  /// Re-points the decoded view at [index] to the edited document row so
  /// painters see the change without reloading images. False when that extra
  /// has no view yet (nothing to publish).
  bool _syncExtraView(int index, ImageSubject subject) {
    if (index >= _extraSubjectViews.length) return false;
    final previous = _extraSubjectViews[index];
    _extraSubjectViews = [
      for (var i = 0; i < _extraSubjectViews.length; i++)
        i == index
            ? ImageSubjectView(
                subject: subject,
                sourceImage: previous.sourceImage,
                maskImage: previous.maskImage,
              )
            : _extraSubjectViews[i],
    ];
    return true;
  }

  void removeImageSubject(String id) {
    final index = _requireImageSubjectIndex(id);
    if (_selectedImageSubjectId == id) {
      _selectedImageSubjectId = null;
    }
    _extraMasks.remove(id);
    _disposeExtraViewAt(index);
    _mutateProject((project) {
      final layers = [...project.imageSubjects];
      layers.removeAt(index);
      return project.copyWith(imageSubjects: layers);
    });
    // Assets stay on disk so undo can reload the extra. Orphans are
    // harmless next to source.png / mask.png.
  }

  /// Writes adjust on the selected extra, or the primary when
  /// [selectedImageSubjectId] is null. One history entry.
  void setSubjectAdjust(SubjectAdjust adjust) {
    final extra = _selectedExtraSubject();
    if (extra == null) {
      _mutateProject((project) => project.copyWith(adjust: adjust));
      return;
    }
    updateImageSubject(extra.copyWith(adjust: adjust));
  }

  // --- Preview gestures (one history entry per drag) ---

  /// Live slider preview of the selected subject's adjust (primary or
  /// selected extra — same target rule as [setSubjectAdjust]). The FIRST
  /// preview call after the last [endPreviewGesture] (or since any other
  /// history-pushing edit) pushes exactly one history entry capturing the
  /// pre-drag state; subsequent calls until [endPreviewGesture] push none.
  /// Marks dirty, publishes.
  void previewSubjectAdjust(SubjectAdjust adjust) {
    final extra = _selectedExtraSubject();
    if (extra == null) {
      _previewProject((project) => project.copyWith(adjust: adjust));
      return;
    }
    _previewImageSubject(extra.copyWith(adjust: adjust));
  }

  /// Same contract as [previewSubjectAdjust], for the outline of the selected
  /// extra, or the primary (project-wide) outline when none is selected —
  /// the same target rule as [setOutline].
  void previewOutline(OutlineSettings outline) {
    final extra = _selectedExtraSubject();
    if (extra == null) {
      _previewProject((project) => project.copyWith(outline: outline));
      return;
    }
    _previewImageSubject(extra.copyWith(outline: outline));
  }

  /// Closes the open preview gesture so the next preview starts a new entry.
  /// Safe to call when no gesture is open. Does not push history or publish.
  void endPreviewGesture() {
    _previewGestureOpen = false;
  }

  /// Replaces [EditorProject.layerOrder] with [bottomToTop] (ids). One
  /// history entry. Does not validate beyond storing the list; painters
  /// use [resolvedLayerPaintOrder].
  void setLayerOrder(List<String> bottomToTop) {
    _mutateProject(
      (project) =>
          project.copyWith(layerOrder: () => List<String>.of(bottomToTop)),
    );
  }

  /// Duplicates the selected extra (new files + new id, offset +16,+16) or
  /// the selected text layer (new id, offset +16,+16). Selects the copy.
  /// Returns the new id. Throws [StateError] if neither an extra nor a text
  /// layer is selected (primary cannot duplicate as primary).
  Future<String> duplicateSelectedLayer() =>
      _serialize(_duplicateSelectedLayer);

  /// Nudges the selected subject's [LayerTransform.offset] so its destRect
  /// aligns to the 512 frame ([SubjectGeometry]). One history entry.
  /// No-op (no history) when the offset is already the aligned value.
  void alignSelectedSubject(SubjectAlign align) {
    final extraId = _selectedImageSubjectId;
    if (extraId != null) {
      final extra = _selectedExtraView();
      if (extra == null) {
        throw StateError('No decoded extra "$extraId" to align');
      }
      final geometry = SubjectGeometry(
        sourceWidth: extra.sourceImage.width,
        sourceHeight: extra.sourceImage.height,
        cropRect: extra.subject.cropRect,
        transform: extra.subject.transform,
      );
      final next = extra.subject.transform.copyWith(
        offset: _alignedOffset(extra.subject.transform, geometry, align),
      );
      if (_sameOffset(next.offset, extra.subject.transform.offset)) return;
      updateImageSubject(extra.subject.copyWith(transform: next));
      return;
    }

    final project = _requireProject();
    final geometry = SubjectGeometry.of(project, _requireSourceImage());
    final next = project.subjectTransform.copyWith(
      offset: _alignedOffset(project.subjectTransform, geometry, align),
    );
    if (_sameOffset(next.offset, project.subjectTransform.offset)) return;
    _mutateProject((current) => current.copyWith(subjectTransform: next));
  }

  /// [invertMask] on the selected subject's mask. If the selected extra has
  /// no mask yet, start from a full-255 mask the size of its source.
  /// Primary with no mask: start from full-255 the size of [sourceImage].
  Future<void> invertSelectedMask() => _serialize(
    () => _mutateSelectedMask(
      createIfMissing: true,
      mutate: (mask, _, _) => invertMask(mask),
    ),
  );

  /// [featherMask] radius 8 on the selected mask. No-op (no history) if
  /// there is no mask.
  Future<void> featherSelectedMask() => _serialize(
    () => _mutateSelectedMask(
      createIfMissing: false,
      mutate: (mask, width, height) =>
          featherMask(mask, width, height, radius: 8),
    ),
  );

  /// [keepConnectedComponent] at source pixel ([seedX], [seedY]). No-op if
  /// no mask. Disarms tap-to-keep whether the keep wrote or no-op'd.
  Future<void> keepSelectedMaskComponent(int seedX, int seedY) =>
      _serialize(() async {
        await _mutateSelectedMask(
          createIfMissing: false,
          mutate: (mask, width, height) =>
              keepConnectedComponent(mask, width, height, seedX, seedY),
        );
        setKeepComponentArmed(false);
      });

  /// Session-only; no history.
  void setKeepComponentArmed(bool armed) {
    if (_keepComponentArmed == armed) return;
    _keepComponentArmed = armed;
    _publish();
  }

  /// Session-only; no history.
  void rememberEncodedBytes(int bytes) {
    if (_lastEncodedBytes == bytes) return;
    _lastEncodedBytes = bytes;
    _publish();
  }

  // --- History (bounded at 20 entries; oldest dropped) ---
  Future<void> undo() => _serialize(_undo);

  Future<void> redo() => _serialize(_redo);

  /// Persists the current primary mask, extra masks, and project.
  /// Does NOT touch the Sticker row, and does NOT clear the dirty flag: the
  /// export that follows can still fail, and the session stays dirty until
  /// [markSaved] says otherwise.
  Future<EditorProject> persistWorkingState() =>
      _serialize(_persistWorkingState);

  /// Marks the session clean. Call only after the export has fully succeeded
  /// (file written + DB row upserted), so a failed export leaves the project
  /// dirty and closing the editor still asks before discarding it.
  void markSaved() {
    if (!_isDirty) return;
    _isDirty = false;
    _publish();
  }

  /// Last non-fatal error (e.g. segmentation failed), for the UI to show
  /// once; cleared on read.
  String? takeLastError() {
    final error = _lastError;
    _lastError = null;
    return error;
  }

  // --- Session bootstrap -------------------------------------------------

  Future<void> _bootstrapNewProject(Uint8List imageBytes) async {
    final image = await _decodeImage(
      imageBytes,
      maxDimension: _maxSourceDimension,
    );
    await _storage.saveEditorAssetBytes(
      arg.packIdentifier,
      arg.stickerId,
      _sourceAssetName,
      await _encodePng(image),
    );
    _sourceImage = image;
    // Outline stays off until the user turns it on: a default ring around
    // every erase stroke looks like the cutout failed.
    _project = const EditorProject(
      sourceImageName: _sourceAssetName,
      outline: OutlineSettings(enabled: false),
    );
    // Nothing is on the Sticker row yet, so the draft is unsaved by
    // definition.
    _isDirty = true;
  }

  /// Import-as-is: treat the baked sticker raster as source.png so the
  /// user can cut out / transform from the composite. Lost text/draw
  /// layers are not recovered. No segmentation, no mask.
  Future<void> _bootstrapFromImportedSticker(String filePath) async {
    late final ui.Image image;
    try {
      image = await _decodeImage(
        await _storage.readBytes(filePath),
        maxDimension: _maxSourceDimension,
      );
    } catch (_) {
      throw StateError(
        "This sticker's image is missing — re-import it to edit",
      );
    }
    await _storage.saveEditorAssetBytes(
      arg.packIdentifier,
      arg.stickerId,
      _sourceAssetName,
      await _encodePng(image),
    );
    _sourceImage = image;
    _project = const EditorProject(
      sourceImageName: _sourceAssetName,
      outline: OutlineSettings(enabled: false),
    );
    _isDirty = true;
  }

  Future<void> _loadSavedProject() async {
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
    final projectJson = sticker.projectJson;
    if (projectJson == null || projectJson.isEmpty) {
      await _bootstrapFromImportedSticker(sticker.filePath);
      return;
    }

    final project = EditorProject.decode(projectJson);
    final source = await _decodeImage(
      await _readEditorAsset(project.sourceImageName),
    );
    _sourceImage = source;
    _project = project;

    final maskImageName = project.maskImageName;
    if (maskImageName != null) {
      _mask = await _readMaskAsset(maskImageName, source);
      await _regenerateMaskImage();
    }
    await _rebuildExtraViews();
    _isDirty = false;
  }

  /// Decodes a saved mask PNG back to the [mask_ops] byte convention. The
  /// alpha channel carries the mask (see [_maskToRgba]); [maskFromDecodedRgba]
  /// falls back to red for an all-opaque image, which is the same value for
  /// the masks written here.
  Future<Uint8List> _readMaskAsset(String fileName, ui.Image source) async {
    final maskBytes = await _readEditorAsset(fileName);
    // segmentation_service.dart marks its PNG/mask conversions
    final decoded = await decodePngToRgba(maskBytes);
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
  /// exceeds it, decodes straight to a downscaled frame (aspect preserved)
  /// so the full-resolution bitmap never exists in memory.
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

  /// The first cutout attempt. Its result IS the base state of the session:
  /// no history entry is pushed, so there is nothing to undo past it.
  Future<void> _runInitialSegmentation() async {
    if (_disposed) return;
    try {
      final mask = await _segmentSource();
      if (_disposed) return;
      if (mask != null) {
        _mask = mask;
        await _regenerateMaskImage();
      } else {
        _lastError = _noSubjectFoundMessage;
      }
    } on SegmentationException catch (error) {
      _lastError = error.message;
    } catch (_) {
      _lastError = _genericSegmentationFailure;
    } finally {
      _isSegmenting = false;
      // Same as addImageSubject: a drag should move the photo, not erase
      // it. Leave the tool alone if the user already left Cutout.
      if (!_disposed && _tool == EditorTool.cutout) {
        _tool = EditorTool.transform;
      }
      _publish();
    }
  }

  Future<void> _rerunSegmentation() async {
    _requireSourceImage();
    if (_isSegmenting) return;
    if (!await _segmentation.isAvailable) return;

    final extra = _selectedExtraView();
    _isSegmenting = true;
    _publish();
    try {
      final mask = extra == null
          ? await _segmentSource()
          : await _segmentImage(extra.sourceImage);
      if (_disposed) return;
      // Null means "no subject found": the existing cutout is left alone
      // rather than silently wiped.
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

  Future<String> _addImageSubject(Uint8List bytes) async {
    if (_isSegmenting) {
      throw StateError('Cannot add an image while cutout is still running');
    }
    _requireProject();

    final id = const Uuid().v4();
    final sourceName = 'subject_$id.png';
    final image = await _decodeImage(bytes, maxDimension: _maxSourceDimension);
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
    // A drag should move the new extra, not erase it. Cutout stays one
    // tap away on the rail.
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

  /// Runs the engine over the full source image; returns a mask this session
  /// owns, or null when no subject was found.
  Future<Uint8List?> _segmentSource() async {
    return _segmentImage(_requireSourceImage());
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

  // --- Mask mutations ----------------------------------------------------

  Future<void> _commitStroke(List<double> points) async {
    final extra = _selectedExtraView();
    if (extra != null) {
      await _commitExtraStroke(extra, points);
      return;
    }

    final source = _requireSourceImage();
    // Nothing to restore into before a cutout exists.
    if (_mask == null && _brushMode == BrushMode.restore) return;

    final stroke = _strokeThroughGeometry(
      points,
      SubjectGeometry.of(_requireProject(), source),
    );
    if (stroke == null) return;

    final pixelCount = source.width * source.height;
    final previous = _mask;
    _pushHistory();
    // Copy-on-write: the history entry above still points at [previous].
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
      transform: extra.subject.transform,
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
    _requireSourceImage();
    final extra = _selectedExtraSubject();
    _pushHistory();
    if (extra == null) {
      _mask = null;
      // The mask.png on disk is left alone; persistWorkingState decides what
      // the saved project points at.
      _project = _requireProject().copyWith(maskImageName: () => null);
      await _regenerateMaskImage();
    } else {
      await _applyExtraMask(extra.id, null);
    }
    _isDirty = true;
    _publish();
  }

  /// Maps a 512-space stroke onto the source-space mask by inverting the
  /// frozen render chain (crop -> contain-fit -> subject transform about the
  /// canvas centre), and converts the brush radius to source pixels so it
  /// covers the same area the user saw. Null when the subject transform is
  /// degenerate (zero/non-finite scale) and no inverse exists.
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
    final source = _requireSourceImage();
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

  /// The mask as a ui.Image whose ALPHA channel is the mask value, ready for
  /// compositing over the source image.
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

  /// Mask bytes as an opaque-white RGBA buffer with the mask in alpha. Alpha
  /// survives the premultiply/unpremultiply round trip of PNG encoding
  /// exactly, which is what makes [_readMaskAsset] lossless.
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

  void _mutateProject(EditorProject Function(EditorProject project) mutate) {
    final project = _requireProject();
    // Project-only edits share the previous mask buffer: nothing writes into
    // it, so no copy is needed.
    _pushHistory();
    _project = mutate(project);
    _isDirty = true;
    _publish();
  }

  /// Preview-gesture counterpart of [_mutateProject]: the drag's single
  /// history entry is pushed by its first tick, every later tick writes
  /// straight into [_project].
  void _previewProject(EditorProject Function(EditorProject project) mutate) {
    final project = _requireProject();
    if (!_previewGestureOpen) {
      _pushHistory();
      _previewGestureOpen = true;
    }
    _project = mutate(project);
    _isDirty = true;
    _publish();
  }

  void _previewImageSubject(ImageSubject subject) {
    final index = _requireImageSubjectIndex(subject.id);
    _previewProject((project) {
      final layers = [...project.imageSubjects];
      layers[index] = subject;
      return project.copyWith(imageSubjects: layers);
    });
    if (_syncExtraView(index, subject)) _publish();
  }

  void _pushHistory() {
    _undoStack.add(_captureHistory());
    if (_undoStack.length > _historyLimit) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    // Any other edit landing mid-drag ends the gesture: the next preview
    // tick has to open a fresh entry rather than fold into the old one.
    _previewGestureOpen = false;
  }

  _HistorySnapshot _captureHistory() =>
      _HistorySnapshot(_requireProject(), _mask, Map.of(_extraMasks));

  Future<void> _undo() async {
    if (_undoStack.isEmpty) return;
    final entry = _undoStack.removeLast();
    _redoStack.add(_captureHistory());
    await _restore(entry);
  }

  Future<void> _redo() async {
    if (_redoStack.isEmpty) return;
    final entry = _redoStack.removeLast();
    _undoStack.add(_captureHistory());
    if (_undoStack.length > _historyLimit) {
      _undoStack.removeAt(0);
    }
    await _restore(entry);
  }

  Future<void> _restore(_HistorySnapshot entry) async {
    _project = entry.project;
    _mask = entry.mask;
    _extraMasks
      ..clear()
      ..addAll(entry.extraMasks);
    await _regenerateMaskImage();
    final selectedId = _selectedTextLayerId;
    if (selectedId != null &&
        !entry.project.textLayers.any((layer) => layer.id == selectedId)) {
      _selectedTextLayerId = null;
    }
    final selectedExtra = _selectedImageSubjectId;
    if (selectedExtra != null &&
        !entry.project.imageSubjects.any((row) => row.id == selectedExtra)) {
      _selectedImageSubjectId = null;
    }
    await _rebuildExtraViews();
    _isDirty = true;
    _publish();
  }

  int _requireTextLayerIndex(String id) {
    final index = _requireProject().textLayers.indexWhere(
      (layer) => layer.id == id,
    );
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

  Future<void> _rebuildExtraViews() async {
    final previous = _extraSubjectViews;
    final next = <ImageSubjectView>[];
    try {
      for (final subject in _requireProject().imageSubjects) {
        final source = await _decodeImage(
          await _readEditorAsset(subject.sourceImageName),
        );
        ui.Image? maskImage;
        late final Uint8List? mask;
        if (_extraMasks.containsKey(subject.id)) {
          mask = _extraMasks[subject.id];
        } else if (subject.maskImageName != null) {
          mask = await _readMaskAsset(subject.maskImageName!, source);
          _extraMasks[subject.id] = mask;
        } else {
          _extraMasks[subject.id] = null;
          mask = null;
        }
        if (mask != null) {
          maskImage = await _maskToImage(mask, source.width, source.height);
        }
        next.add(
          ImageSubjectView(
            subject: subject,
            sourceImage: source,
            maskImage: maskImage,
          ),
        );
      }
    } catch (_) {
      for (final view in next) {
        view.sourceImage.dispose();
        view.maskImage?.dispose();
      }
      rethrow;
    }
    _extraSubjectViews = next;
    for (final view in previous) {
      view.sourceImage.dispose();
      view.maskImage?.dispose();
    }
  }

  ImageSubject? _selectedExtraSubject() {
    final id = _selectedImageSubjectId;
    if (id == null) return null;
    final index = _requireImageSubjectIndex(id);
    return _requireProject().imageSubjects[index];
  }

  ImageSubjectView? _selectedExtraView() {
    final id = _selectedImageSubjectId;
    if (id == null) return null;
    for (final view in _extraSubjectViews) {
      if (view.subject.id == id) return view;
    }
    return null;
  }

  Future<String> _duplicateSelectedLayer() async {
    final extra = _selectedExtraSubject();
    if (extra != null) {
      return _duplicateExtra(extra);
    }
    final textId = _selectedTextLayerId;
    if (textId != null) {
      return _duplicateTextLayer(textId);
    }
    throw StateError('Neither an extra nor a text layer is selected');
  }

  Future<String> _duplicateExtra(ImageSubject original) async {
    final id = const Uuid().v4();
    final sourceName = 'subject_$id.png';
    final sourceBytes = await _readEditorAsset(original.sourceImageName);
    await _storage.saveEditorAssetBytes(
      arg.packIdentifier,
      arg.stickerId,
      sourceName,
      sourceBytes,
    );
    final image = await _decodeImage(sourceBytes);

    final liveMask = _extraMasks.containsKey(original.id)
        ? _extraMasks[original.id]
        : original.maskImageName == null
        ? null
        : await _readMaskAsset(original.maskImageName!, image);
    final mask = liveMask == null ? null : Uint8List.fromList(liveMask);

    String? maskName;
    if (mask != null) {
      maskName = 'subject_${id}_mask.png';
      await _storage.saveEditorAssetBytes(
        arg.packIdentifier,
        arg.stickerId,
        maskName,
        await encodeRgbaToPng(_maskToRgba(mask), image.width, image.height),
      );
    }

    final subject = ImageSubject(
      id: id,
      sourceImageName: sourceName,
      maskImageName: maskName,
      cropRect: original.cropRect,
      transform: original.transform.copyWith(
        offset: original.transform.offset + const ui.Offset(16, 16),
      ),
      outline: original.outline,
      adjust: original.adjust,
    );

    _pushHistory();
    _project = _requireProject().copyWith(
      imageSubjects: [..._requireProject().imageSubjects, subject],
    );
    _selectedImageSubjectId = id;
    _extraMasks[id] = mask;
    final maskImage = mask == null
        ? null
        : await _maskToImage(mask, image.width, image.height);
    if (_disposed) {
      image.dispose();
      maskImage?.dispose();
      return id;
    }
    _extraSubjectViews = [
      ..._extraSubjectViews,
      ImageSubjectView(
        subject: subject,
        sourceImage: image,
        maskImage: maskImage,
      ),
    ];
    _isDirty = true;
    _publish();
    return id;
  }

  String _duplicateTextLayer(String sourceId) {
    final index = _requireTextLayerIndex(sourceId);
    final source = _requireProject().textLayers[index];
    final id = const Uuid().v4();
    final layer = TextLayer(
      id: id,
      text: source.text,
      fontFamily: source.fontFamily,
      fontSize: source.fontSize,
      colorArgb: source.colorArgb,
      strokeColorArgb: source.strokeColorArgb,
      strokeWidth: source.strokeWidth,
      backgroundKind: source.backgroundKind,
      backgroundArgb: source.backgroundArgb,
      boxWidth: source.boxWidth,
      boxHeight: source.boxHeight,
      transform: source.transform.copyWith(
        offset: source.transform.offset + const ui.Offset(16, 16),
      ),
    );
    _selectedTextLayerId = id;
    _editingTextLayerId = null;
    _mutateProject(
      (project) => project.copyWith(textLayers: [...project.textLayers, layer]),
    );
    return id;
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

    final source = _requireSourceImage();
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
  /// clears the cutout. Updates [ImageSubject.maskImageName] when the
  /// first mask appears or when the cutout is cleared. Does not push
  /// history — callers push first.
  Future<void> _applyExtraMask(String id, Uint8List? mask) async {
    _extraMasks[id] = mask;
    final index = _requireImageSubjectIndex(id);
    final subject = _requireProject().imageSubjects[index];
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
    if (index >= _extraSubjectViews.length) return;
    final view = _extraSubjectViews[index];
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
      for (var i = 0; i < _extraSubjectViews.length; i++)
        i == index
            ? ImageSubjectView(
                subject: named,
                sourceImage: view.sourceImage,
                maskImage: maskImage,
              )
            : _extraSubjectViews[i],
    ];
  }

  void _disposeExtraViewAt(int index) {
    if (index < 0 || index >= _extraSubjectViews.length) return;
    final view = _extraSubjectViews[index];
    _extraSubjectViews = [
      for (var i = 0; i < _extraSubjectViews.length; i++)
        if (i != index) _extraSubjectViews[i],
    ];
    view.sourceImage.dispose();
    view.maskImage?.dispose();
  }

  void _disposeAllExtraViews() {
    for (final view in _extraSubjectViews) {
      view.sourceImage.dispose();
      view.maskImage?.dispose();
    }
    _extraSubjectViews = const [];
  }

  // --- Persistence -------------------------------------------------------

  Future<EditorProject> _persistWorkingState() async {
    final source = _requireSourceImage();
    final mask = _mask;
    if (mask != null) {
      final maskPng = await encodeRgbaToPng(
        _maskToRgba(mask),
        source.width,
        source.height,
      );
      await _storage.saveEditorAssetBytes(
        arg.packIdentifier,
        arg.stickerId,
        _maskAssetName,
        maskPng,
      );
      _project = _requireProject().copyWith(
        maskImageName: () => _maskAssetName,
      );
    }

    var extras = _requireProject().imageSubjects;
    for (final extra in extras) {
      final extraMask = _extraMasks[extra.id];
      if (extraMask == null) {
        if (extra.maskImageName != null) {
          extras = [
            for (final row in extras)
              row.id == extra.id
                  ? row.copyWith(maskImageName: () => null)
                  : row,
          ];
        }
        continue;
      }
      final view = _extraSubjectViews
          .where((row) => row.subject.id == extra.id)
          .firstOrNull;
      if (view == null) continue;
      final name = extra.maskImageName ?? 'subject_${extra.id}_mask.png';
      await _storage.saveEditorAssetBytes(
        arg.packIdentifier,
        arg.stickerId,
        name,
        await encodeRgbaToPng(
          _maskToRgba(extraMask),
          view.sourceImage.width,
          view.sourceImage.height,
        ),
      );
      if (extra.maskImageName != name) {
        extras = [
          for (final row in extras)
            row.id == extra.id ? row.copyWith(maskImageName: () => name) : row,
        ];
      }
    }
    if (!identical(extras, _requireProject().imageSubjects)) {
      _project = _requireProject().copyWith(imageSubjects: extras);
    }

    // Still dirty: only markSaved(), once the export has written the file and
    // the row, makes this session clean.
    _publish();
    return _requireProject();
  }

  // --- Plumbing ----------------------------------------------------------

  /// Serializes mask-touching work: every action runs after the previously
  /// queued one, so read-modify-write of [_mask] across `await`s is safe.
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

  EditorSession _snapshot() {
    return EditorSession(
      project: _requireProject(),
      sourceImage: _requireSourceImage(),
      maskImage: _maskImage,
      tool: _tool,
      brushMode: _brushMode,
      brushRadius: _brushRadius,
      canUndo: _undoStack.isNotEmpty,
      canRedo: _redoStack.isNotEmpty,
      isSegmenting: _isSegmenting,
      selectedTextLayerId: _selectedTextLayerId,
      editingTextLayerId: _editingTextLayerId,
      selectedImageSubjectId: _selectedImageSubjectId,
      extraSubjects: _extraSubjectViews,
      drawBrushKind: _drawBrushKind,
      drawBrushWidth: _drawBrushWidth,
      drawColorArgb: _drawColorArgb,
      isDirty: _isDirty,
      lastEncodedBytes: _lastEncodedBytes,
      keepComponentArmed: _keepComponentArmed,
    );
  }

  EditorProject _requireProject() {
    final project = _project;
    if (project == null) {
      throw StateError('The editor session has no project loaded yet');
    }
    return project;
  }

  ui.Image _requireSourceImage() {
    final source = _sourceImage;
    if (source == null) {
      throw StateError('The editor session has no source image loaded yet');
    }
    return source;
  }

  /// [build] can run more than once on the same notifier instance, so every
  /// field is reset here rather than at its declaration.
  void _resetSessionState() {
    _disposed = false;
    _disposeAllExtraViews();
    _sourceImage?.dispose();
    _sourceImage = null;
    _maskImage?.dispose();
    _maskImage = null;
    _mask = null;
    _project = null;
    _undoStack.clear();
    _redoStack.clear();
    _tool = EditorTool.cutout;
    _brushMode = BrushMode.erase;
    _brushRadius = _defaultBrushRadius;
    _selectedTextLayerId = null;
    _editingTextLayerId = null;
    _drawBrushKind = DrawBrushKind.pen;
    _drawBrushWidth = defaultDrawBrushWidth;
    _drawColorArgb = 0xFFFFFFFF;
    _selectedImageSubjectId = null;
    _extraMasks.clear();
    _extraSubjectViews = const [];
    _isSegmenting = false;
    _isDirty = false;
    _previewGestureOpen = false;
    _lastError = null;
    _lastEncodedBytes = null;
    _keepComponentArmed = false;
    _mutations = Future<void>.value();
  }

  void _handleDispose() {
    _disposed = true;
    _disposeAllExtraViews();
    _sourceImage?.dispose();
    _sourceImage = null;
    _maskImage?.dispose();
    _maskImage = null;
  }
}

/// One undo/redo step: the document plus the mask buffer that went with it.
/// Masks are shared by reference — every mutation that writes mask bytes
/// writes into a fresh copy, so a snapshot's buffer is never mutated after
/// the fact.
class _HistorySnapshot {
  const _HistorySnapshot(this.project, this.mask, this.extraMasks);

  final EditorProject project;
  final Uint8List? mask;
  final Map<String, Uint8List?> extraMasks;
}

/// A stroke mapped into source-pixel space, with the brush radius converted
/// to match.
class _SourceSpaceStroke {
  const _SourceSpaceStroke(this.points, this.radius);

  final List<double> points;
  final double radius;
}

class EditorArgs {
  const EditorArgs({
    required this.packIdentifier,
    required this.stickerId,
    this.initialImageBytes,
  });

  /// New sticker: caller mints a uuid and passes the picked image bytes.
  /// Re-edit: existing sticker id, initialImageBytes null (loaded from
  /// projectJson's assets).
  final String packIdentifier;
  final String stickerId;
  final Uint8List? initialImageBytes;

  @override
  bool operator ==(Object other) =>
      other is EditorArgs &&
      other.packIdentifier == packIdentifier &&
      other.stickerId == stickerId;

  @override
  int get hashCode => Object.hash(packIdentifier, stickerId);
}

final editorControllerProvider = AsyncNotifierProvider.autoDispose
    .family<EditorController, EditorSession, EditorArgs>(EditorController.new);

/// Dependencies the controller pulls from DI (kept here so T5 needs no DI
/// edits): reuse packDaoProvider, fileStorageServiceProvider,
/// segmentationServiceProvider from lib/app/di.dart.
abstract final class EditorDeps {
  static PackDao dao(Ref ref) => ref.read(packDaoProvider);
  static FileStorageService storage(Ref ref) =>
      ref.read(fileStorageServiceProvider);
  static SegmentationService segmentation(Ref ref) =>
      ref.read(segmentationServiceProvider);
}
