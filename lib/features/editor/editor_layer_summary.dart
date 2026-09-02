/// Read-only layer list for the editor chrome. Paint order stays
/// primary → extras → draw → text; this list is displayed top-first
/// (same as hit-test). No persisted z-order — do not invent one here.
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

/// Top-first: texts (last painted first), then drawings, extras (last
/// painted first), then the primary photo.
List<EditorLayerSummary> editorLayerSummaries(EditorSession session) {
  final project = session.project;
  final rows = <EditorLayerSummary>[];

  for (var i = project.textLayers.length - 1; i >= 0; i--) {
    final layer = project.textLayers[i];
    final snippet = layer.text.trim();
    rows.add(
      EditorLayerSummary(
        kind: EditorLayerKind.text,
        id: layer.id,
        label: snippet.isEmpty
            ? 'Text'
            : (snippet.length <= 24 ? snippet : '${snippet.substring(0, 24)}…'),
        selectable: true,
        selected: session.selectedTextLayerId == layer.id,
        displayIndex: rows.length,
      ),
    );
  }

  if (project.drawStrokes.isNotEmpty) {
    rows.add(
      EditorLayerSummary(
        kind: EditorLayerKind.drawGroup,
        id: editorLayerDrawingsId,
        label: 'Drawings (${project.drawStrokes.length})',
        selectable: false,
        selected: false,
        displayIndex: rows.length,
      ),
    );
  }

  for (var i = project.imageSubjects.length - 1; i >= 0; i--) {
    final extra = project.imageSubjects[i];
    rows.add(
      EditorLayerSummary(
        kind: EditorLayerKind.imageSubject,
        id: extra.id,
        label: 'Image ${i + 1}',
        selectable: true,
        selected: session.selectedImageSubjectId == extra.id,
        displayIndex: rows.length,
      ),
    );
  }

  rows.add(
    EditorLayerSummary(
      kind: EditorLayerKind.primary,
      id: editorLayerPrimaryId,
      label: 'Photo',
      selectable: true,
      selected:
          session.selectedImageSubjectId == null &&
          session.selectedTextLayerId == null,
      displayIndex: rows.length,
    ),
  );

  return rows;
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
