import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/features/editor/animated_editor_project.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';
import 'package:sticker_forge/features/editor/playback_mode.dart';

void main() {
  test('asset names are zero-padded', () {
    expect(animatedFrameAssetName(0), 'frame_000.png');
    expect(animatedFrameMaskAssetName(12), 'frame_012_mask.png');
    expect(animatedExtraFrameMaskAssetName('e', 1), 'subject_e_frame_001_mask.png');
  });

  test('looksLikeAnimatedEditorProject reads kind', () {
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
      ],
    );
    expect(looksLikeAnimatedEditorProject(project.encode()), isTrue);
    expect(looksLikeAnimatedEditorProject('{"schema_version":1}'), isFalse);
    expect(looksLikeAnimatedEditorProject(null), isFalse);
  });

  test('encode/decode round-trips adjust, mask name, outline', () {
    final original = AnimatedEditorProject(
      durationsMs: const [80, 120],
      frames: [
        FrameEditState(
          sourceImageName: animatedFrameAssetName(0),
          maskImageName: animatedFrameMaskAssetName(0),
          adjust: const SubjectAdjust(brightness: 0.2),
        ),
        const FrameEditState(sourceImageName: 'frame_001.png'),
      ],
      outline: const OutlineSettings(enabled: true, width: 6, colorArgb: 0xFF00FF00),
    );
    final decoded = AnimatedEditorProject.decode(original.encode());
    expect(decoded.durationsMs, [80, 120]);
    expect(decoded.frames[0].maskImageName, 'frame_000_mask.png');
    expect(decoded.frames[0].adjust.brightness, 0.2);
    expect(decoded.outline.enabled, isTrue);
    expect(decoded.outline.colorArgb, 0xFF00FF00);

    final synthetic = decoded.toEditorProject(0);
    expect(synthetic.sourceImageName, 'frame_000.png');
    expect(synthetic.maskImageName, 'frame_000_mask.png');
    expect(synthetic.adjust.brightness, 0.2);
    expect(synthetic.outline.enabled, isTrue);
    expect(synthetic.textLayers, isEmpty);
    expect(synthetic.imageSubjects, isEmpty);
  });

  test('encode/decode round-trips extras and toEditorProject passes them', () {
    const extra = ImageSubject(
      id: 'extra-1',
      sourceImageName: 'subject_extra-1.png',
      transform: LayerTransform(scale: 0.5),
    );
    final original = AnimatedEditorProject(
      durationsMs: const [80, 120],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
      ],
      imageSubjects: const [extra],
    );
    final decoded = AnimatedEditorProject.decode(original.encode());
    expect(decoded.imageSubjects, hasLength(1));
    expect(decoded.imageSubjects.single.id, 'extra-1');
    expect(decoded.imageSubjects.single.sourceImageName, 'subject_extra-1.png');
    expect(decoded.imageSubjects.single.transform.scale, 0.5);

    final synthetic = decoded.toEditorProject(1);
    expect(synthetic.imageSubjects, hasLength(1));
    expect(synthetic.imageSubjects.single.id, 'extra-1');
    expect(synthetic.drawStrokes, isEmpty);
    expect(decoded.trimStartMs, 0);
    expect(decoded.trimEndMs, isNull);
    expect(decoded.isTrimmed, isFalse);
    expect(decoded.frames[0].extraPlacements, isEmpty);
    expect(decoded.frames[1].extraPlacements, isEmpty);
  });

  test('encode/decode round-trips trim window and per-frame extra placements', () {
    const extra = ImageSubject(
      id: 'extra-1',
      sourceImageName: 'subject_extra-1.png',
      transform: LayerTransform(scale: 0.5),
    );
    const hidden = ExtraFramePlacement(
      transform: LayerTransform(scale: 0.25, rotationRad: 1.2, flipH: true),
      visible: false,
    );
    final original = AnimatedEditorProject(
      durationsMs: const [80, 120],
      frames: [
        FrameEditState(
          sourceImageName: animatedFrameAssetName(0),
          extraPlacements: const {'extra-1': hidden},
        ),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
      ],
      imageSubjects: const [extra],
      trimStartMs: 20,
      trimEndMs: 160,
    );
    expect(original.schemaVersion, 1);

    final decoded = AnimatedEditorProject.decode(original.encode());
    expect(decoded.schemaVersion, 1);
    expect(decoded.trimStartMs, 20);
    expect(decoded.trimEndMs, 160);
    expect(decoded.isTrimmed, isTrue);
    expect(decoded.effectiveTrimEndMs, 160);

    final placement = decoded.frames[0].extraPlacements['extra-1'];
    expect(placement, isNotNull);
    expect(placement!.visible, isFalse);
    expect(placement.transform.scale, 0.25);
    expect(placement.transform.rotationRad, 1.2);
    expect(placement.transform.flipH, isTrue);
    expect(decoded.frames[1].extraPlacements, isEmpty);
  });

  test('legacy JSON without image_subjects decodes to an empty extras list', () {
    final encoded = AnimatedEditorProject(
      durationsMs: const [100],
      frames: [FrameEditState(sourceImageName: animatedFrameAssetName(0))],
    ).encode();
    final decoded = AnimatedEditorProject.decode(encoded);
    expect(decoded.imageSubjects, isEmpty);
  });

  test('trimmedToRange keeps overlapping frames and extras', () {
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
        FrameEditState(sourceImageName: animatedFrameAssetName(3)),
      ],
      imageSubjects: const [
        ImageSubject(id: 'e', sourceImageName: 'subject_e.png'),
      ],
    );
    expect(project.totalDurationMs, 400);

    final mid = project.trimmedToRange(startMs: 100, endMs: 300);
    expect(mid.frames.map((f) => f.sourceImageName), [
      'frame_001.png',
      'frame_002.png',
    ]);
    expect(mid.durationsMs, [100, 100]);
    expect(mid.imageSubjects.single.id, 'e');
    expect(mid.trimStartMs, 0);
    expect(mid.trimEndMs, isNull);
    expect(mid.isTrimmed, isFalse);

    expect(
      () => project.trimmedToRange(startMs: 0, endMs: 0),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          startsWith('trim_empty:'),
        ),
      ),
    );
    expect(
      () => project.trimmedToRange(startMs: 0, endMs: 50),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          startsWith('trim_too_short:'),
        ),
      ),
    );
  });

  test('legacy JSON without trim or extra_placements decodes as untrimmed', () {
    const encoded = '''
{
  "kind": "animated_frames",
  "schema_version": 1,
  "durations_ms": [100, 100],
  "frames": [
    {"source_image_name": "frame_000.png"},
    {"source_image_name": "frame_001.png"}
  ]
}''';
    final decoded = AnimatedEditorProject.decode(encoded);
    expect(decoded.trimStartMs, 0);
    expect(decoded.trimEndMs, isNull);
    expect(decoded.isTrimmed, isFalse);
    expect(decoded.effectiveTrimEndMs, decoded.totalDurationMs);
    expect(decoded.frames[0].extraPlacements, isEmpty);
    expect(decoded.frames[1].extraPlacements, isEmpty);
  });

  test('subjectsForFrame omits hidden extras and applies that frame transform', () {
    const extra = ImageSubject(
      id: 'extra-1',
      sourceImageName: 'subject_extra-1.png',
      transform: LayerTransform(scale: 0.5),
    );
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100],
      frames: [
        FrameEditState(
          sourceImageName: animatedFrameAssetName(0),
          extraPlacements: const {
            'extra-1': ExtraFramePlacement(
              transform: LayerTransform(scale: 0.2),
              visible: false,
            ),
          },
        ),
        FrameEditState(
          sourceImageName: animatedFrameAssetName(1),
          extraPlacements: const {
            'extra-1': ExtraFramePlacement(
              transform: LayerTransform(scale: 0.8),
            ),
          },
        ),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
      ],
      imageSubjects: const [extra],
    );

    expect(project.subjectsForFrame(0), isEmpty);
    expect(project.isExtraVisibleOnFrame('extra-1', 0), isFalse);
    expect(project.extraTransformOnFrame('extra-1', 0).scale, 0.2);
    expect(project.toEditorProject(0).imageSubjects, isEmpty);

    final onFrame1 = project.subjectsForFrame(1);
    expect(onFrame1, hasLength(1));
    expect(onFrame1.single.id, 'extra-1');
    expect(onFrame1.single.transform.scale, 0.8);
    expect(onFrame1.single.sourceImageName, 'subject_extra-1.png');
    expect(project.isExtraVisibleOnFrame('extra-1', 1), isTrue);
    expect(project.toEditorProject(1).imageSubjects.single.transform.scale, 0.8);

    final onFrame2 = project.subjectsForFrame(2);
    expect(onFrame2, hasLength(1));
    expect(onFrame2.single.id, 'extra-1');
    expect(onFrame2.single.transform.scale, 0.8);
    expect(project.extraPlacementOn('extra-1', 2), isNull);
    expect(project.isExtraVisibleOnFrame('extra-1', 2), isTrue);
    expect(project.extraTransformOnFrame('extra-1', 2).scale, 0.8);
    expect(project.toEditorProject(2).imageSubjects.single.transform.scale, 0.8);

    expect(
      () => project.extraTransformOnFrame('missing', 0),
      throwsA(isA<StateError>()),
    );
  });

  test('drawStrokes hold from previous explicit frame until overridden', () {
    const stroke = DrawStroke(
      id: 's1',
      kind: DrawBrushKind.pen,
      colorArgb: 0xFFFF0000,
      width: 4,
      points: [10.0, 10.0, 20.0, 20.0],
    );
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100],
      frames: [
        FrameEditState(
          sourceImageName: animatedFrameAssetName(0),
          drawStrokes: const [stroke],
        ),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
      ],
    );

    expect(project.frames[1].drawStrokes, isNull);
    expect(project.frames[2].drawStrokes, isNull);
    expect(project.drawStrokesOnFrame(0), hasLength(1));
    expect(project.drawStrokesOnFrame(0).single.id, 's1');
    expect(project.drawStrokesOnFrame(1), project.drawStrokesOnFrame(0));
    expect(project.drawStrokesOnFrame(2), project.drawStrokesOnFrame(0));
    expect(
      project.toEditorProject(2).drawStrokes,
      project.drawStrokesOnFrame(0),
    );

    final blocked = AnimatedEditorProject(
      durationsMs: const [100, 100, 100],
      frames: [
        FrameEditState(
          sourceImageName: animatedFrameAssetName(0),
          drawStrokes: const [stroke],
        ),
        FrameEditState(
          sourceImageName: animatedFrameAssetName(1),
          drawStrokes: const [],
        ),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
      ],
    );
    expect(blocked.drawStrokesOnFrame(2), isEmpty);
    expect(blocked.toEditorProject(2).drawStrokes, isEmpty);
  });

  test('textLayers hold from previous explicit frame until overridden', () {
    const layer = TextLayer(
      id: 't1',
      text: 'Hello',
      fontFamily: 'Inter',
    );
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100],
      frames: [
        FrameEditState(
          sourceImageName: animatedFrameAssetName(0),
          textLayers: const [layer],
        ),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
      ],
    );

    expect(project.frames[1].textLayers, isNull);
    expect(project.frames[2].textLayers, isNull);
    expect(project.textLayersOnFrame(0), hasLength(1));
    expect(project.textLayersOnFrame(0).single.id, 't1');
    expect(project.textLayersOnFrame(1), project.textLayersOnFrame(0));
    expect(project.textLayersOnFrame(2), project.textLayersOnFrame(0));
    expect(
      project.toEditorProject(2).textLayers,
      project.textLayersOnFrame(0),
    );

    final blocked = AnimatedEditorProject(
      durationsMs: const [100, 100, 100],
      frames: [
        FrameEditState(
          sourceImageName: animatedFrameAssetName(0),
          textLayers: const [layer],
        ),
        FrameEditState(
          sourceImageName: animatedFrameAssetName(1),
          textLayers: const [],
        ),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
      ],
    );
    expect(blocked.textLayersOnFrame(2), isEmpty);
    expect(blocked.toEditorProject(2).textLayers, isEmpty);
  });

  test(
    'encode omits null draw_strokes and text_layers; legacy empty array is explicit',
    () {
      final project = AnimatedEditorProject(
        durationsMs: const [100],
        frames: [FrameEditState(sourceImageName: animatedFrameAssetName(0))],
      );
      final frameJson = project.frames[0].toJson();
      expect(frameJson.containsKey('draw_strokes'), isFalse);
      expect(frameJson.containsKey('text_layers'), isFalse);

      const encoded = '''
{
  "kind": "animated_frames",
  "schema_version": 1,
  "durations_ms": [100],
  "frames": [
    {
      "source_image_name": "frame_000.png",
      "draw_strokes": []
    }
  ]
}''';
      final decoded = AnimatedEditorProject.decode(encoded);
      expect(decoded.frames[0].drawStrokes, isNotNull);
      expect(decoded.frames[0].drawStrokes, isEmpty);
    },
  );

  test('slicedForExport is identity when untrimmed and a reset slice when trimmed', () {
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
        FrameEditState(sourceImageName: animatedFrameAssetName(3)),
      ],
    );
    expect(project.isTrimmed, isFalse);
    expect(identical(project.slicedForExport(), project), isTrue);

    final trimmed = project.copyWith(trimStartMs: 100, trimEndMs: () => 300);
    expect(trimmed.isTrimmed, isTrue);
    expect(trimmed.effectiveTrimEndMs, 300);
    final sliced = trimmed.slicedForExport();
    final expected = trimmed.trimmedToRange(
      startMs: trimmed.trimStartMs,
      endMs: trimmed.effectiveTrimEndMs,
    );
    expect(sliced.isTrimmed, isFalse);
    expect(sliced.trimStartMs, 0);
    expect(sliced.trimEndMs, isNull);
    expect(sliced.durationsMs, expected.durationsMs);
    expect(
      sliced.frames.map((f) => f.sourceImageName),
      expected.frames.map((f) => f.sourceImageName),
    );
  });

  test('playableFrameIndices match trimmedToRange and edge playback is overlap', () {
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
        FrameEditState(sourceImageName: animatedFrameAssetName(3)),
      ],
      trimStartMs: 50,
      trimEndMs: 250,
    );
    expect(project.playableFrameIndices, [0, 1, 2]);
    expect(project.playbackDurationMs(0), 50);
    expect(project.playbackDurationMs(1), 100);
    expect(project.playbackDurationMs(2), 50);

    final sliced = project.trimmedToRange(
      startMs: project.trimStartMs,
      endMs: project.effectiveTrimEndMs,
    );
    expect(
      project.playableFrameIndices.map((i) => project.frames[i].sourceImageName),
      sliced.frames.map((f) => f.sourceImageName),
    );
    expect(
      project.playableFrameIndices.map(project.playbackDurationMs),
      sliced.durationsMs,
    );

    final barelyMissesFirst = project.copyWith(
      trimStartMs: 93,
      trimEndMs: () => 300,
    );
    expect(barelyMissesFirst.playableFrameIndices, [1, 2]);
  });

  test('encode/decode round-trips extra placement mask override', () {
    const extra = ImageSubject(
      id: 'e',
      sourceImageName: 'subject_e.png',
      maskImageName: 'subject_e_mask.png',
    );
    const override = ExtraFramePlacement(
      transform: LayerTransform(scale: 0.75),
      maskOverridden: true,
      maskImageName: 'subject_e_frame_001_mask.png',
    );
    final original = AnimatedEditorProject(
      durationsMs: const [80, 120],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(
          sourceImageName: animatedFrameAssetName(1),
          extraPlacements: const {'e': override},
        ),
      ],
      imageSubjects: const [extra],
    );

    final decoded = AnimatedEditorProject.decode(original.encode());
    final placement = decoded.frames[1].extraPlacements['e'];
    expect(placement, isNotNull);
    expect(placement!.maskOverridden, isTrue);
    expect(placement.maskImageName, 'subject_e_frame_001_mask.png');
    expect(decoded.frames[0].extraPlacements, isEmpty);
  });

  test('legacy placement JSON without mask keys decodes as not overridden', () {
    const encoded = '''
{
  "kind": "animated_frames",
  "schema_version": 1,
  "durations_ms": [100, 100],
  "frames": [
    {
      "source_image_name": "frame_000.png",
      "extra_placements": {
        "e": {
          "transform": {"scale": 0.5},
          "visible": true
        }
      }
    },
    {"source_image_name": "frame_001.png"}
  ]
}''';
    final decoded = AnimatedEditorProject.decode(encoded);
    final placement = decoded.frames[0].extraPlacements['e'];
    expect(placement, isNotNull);
    expect(placement!.maskOverridden, isFalse);
    expect(placement.maskImageName, isNull);
    expect(placement.visible, isTrue);
    expect(placement.transform.scale, 0.5);
  });

  test('subjectsForFrame applies override mask only on that frame', () {
    const extra = ImageSubject(
      id: 'e',
      sourceImageName: 'subject_e.png',
      maskImageName: 'subject_e_mask.png',
    );
    final overrideName = animatedExtraFrameMaskAssetName('e', 1);
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(
          sourceImageName: animatedFrameAssetName(1),
          extraPlacements: {
            'e': ExtraFramePlacement(
              transform: const LayerTransform(scale: 0.8),
              maskOverridden: true,
              maskImageName: overrideName,
            ),
          },
        ),
      ],
      imageSubjects: const [extra],
    );

    expect(overrideName, 'subject_e_frame_001_mask.png');

    final onFrame0 = project.subjectsForFrame(0);
    expect(onFrame0, hasLength(1));
    expect(onFrame0.single.maskImageName, 'subject_e_mask.png');
    expect(project.extraMaskImageNameOnFrame('e', 0), 'subject_e_mask.png');
    expect(project.toEditorProject(0).imageSubjects.single.maskImageName,
        'subject_e_mask.png');

    final onFrame1 = project.subjectsForFrame(1);
    expect(onFrame1, hasLength(1));
    expect(onFrame1.single.maskImageName, 'subject_e_frame_001_mask.png');
    expect(onFrame1.single.transform.scale, 0.8);
    expect(onFrame1.single.sourceImageName, 'subject_e.png');
    expect(
      project.extraMaskImageNameOnFrame('e', 1),
      'subject_e_frame_001_mask.png',
    );
    expect(
      project.toEditorProject(1).imageSubjects.single.maskImageName,
      'subject_e_frame_001_mask.png',
    );
  });

  test('override with null maskImageName clears mask on that frame only', () {
    const extra = ImageSubject(
      id: 'e',
      sourceImageName: 'subject_e.png',
      maskImageName: 'subject_e_mask.png',
    );
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(
          sourceImageName: animatedFrameAssetName(1),
          extraPlacements: const {
            'e': ExtraFramePlacement(
              transform: LayerTransform(),
              maskOverridden: true,
              maskImageName: null,
            ),
          },
        ),
      ],
      imageSubjects: const [extra],
    );

    expect(project.subjectsForFrame(0).single.maskImageName, 'subject_e_mask.png');
    expect(project.extraMaskImageNameOnFrame('e', 0), 'subject_e_mask.png');
    expect(
      project.toEditorProject(0).imageSubjects.single.maskImageName,
      'subject_e_mask.png',
    );

    expect(project.subjectsForFrame(1).single.maskImageName, isNull);
    expect(project.extraMaskImageNameOnFrame('e', 1), isNull);
    expect(project.toEditorProject(1).imageSubjects.single.maskImageName, isNull);
  });

  test('decode rejects static editor JSON', () {
    expect(
      () => AnimatedEditorProject.decode(
        '{"schema_version":1,"source_image_name":"source.png"}',
      ),
      throwsFormatException,
    );
  });

  test('encode/decode round-trips playback mode and speed', () {
    final original = AnimatedEditorProject(
      durationsMs: const [80, 120],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
      ],
      playbackMode: PlaybackMode.reverse,
      playbackSpeed: 2.0,
    );
    final decoded = AnimatedEditorProject.decode(original.encode());
    expect(decoded.playbackMode, PlaybackMode.reverse);
    expect(decoded.playbackSpeed, 2.0);
    expect(decoded.schemaVersion, 1);
  });

  test('legacy JSON without playback keys decodes as forward at 1.0', () {
    const encoded = '''
{
  "kind": "animated_frames",
  "schema_version": 1,
  "durations_ms": [100, 100],
  "frames": [
    {"source_image_name": "frame_000.png"},
    {"source_image_name": "frame_001.png"}
  ]
}''';
    final decoded = AnimatedEditorProject.decode(encoded);
    expect(decoded.playbackMode, PlaybackMode.forward);
    expect(decoded.playbackSpeed, 1.0);
  });

  test('reverse slicedForExport reverses frames but encode keeps original order', () {
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
        FrameEditState(sourceImageName: animatedFrameAssetName(3)),
      ],
      playbackMode: PlaybackMode.reverse,
    );
    expect(project.isTrimmed, isFalse);
    expect(identical(project.slicedForExport(), project), isFalse);

    final sliced = project.slicedForExport();
    expect(
      sliced.frames.map((f) => f.sourceImageName),
      [
        'frame_003.png',
        'frame_002.png',
        'frame_001.png',
        'frame_000.png',
      ],
    );
    expect(sliced.playbackMode, PlaybackMode.forward);
    expect(sliced.playbackSpeed, 1.0);
    expect(sliced.isTrimmed, isFalse);

    final encoded = AnimatedEditorProject.decode(project.encode());
    expect(
      encoded.frames.map((f) => f.sourceImageName),
      [
        'frame_000.png',
        'frame_001.png',
        'frame_002.png',
        'frame_003.png',
      ],
    );
    expect(encoded.playbackMode, PlaybackMode.reverse);
  });

  test('encode/decode round-trips primary subject transform and crop', () {
    const transform = LayerTransform(
      offset: Offset(15, -8),
      scale: 1.25,
      rotationRad: 0.75,
      flipH: true,
    );
    const crop = CropRect(10, 20, 200, 180);
    final original = AnimatedEditorProject(
      durationsMs: const [80, 120],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
      ],
      subjectTransform: transform,
      cropRect: crop,
    );

    final decoded = AnimatedEditorProject.decode(original.encode());
    expect(decoded.subjectTransform.offset, const Offset(15, -8));
    expect(decoded.subjectTransform.scale, 1.25);
    expect(decoded.subjectTransform.rotationRad, 0.75);
    expect(decoded.subjectTransform.flipH, isTrue);
    expect(decoded.cropRect, isNotNull);
    expect(decoded.cropRect!.left, 10);
    expect(decoded.cropRect!.top, 20);
    expect(decoded.cropRect!.width, 200);
    expect(decoded.cropRect!.height, 180);
    expect(decoded.schemaVersion, 1);
  });

  test('toEditorProject passes primary subject transform and crop', () {
    const transform = LayerTransform(
      offset: Offset(15, -8),
      scale: 1.25,
      rotationRad: 0.75,
      flipH: true,
    );
    const crop = CropRect(10, 20, 200, 180);
    final project = AnimatedEditorProject(
      durationsMs: const [100],
      frames: [FrameEditState(sourceImageName: animatedFrameAssetName(0))],
      subjectTransform: transform,
      cropRect: crop,
    );

    final synthetic = project.toEditorProject(0);
    expect(synthetic.subjectTransform.offset, const Offset(15, -8));
    expect(synthetic.subjectTransform.scale, 1.25);
    expect(synthetic.subjectTransform.rotationRad, 0.75);
    expect(synthetic.subjectTransform.flipH, isTrue);
    expect(synthetic.cropRect, crop);
  });

  test('legacy JSON without subject_transform or crop_rect decodes as identity', () {
    const encoded = '''
{
  "kind": "animated_frames",
  "schema_version": 1,
  "durations_ms": [100, 100],
  "frames": [
    {"source_image_name": "frame_000.png"},
    {"source_image_name": "frame_001.png"}
  ]
}''';
    final decoded = AnimatedEditorProject.decode(encoded);
    expect(decoded.subjectTransform, const LayerTransform());
    expect(decoded.cropRect, isNull);
  });

  test('copyWith cropRect callback clears an existing crop', () {
    final project = AnimatedEditorProject(
      durationsMs: const [100],
      frames: [FrameEditState(sourceImageName: animatedFrameAssetName(0))],
      cropRect: const CropRect(10, 20, 200, 180),
    );
    expect(project.cropRect, isNotNull);

    final cleared = project.copyWith(cropRect: () => null);
    expect(cleared.cropRect, isNull);
    expect(project.cropRect, isNotNull);
  });

  test('trimmedToRange and applyPlaybackTransform keep transform and crop', () {
    const transform = LayerTransform(
      offset: Offset(4, 6),
      scale: 0.9,
      rotationRad: 0.1,
      flipH: true,
    );
    const crop = CropRect(10, 20, 200, 180);
    final project = AnimatedEditorProject(
      durationsMs: const [100, 100, 100, 100],
      frames: [
        FrameEditState(sourceImageName: animatedFrameAssetName(0)),
        FrameEditState(sourceImageName: animatedFrameAssetName(1)),
        FrameEditState(sourceImageName: animatedFrameAssetName(2)),
        FrameEditState(sourceImageName: animatedFrameAssetName(3)),
      ],
      subjectTransform: transform,
      cropRect: crop,
      playbackMode: PlaybackMode.reverse,
      playbackSpeed: 2.0,
    );

    final trimmed = project.trimmedToRange(startMs: 100, endMs: 300);
    expect(trimmed.subjectTransform.offset, transform.offset);
    expect(trimmed.subjectTransform.scale, transform.scale);
    expect(trimmed.subjectTransform.rotationRad, transform.rotationRad);
    expect(trimmed.subjectTransform.flipH, transform.flipH);
    expect(trimmed.cropRect, crop);

    final played = project.applyPlaybackTransform();
    expect(played.subjectTransform.offset, transform.offset);
    expect(played.subjectTransform.scale, transform.scale);
    expect(played.subjectTransform.rotationRad, transform.rotationRad);
    expect(played.subjectTransform.flipH, transform.flipH);
    expect(played.cropRect, crop);
  });
}
