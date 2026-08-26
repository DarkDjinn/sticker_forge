/// FROZEN INTERFACE — the editor's session controller. Implemented in M5 T5.
///
/// Owns the in-memory working state (decoded source image, live mask buffer,
/// EditorProject document), the undo/redo stack, and persistence of editor
/// assets. UI widgets read [EditorSession] and call the mutation methods;
/// they never touch mask bytes directly.
library;

import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import 'editor_project.dart';
import 'mask_ops.dart';
import 'segmentation_service.dart';

/// Which tool is active; drives canvas gesture interpretation and the tool
/// panel shown.
enum EditorTool { cutout, transform, outline, text }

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

  /// Loads an existing sticker's projectJson (re-edit) or bootstraps a new
  /// project from [EditorArgs.initialImageBytes] (first open): decodes,
  /// stores source.png as an editor asset, runs auto-segmentation when
  /// available (isSegmenting true meanwhile; failure = no mask + surface
  /// via [takeLastError]).
  @override
  Future<EditorSession> build() {
    throw UnimplementedError('T5');
  }

  // --- Tool + brush selection (no history entries) ---
  void selectTool(EditorTool tool) => throw UnimplementedError('T5');
  void setBrushMode(BrushMode mode) => throw UnimplementedError('T5');
  void setBrushRadius(double radius) => throw UnimplementedError('T5');
  void selectTextLayer(String? id) => throw UnimplementedError('T5');

  // --- Mutations (each pushes ONE history entry) ---

  /// Bakes a finished brush stroke (512-space points) into the mask.
  Future<void> commitStroke(List<double> points) =>
      throw UnimplementedError('T5');

  /// Re-runs auto segmentation, replacing the mask.
  Future<void> rerunSegmentation() => throw UnimplementedError('T5');

  /// Clears the cutout entirely (fully opaque subject).
  Future<void> clearMask() => throw UnimplementedError('T5');

  void setSubjectTransform(LayerTransform transform) =>
      throw UnimplementedError('T5');
  void setCropRect(CropRect? rect) => throw UnimplementedError('T5');
  void setOutline(OutlineSettings outline) => throw UnimplementedError('T5');

  /// Adds a layer with default text 'Tap to edit' centered; returns its id
  /// and selects it.
  String addTextLayer() => throw UnimplementedError('T5');
  void updateTextLayer(TextLayer layer) => throw UnimplementedError('T5');
  void removeTextLayer(String id) => throw UnimplementedError('T5');

  // --- History (bounded at 20 entries; oldest dropped) ---
  Future<void> undo() => throw UnimplementedError('T5');
  Future<void> redo() => throw UnimplementedError('T5');

  /// Persists the current mask + project to editor assets and returns the
  /// up-to-date project (export service takes it from here). Does NOT touch
  /// the Sticker row — that is the export service's job.
  Future<EditorProject> persistWorkingState() =>
      throw UnimplementedError('T5');

  /// Last non-fatal error (e.g. segmentation failed), for the UI to show
  /// once; cleared on read.
  String? takeLastError() => throw UnimplementedError('T5');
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
  static PackDao dao(Ref ref) => throw UnimplementedError('T5');
  static FileStorageService storage(Ref ref) => throw UnimplementedError('T5');
  static SegmentationService segmentation(Ref ref) =>
      throw UnimplementedError('T5');
}
