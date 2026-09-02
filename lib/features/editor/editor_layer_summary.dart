/// Layer list for the editor chrome. Display is top-first (same as
/// hit-test). Paint order is [resolvedLayerPaintOrder] — default
/// primary → extras → draw → text, or [EditorProject.layerOrder] when set.
library;

import 'editor_project.dart';
import 'editor_state.dart';

enum EditorLayerKind { primary, imageSubject, drawGroup, text }

class EditorLayerSummary {
  const EditorLayerSummary({
    required this.kind,
    required this.id,
    required this.label,
    required this.selectable,
    required this.selected,
    required this.displayIndex,
  });

  final EditorLayerKind kind;

  /// `primary`, `drawings`, a text layer id, or an extra [ImageSubject.id].
  final String id;
  final String label;
  final bool selectable;
  final bool selected;

  /// 0 = visually top-most row.
  final int displayIndex;
}

const String editorLayerPrimaryId = 'primary';
const String editorLayerDrawingsId = 'drawings';

/// Bottom-to-top ids painters must follow. Missing/empty [layerOrder]
/// yields primary → extras (list order) → drawings (if any) → texts.
List<String> resolvedLayerPaintOrder(EditorProject project) {
  final extras = [for (final extra in project.imageSubjects) extra.id];
  final texts = [for (final layer in project.textLayers) layer.id];
  final defaultOrder = <String>[
    editorLayerPrimaryId,
    ...extras,
    if (project.drawStrokes.isNotEmpty) editorLayerDrawingsId,
    ...texts,
  ];
  final stored = project.layerOrder;
  if (stored == null || stored.isEmpty) return defaultOrder;
  final remaining = defaultOrder.toSet();
  final out = <String>[];
  for (final id in stored) {
    if (remaining.remove(id)) out.add(id);
  }
  for (final id in defaultOrder) {
    if (remaining.contains(id)) out.add(id);
  }
  return out;
}

/// Top-first: reverse of [resolvedLayerPaintOrder].
List<EditorLayerSummary> editorLayerSummaries(EditorSession session) {
  final project = session.project;
  final extraIndex = <String, int>{
    for (var i = 0; i < project.imageSubjects.length; i++)
      project.imageSubjects[i].id: i,
  };
  final paint = resolvedLayerPaintOrder(project);
  final rows = <EditorLayerSummary>[];
  for (var i = paint.length - 1; i >= 0; i--) {
    final id = paint[i];
    rows.add(_rowFor(session, id, extraIndex, rows.length));
  }
  return rows;
}

EditorLayerSummary _rowFor(
  EditorSession session,
  String id,
  Map<String, int> extraIndex,
  int displayIndex,
) {
  final project = session.project;
  if (id == editorLayerPrimaryId) {
    return EditorLayerSummary(
      kind: EditorLayerKind.primary,
      id: editorLayerPrimaryId,
      label: 'Photo',
      selectable: true,
      selected:
          session.selectedImageSubjectId == null &&
          session.selectedTextLayerId == null,
      displayIndex: displayIndex,
    );
  }
  if (id == editorLayerDrawingsId) {
    return EditorLayerSummary(
      kind: EditorLayerKind.drawGroup,
      id: editorLayerDrawingsId,
      label: 'Drawings (${project.drawStrokes.length})',
      selectable: false,
      selected: false,
      displayIndex: displayIndex,
    );
  }
  final extraAt = extraIndex[id];
  if (extraAt != null) {
    return EditorLayerSummary(
      kind: EditorLayerKind.imageSubject,
      id: id,
      label: 'Image ${extraAt + 1}',
      selectable: true,
      selected: session.selectedImageSubjectId == id,
      displayIndex: displayIndex,
    );
  }
  TextLayer? layer;
  for (final candidate in project.textLayers) {
    if (candidate.id == id) {
      layer = candidate;
      break;
    }
  }
  final snippet = layer?.text.trim() ?? '';
  return EditorLayerSummary(
    kind: EditorLayerKind.text,
    id: id,
    label: snippet.isEmpty
        ? 'Text'
        : (snippet.length <= 24 ? snippet : '${snippet.substring(0, 24)}…'),
    selectable: true,
    selected: session.selectedTextLayerId == id,
    displayIndex: displayIndex,
  );
}

void selectEditorLayer(EditorController controller, EditorLayerSummary row) {
  if (!row.selectable) return;
  switch (row.kind) {
    case EditorLayerKind.primary:
      controller.selectImageSubject(null);
      controller.selectTextLayer(null);
    case EditorLayerKind.imageSubject:
      controller.selectTextLayer(null);
      controller.selectImageSubject(row.id);
    case EditorLayerKind.text:
      controller.selectImageSubject(null);
      controller.selectTextLayer(row.id);
      controller.selectTool(EditorTool.text);
    case EditorLayerKind.drawGroup:
      break;
  }
}
