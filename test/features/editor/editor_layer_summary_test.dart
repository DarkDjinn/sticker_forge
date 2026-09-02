import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/features/editor/editor_layer_summary.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';

void main() {
  test('resolvedLayerPaintOrder defaults to primary, extras, drawings, texts', () {
    const project = EditorProject(
      sourceImageName: 'source.png',
      imageSubjects: [
        ImageSubject(id: 'e1', sourceImageName: 'subject_e1.png'),
      ],
      textLayers: [TextLayer(id: 't1', text: 'Hi', fontFamily: 'Inter')],
      drawStrokes: [
        DrawStroke(
          id: 'd1',
          kind: DrawBrushKind.pen,
          colorArgb: 0xFFFFFFFF,
          width: 4,
          points: [0, 0, 1, 1],
        ),
      ],
    );
    expect(resolvedLayerPaintOrder(project), [
      editorLayerPrimaryId,
      'e1',
      editorLayerDrawingsId,
      't1',
    ]);
  });

  test('resolvedLayerPaintOrder honors stored order and appends new ids', () {
    const project = EditorProject(
      sourceImageName: 'source.png',
      imageSubjects: [
        ImageSubject(id: 'e1', sourceImageName: 'subject_e1.png'),
      ],
      textLayers: [TextLayer(id: 't1', text: 'Hi', fontFamily: 'Inter')],
      layerOrder: ['t1', 'primary', 'unknown'],
    );
    expect(resolvedLayerPaintOrder(project), ['t1', 'primary', 'e1']);
  });
}
