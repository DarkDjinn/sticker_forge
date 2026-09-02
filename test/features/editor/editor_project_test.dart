import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';

void _expectTransform(LayerTransform actual, LayerTransform expected) {
  expect(actual.offset.dx, expected.offset.dx);
  expect(actual.offset.dy, expected.offset.dy);
  expect(actual.scale, expected.scale);
  expect(actual.rotationRad, expected.rotationRad);
  expect(actual.flipH, expected.flipH);
  expect(actual.flipV, expected.flipV);
}

void _expectCropRect(CropRect? actual, CropRect? expected) {
  if (expected == null) {
    expect(actual, isNull);
    return;
  }
  expect(actual, isNotNull);
  expect(actual!.left, expected.left);
  expect(actual.top, expected.top);
  expect(actual.width, expected.width);
  expect(actual.height, expected.height);
}

void _expectOutline(OutlineSettings actual, OutlineSettings expected) {
  expect(actual.enabled, expected.enabled);
  expect(actual.width, expected.width);
  expect(actual.colorArgb, expected.colorArgb);
}

void _expectTextLayer(TextLayer actual, TextLayer expected) {
  expect(actual.id, expected.id);
  expect(actual.text, expected.text);
  expect(actual.fontFamily, expected.fontFamily);
  expect(actual.fontSize, expected.fontSize);
  expect(actual.colorArgb, expected.colorArgb);
  expect(actual.strokeColorArgb, expected.strokeColorArgb);
  expect(actual.strokeWidth, expected.strokeWidth);
  expect(actual.backgroundKind, expected.backgroundKind);
  expect(actual.backgroundArgb, expected.backgroundArgb);
  expect(actual.boxWidth, expected.boxWidth);
  expect(actual.boxHeight, expected.boxHeight);
  _expectTransform(actual.transform, expected.transform);
}

void _expectDrawStroke(DrawStroke actual, DrawStroke expected) {
  expect(actual.id, expected.id);
  expect(actual.kind, expected.kind);
  expect(actual.colorArgb, expected.colorArgb);
  expect(actual.width, expected.width);
  expect(actual.points.length, expected.points.length);
  for (var i = 0; i < expected.points.length; i++) {
    expect(actual.points[i], expected.points[i]);
  }
}

void _expectAdjust(SubjectAdjust actual, SubjectAdjust expected) {
  expect(actual.brightness, expected.brightness);
  expect(actual.contrast, expected.contrast);
  expect(actual.saturation, expected.saturation);
}

void _expectImageSubject(ImageSubject actual, ImageSubject expected) {
  expect(actual.id, expected.id);
  expect(actual.sourceImageName, expected.sourceImageName);
  expect(actual.maskImageName, expected.maskImageName);
  _expectCropRect(actual.cropRect, expected.cropRect);
  _expectTransform(actual.transform, expected.transform);
  _expectOutline(actual.outline, expected.outline);
  _expectAdjust(actual.adjust, expected.adjust);
}

void _expectProject(EditorProject actual, EditorProject expected) {
  expect(actual.schemaVersion, expected.schemaVersion);
  expect(actual.sourceImageName, expected.sourceImageName);
  expect(actual.maskImageName, expected.maskImageName);
  _expectCropRect(actual.cropRect, expected.cropRect);
  _expectTransform(actual.subjectTransform, expected.subjectTransform);
  _expectOutline(actual.outline, expected.outline);
  expect(actual.textLayers.length, expected.textLayers.length);
  for (var i = 0; i < expected.textLayers.length; i++) {
    _expectTextLayer(actual.textLayers[i], expected.textLayers[i]);
  }
  expect(actual.imageSubjects.length, expected.imageSubjects.length);
  for (var i = 0; i < expected.imageSubjects.length; i++) {
    _expectImageSubject(actual.imageSubjects[i], expected.imageSubjects[i]);
  }
  expect(actual.drawStrokes.length, expected.drawStrokes.length);
  for (var i = 0; i < expected.drawStrokes.length; i++) {
    _expectDrawStroke(actual.drawStrokes[i], expected.drawStrokes[i]);
  }
  _expectAdjust(actual.adjust, expected.adjust);
  expect(actual.layerOrder, expected.layerOrder);
}

EditorProject _maximalProject() {
  return EditorProject(
    schemaVersion: 1,
    sourceImageName: 'source.png',
    maskImageName: 'mask.png',
    cropRect: const CropRect(12.5, 20.0, 400.0, 380.0),
    subjectTransform: const LayerTransform(
      offset: Offset(64.0, -32.0),
      scale: 1.25,
      rotationRad: 0.785,
      flipH: true,
      flipV: false,
    ),
    outline: const OutlineSettings(
      enabled: true,
      width: 12.0,
      colorArgb: 0xFFFF0000,
    ),
    textLayers: [
      TextLayer(
        id: 'text-1',
        text: 'Hello',
        fontFamily: 'Inter',
        fontSize: 72.0,
        colorArgb: 0xFF00FF00,
        strokeColorArgb: 0xFF000000,
        strokeWidth: 4.0,
        backgroundKind: TextBackgroundKind.custom,
        backgroundArgb: 0x80FF00FF,
        boxWidth: 180,
        boxHeight: 90,
        transform: const LayerTransform(
          offset: Offset(100.0, 200.0),
          scale: 1.5,
          rotationRad: -0.5,
          flipH: false,
          flipV: true,
        ),
      ),
      const TextLayer(
        id: 'text-2',
        text: 'World',
        fontFamily: 'Caveat',
        fontSize: 48.0,
        colorArgb: 0xFFFFFFFF,
        strokeWidth: 0.0,
        transform: LayerTransform(
          offset: Offset(256.0, 256.0),
          scale: 0.75,
        ),
      ),
    ],
    imageSubjects: [
      ImageSubject(
        id: 'subject-1',
        sourceImageName: 'subject_subject-1.png',
        maskImageName: 'subject_subject-1_mask.png',
        cropRect: const CropRect(5.0, 10.0, 200.0, 150.0),
        transform: const LayerTransform(
          offset: Offset(128.0, 64.0),
          scale: 0.9,
          rotationRad: 0.3,
          flipH: false,
          flipV: true,
        ),
        outline: const OutlineSettings(
          enabled: true,
          width: 6.0,
          colorArgb: 0xFF0000FF,
        ),
      ),
    ],
    drawStrokes: [
      const DrawStroke(
        id: 'stroke-1',
        kind: DrawBrushKind.pen,
        colorArgb: 0xFF000000,
        width: 16.0,
        points: [10.0, 20.0, 30.0, 40.0, 50.0, 60.0],
      ),
    ],
  );
}

void main() {
  group('EditorProject encode/decode', () {
    test('maximal project round-trips field-by-field', () {
      final original = _maximalProject();
      final decoded = EditorProject.decode(original.encode());
      _expectProject(decoded, original);
    });

    test('minimal project defaults round-trip with absent optional keys', () {
      const original = EditorProject(sourceImageName: 'source.png');
      final encoded = original.encode();
      final decoded = EditorProject.decode(encoded);
      _expectProject(decoded, original);

      final json = original.toJson();
      expect(json['mask_image_name'], isNull);
      expect(json['crop_rect'], isNull);
      expect(json.containsKey('schema_version'), isTrue);

      final fromSparse = EditorProject.fromJson(<String, Object?>{
        'source_image_name': 'source.png',
      });
      _expectProject(fromSparse, original);
    });

    test('decode of empty object throws FormatException naming source_image_name',
        () {
      expect(
        () => EditorProject.decode('{}'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('source_image_name'),
          ),
        ),
      );
    });

    test('missing draw_strokes decodes to empty list', () {
      final decoded = EditorProject.fromJson(<String, Object?>{
        'source_image_name': 'source.png',
      });
      expect(decoded.drawStrokes, isEmpty);
    });

    test('invalid draw stroke kind throws FormatException', () {
      expect(
        () => EditorProject.decode('''
{
  "source_image_name": "source.png",
  "draw_strokes": [
    {
      "id": "s1",
      "kind": "pencil",
      "color_argb": 4278190080,
      "width": 16.0,
      "points": [0.0, 0.0, 10.0, 10.0]
    }
  ]
}
'''),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('kind'),
          ),
        ),
      );
    });

    test('invalid draw stroke points throws FormatException', () {
      expect(
        () => EditorProject.decode('''
{
  "source_image_name": "source.png",
  "draw_strokes": [
    {
      "id": "s1",
      "kind": "pen",
      "color_argb": 4278190080,
      "width": 16.0,
      "points": []
    }
  ]
}
'''),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('points'),
          ),
        ),
      );

      expect(
        () => EditorProject.decode('''
{
  "source_image_name": "source.png",
  "draw_strokes": [
    {
      "id": "s1",
      "kind": "pen",
      "color_argb": 4278190080,
      "width": 16.0,
      "points": [0.0, 0.0, 10.0]
    }
  ]
}
'''),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('points'),
          ),
        ),
      );
    });

    test('invalid image_subjects throws FormatException', () {
      expect(
        () => EditorProject.decode('''
{
  "source_image_name": "source.png",
  "image_subjects": "not a list"
}
'''),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('image_subjects'),
          ),
        ),
      );

      expect(
        () => EditorProject.decode('''
{
  "source_image_name": "source.png",
  "image_subjects": ["not a map"]
}
'''),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('image_subjects'),
          ),
        ),
      );
    });

    test('sparse text layer JSON uses background and box defaults', () {
      final decoded = EditorProject.fromJson(<String, Object?>{
        'source_image_name': 'source.png',
        'text_layers': [
          {
            'id': 't1',
            'text': 'plain',
            'font_family': 'Inter',
          },
        ],
      });
      expect(decoded.textLayers.length, 1);
      _expectTextLayer(
        decoded.textLayers.first,
        const TextLayer(
          id: 't1',
          text: 'plain',
          fontFamily: 'Inter',
          backgroundKind: TextBackgroundKind.none,
          backgroundArgb: 0xFFFFFFFF,
          boxWidth: null,
          boxHeight: null,
        ),
      );
    });

    test('invalid text layer background_kind throws FormatException', () {
      expect(
        () => EditorProject.decode('''
{
  "source_image_name": "source.png",
  "text_layers": [
    {
      "id": "t1",
      "text": "x",
      "font_family": "Inter",
      "background_kind": "rainbow"
    }
  ]
}
'''),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('background_kind'),
          ),
        ),
      );
    });

    test('mistyped font_size throws FormatException', () {
      expect(
        () => EditorProject.decode('''
{
  "source_image_name": "source.png",
  "text_layers": [
    {
      "id": "t1",
      "text": "x",
      "font_family": "Inter",
      "font_size": "big"
    }
  ]
}
'''),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('font_size'),
          ),
        ),
      );
    });

    test('unknown keys are ignored on read', () {
      const expected = EditorProject(sourceImageName: 'source.png');
      final decoded = EditorProject.decode('''
{
  "source_image_name": "source.png",
  "future_field": 42,
  "another_unknown": {"nested": true}
}
''');
      _expectProject(decoded, expected);
    });

    test('schema_version is preserved', () {
      const original = EditorProject(
        schemaVersion: 99,
        sourceImageName: 'source.png',
      );
      final decoded = EditorProject.decode(original.encode());
      expect(decoded.schemaVersion, 99);
    });

    test('nullable optional fields round-trip as explicit null', () {
      const original = EditorProject(
        sourceImageName: 'source.png',
        maskImageName: null,
        cropRect: null,
        textLayers: [
          TextLayer(
            id: 't1',
            text: 'plain',
            fontFamily: 'Inter',
            strokeColorArgb: null,
          ),
        ],
      );
      final json = original.toJson();
      expect(json['mask_image_name'], isNull);
      expect(json['crop_rect'], isNull);
      expect(
        (json['text_layers'] as List).first as Map<String, Object?>,
        containsPair('stroke_color_argb', isNull),
      );

      final decoded = EditorProject.decode(original.encode());
      _expectProject(decoded, original);
    });

    test('accepts null optional keys on read same as absent', () {
      final fromNulls = EditorProject.fromJson(<String, Object?>{
        'source_image_name': 'source.png',
        'mask_image_name': null,
        'crop_rect': null,
      });
      const expected = EditorProject(sourceImageName: 'source.png');
      _expectProject(fromNulls, expected);
    });

    test('image subject without outline inherits project outline', () {
      const projectOutline = OutlineSettings(
        enabled: true,
        width: 12.0,
        colorArgb: 0xFFFF0000,
      );
      final decoded = EditorProject.fromJson(<String, Object?>{
        'source_image_name': 'source.png',
        'outline': projectOutline.toJson(),
        'image_subjects': [
          {
            'id': 'subject-1',
            'source_image_name': 'subject_subject-1.png',
          },
        ],
      });
      expect(decoded.imageSubjects.length, 1);
      _expectOutline(decoded.imageSubjects.first.outline, projectOutline);
      _expectOutline(decoded.outline, projectOutline);
      _expectAdjust(decoded.imageSubjects.first.adjust, const SubjectAdjust());
    });

    test('adjust and layer_order round-trip; missing keys are identity/null', () {
      const original = EditorProject(
        sourceImageName: 'source.png',
        adjust: SubjectAdjust(brightness: 0.2, contrast: 1.1, saturation: 0.8),
        layerOrder: ['primary', 'drawings'],
        imageSubjects: [
          ImageSubject(
            id: 'e1',
            sourceImageName: 'subject_e1.png',
            adjust: SubjectAdjust(brightness: -0.1),
          ),
        ],
      );
      _expectProject(EditorProject.decode(original.encode()), original);

      final sparse = EditorProject.fromJson(<String, Object?>{
        'source_image_name': 'source.png',
      });
      expect(sparse.adjust.isIdentity, isTrue);
      expect(sparse.layerOrder, isNull);
    });

    test('EditorFonts includes the three extra OFL families', () {
      expect(
        EditorFonts.families,
        containsAll(['Anton', 'Permanent Marker', 'Pacifico']),
      );
    });
  });
}
