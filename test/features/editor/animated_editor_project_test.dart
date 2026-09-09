import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/features/editor/animated_editor_project.dart';
import 'package:sticker_forge/features/editor/editor_project.dart';

void main() {
  test('asset names are zero-padded', () {
    expect(animatedFrameAssetName(0), 'frame_000.png');
    expect(animatedFrameMaskAssetName(12), 'frame_012_mask.png');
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

    expect(
      () => project.trimmedToRange(startMs: 0, endMs: 0),
      throwsFormatException,
    );
    expect(
      () => project.trimmedToRange(startMs: 0, endMs: 50),
      throwsFormatException,
    );
  });

  test('decode rejects static editor JSON', () {
    expect(
      () => AnimatedEditorProject.decode(
        '{"schema_version":1,"source_image_name":"source.png"}',
      ),
      throwsFormatException,
    );
  });
}
