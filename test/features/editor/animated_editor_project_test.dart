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

  test('decode rejects static editor JSON', () {
    expect(
      () => AnimatedEditorProject.decode(
        '{"schema_version":1,"source_image_name":"source.png"}',
      ),
      throwsFormatException,
    );
  });
}
