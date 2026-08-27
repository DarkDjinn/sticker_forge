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
enum EditorTool { cutout, crop, transform, outline, text }

/// Minimum crop side, in source image pixels.
const double minCropSourcePx = 16.0;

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
    required this.isDirty,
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

  /// Unsaved changes exist (drives the save button / leave confirmation).
  final bool isDirty;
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

  EditorTool _tool = EditorTool.cutout;
  BrushMode _brushMode = BrushMode.erase;
  double _brushRadius = _defaultBrushRadius;
  String? _selectedTextLayerId;
  bool _isSegmenting = false;
  bool _isDirty = false;
  String? _lastError;
  bool _disposed = false;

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
    if (_selectedTextLayerId == id) return;
    _selectedTextLayerId = id;
    _publish();
  }

  // --- Mutations (each pushes ONE history entry) ---

  /// Bakes a finished brush stroke (512-space points) into the mask.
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

  /// Re-runs auto segmentation, replacing the mask.
  Future<void> rerunSegmentation() => _serialize(_rerunSegmentation);

  /// Clears the cutout entirely (fully opaque subject).
  Future<void> clearMask() => _serialize(_clearMask);

  void setSubjectTransform(LayerTransform transform) {
    _mutateProject((project) => project.copyWith(subjectTransform: transform));
  }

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
    _mutateProject((project) => project.copyWith(cropRect: () => rect));
  }

  void setOutline(OutlineSettings outline) {
    _mutateProject((project) => project.copyWith(outline: outline));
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
    _mutateProject((project) {
      final layers = [...project.textLayers];
      layers.removeAt(index);
      return project.copyWith(textLayers: layers);
    });
  }

  // --- History (bounded at 20 entries; oldest dropped) ---
  Future<void> undo() => _serialize(_undo);

  Future<void> redo() => _serialize(_redo);

  /// Persists the current mask + project to editor assets and returns the
  /// up-to-date project (export service takes it from here). Does NOT touch
  /// the Sticker row — that is the export service's job.
  Future<EditorProject> persistWorkingState() =>
      _serialize(_persistWorkingState);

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
    final projectJson = matches.first.projectJson;
    if (projectJson == null || projectJson.isEmpty) {
      throw StateError(
        'Sticker "${arg.stickerId}" has no editor project — it was imported, '
        'not built in the editor, so it cannot be re-edited',
      );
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
      _publish();
    }
  }

  Future<void> _rerunSegmentation() async {
    _requireSourceImage();
    if (_isSegmenting) return;
    if (!await _segmentation.isAvailable) return;

    _isSegmenting = true;
    _publish();
    try {
      final mask = await _segmentSource();
      if (_disposed) return;
      // Null means "no subject found": the existing cutout is left alone
      // rather than silently wiped.
      if (mask != null) {
        _pushHistory();
        _mask = mask;
        await _regenerateMaskImage();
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

  /// Runs the engine over the full source image; returns a mask this session
  /// owns, or null when no subject was found.
  Future<Uint8List?> _segmentSource() async {
    final source = _requireSourceImage();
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
    final source = _requireSourceImage();
    // Nothing to restore into before a cutout exists.
    if (_mask == null && _brushMode == BrushMode.restore) return;

    final stroke = _strokeInSourceSpace(points);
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

  Future<void> _clearMask() async {
    _requireSourceImage();
    _pushHistory();
    _mask = null;
    // The mask.png on disk is left alone; persistWorkingState decides what
    // the saved project points at.
    _project = _requireProject().copyWith(maskImageName: () => null);
    await _regenerateMaskImage();
    _isDirty = true;
    _publish();
  }

  /// Maps a 512-space stroke onto the source-space mask by inverting the
  /// frozen render chain (crop -> contain-fit -> subject transform about the
  /// canvas centre), and converts the brush radius to source pixels so it
  /// covers the same area the user saw. Null when the subject transform is
  /// degenerate (zero/non-finite scale) and no inverse exists.
  _SourceSpaceStroke? _strokeInSourceSpace(List<double> points) {
    final source = _requireSourceImage();
    final project = _requireProject();
    final geometry = SubjectGeometry.of(project, source);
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

  void _pushHistory() {
    _undoStack.add(_HistorySnapshot(_requireProject(), _mask));
    if (_undoStack.length > _historyLimit) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty) return;
    final entry = _undoStack.removeLast();
    _redoStack.add(_HistorySnapshot(_requireProject(), _mask));
    await _restore(entry);
  }

  Future<void> _redo() async {
    if (_redoStack.isEmpty) return;
    final entry = _redoStack.removeLast();
    _undoStack.add(_HistorySnapshot(_requireProject(), _mask));
    if (_undoStack.length > _historyLimit) {
      _undoStack.removeAt(0);
    }
    await _restore(entry);
  }

  Future<void> _restore(_HistorySnapshot entry) async {
    _project = entry.project;
    _mask = entry.mask;
    await _regenerateMaskImage();
    final selectedId = _selectedTextLayerId;
    if (selectedId != null &&
        !entry.project.textLayers.any((layer) => layer.id == selectedId)) {
      _selectedTextLayerId = null;
    }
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
    _isDirty = false;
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
      isDirty: _isDirty,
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
    _isSegmenting = false;
    _isDirty = false;
    _lastError = null;
    _mutations = Future<void>.value();
  }

  void _handleDispose() {
    _disposed = true;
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
  const _HistorySnapshot(this.project, this.mask);

  final EditorProject project;
  final Uint8List? mask;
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
