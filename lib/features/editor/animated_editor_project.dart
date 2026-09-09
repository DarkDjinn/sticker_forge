/// Animated sticker editor document, stored in [Sticker.projectJson].
///
/// Distinct from [EditorProject] (static, schemaVersion default 1).
/// Discriminator: JSON `kind` == [animatedEditorKind]. Do not reuse
/// static `source.png` names — frames are `frame_000.png`.
library;

import 'dart:convert';
import 'dart:math' as math;

import '../../domain/sticker_specs.dart';
import 'editor_project.dart';

/// JSON `kind` for [AnimatedEditorProject.encode].
const animatedEditorKind = 'animated_frames';

/// `frame_000.png` — 512×512 PNG of extracted frame [index].
String animatedFrameAssetName(int index) {
  if (index < 0) {
    throw ArgumentError.value(index, 'index', 'must be >= 0');
  }
  return 'frame_${index.toString().padLeft(3, '0')}.png';
}

/// Optional cutout mask for [index] (`frame_000_mask.png`).
String animatedFrameMaskAssetName(int index) {
  if (index < 0) {
    throw ArgumentError.value(index, 'index', 'must be >= 0');
  }
  return 'frame_${index.toString().padLeft(3, '0')}_mask.png';
}

/// True when [projectJson] is an [AnimatedEditorProject] payload.
bool looksLikeAnimatedEditorProject(String? projectJson) {
  if (projectJson == null || projectJson.isEmpty) return false;
  try {
    final decoded = jsonDecode(projectJson);
    return decoded is Map && decoded['kind'] == animatedEditorKind;
  } catch (_) {
    return false;
  }
}

/// One frame's editable state. Timing lives on the parent project.
class FrameEditState {
  const FrameEditState({
    required this.sourceImageName,
    this.maskImageName,
    this.adjust = const SubjectAdjust(),
    this.drawStrokes = const [],
  });

  final String sourceImageName;
  final String? maskImageName;
  final SubjectAdjust adjust;
  final List<DrawStroke> drawStrokes;

  FrameEditState copyWith({
    String? Function()? maskImageName,
    SubjectAdjust? adjust,
    List<DrawStroke>? drawStrokes,
  }) {
    return FrameEditState(
      sourceImageName: sourceImageName,
      maskImageName: maskImageName != null
          ? maskImageName()
          : this.maskImageName,
      adjust: adjust ?? this.adjust,
      drawStrokes: drawStrokes ?? this.drawStrokes,
    );
  }

  Map<String, Object?> toJson() => {
    'source_image_name': sourceImageName,
    'mask_image_name': maskImageName,
    'adjust': adjust.toJson(),
    'draw_strokes': drawStrokes.map((s) => s.toJson()).toList(),
  };

  factory FrameEditState.fromJson(Map<String, Object?> json) {
    SubjectAdjust adjust = const SubjectAdjust();
    if (json['adjust'] is Map) {
      adjust = SubjectAdjust.fromJson(
        Map<String, Object?>.from(json['adjust']! as Map),
      );
    }
    final strokes = <DrawStroke>[];
    final rawStrokes = json['draw_strokes'];
    if (rawStrokes is List) {
      for (final entry in rawStrokes) {
        if (entry is! Map) {
          throw const FormatException('invalid value for key: draw_strokes');
        }
        strokes.add(DrawStroke.fromJson(Map<String, Object?>.from(entry)));
      }
    }
    final source = json['source_image_name'];
    if (source is! String || source.isEmpty) {
      throw const FormatException('missing required key: source_image_name');
    }
    final mask = json['mask_image_name'];
    return FrameEditState(
      sourceImageName: source,
      maskImageName: mask is String && mask.isNotEmpty ? mask : null,
      adjust: adjust,
      drawStrokes: strokes,
    );
  }
}

/// Multi-frame editor document. [schemaVersion] is this document's version
/// (starts at 1) — not [EditorProject.schemaVersion].
class AnimatedEditorProject {
  const AnimatedEditorProject({
    this.schemaVersion = 1,
    required this.durationsMs,
    required this.frames,
    this.outline = const OutlineSettings(enabled: false),
    this.imageSubjects = const [],
  });

  final int schemaVersion;
  final List<int> durationsMs;
  final List<FrameEditState> frames;
  final OutlineSettings outline;

  /// Project-wide extras — same list on every frame. Rendered via
  /// [toEditorProject] so [EditorExportService.renderRgba] paints them
  /// without export-service changes.
  final List<ImageSubject> imageSubjects;

  /// Sum of [durationsMs]. Used by in-editor trim sliders.
  int get totalDurationMs =>
      durationsMs.fold<int>(0, (sum, duration) => sum + duration);

  /// Inclusive [startMs], exclusive [endMs], same overlap rules as
  /// `sliceExtractedAnimation`. Keeps extras/outline. Throws
  /// [FormatException] when the range is empty or fewer than 2 frames
  /// survive (`trim_empty` / `trim_too_short` in the message).
  AnimatedEditorProject trimmedToRange({
    required int startMs,
    required int endMs,
  }) {
    final totalMs = totalDurationMs;
    final clampedStart = _clampToTimeline(startMs, totalMs);
    final clampedEnd = _clampToTimeline(endMs, totalMs);
    if (clampedStart >= clampedEnd) {
      throw const FormatException(
        'trim_empty: Pick a start before the end',
      );
    }

    final keptFrames = <FrameEditState>[];
    final keptDurations = <int>[];
    var frameStart = 0;
    for (var i = 0; i < durationsMs.length; i++) {
      final duration = durationsMs[i];
      final frameEnd = frameStart + duration;
      final overlapStart = math.max(frameStart, clampedStart);
      final overlapEnd = math.min(frameEnd, clampedEnd);
      final overlap = overlapEnd - overlapStart;
      if (overlap >= StickerSpecs.minAnimationFrameMs) {
        keptFrames.add(frames[i]);
        keptDurations.add(overlap);
      }
      frameStart = frameEnd;
    }

    if (keptFrames.length < 2) {
      throw const FormatException(
        'trim_too_short: That trim is too short — leave at least two frames',
      );
    }

    return copyWith(durationsMs: keptDurations, frames: keptFrames);
  }

  AnimatedEditorProject copyWith({
    List<int>? durationsMs,
    List<FrameEditState>? frames,
    OutlineSettings? outline,
    List<ImageSubject>? imageSubjects,
  }) {
    return AnimatedEditorProject(
      schemaVersion: schemaVersion,
      durationsMs: durationsMs ?? this.durationsMs,
      frames: frames ?? this.frames,
      outline: outline ?? this.outline,
      imageSubjects: imageSubjects ?? this.imageSubjects,
    );
  }

  /// Synthetic static project for [EditorExportService.renderRgba] on
  /// [frameIndex]. Identity transform on the primary frame; extras and
  /// per-frame draw strokes pass through unchanged.
  EditorProject toEditorProject(int frameIndex) {
    if (frameIndex < 0 || frameIndex >= frames.length) {
      throw RangeError.index(frameIndex, frames, 'frameIndex');
    }
    final frame = frames[frameIndex];
    return EditorProject(
      sourceImageName: frame.sourceImageName,
      maskImageName: frame.maskImageName,
      outline: outline,
      adjust: frame.adjust,
      drawStrokes: frame.drawStrokes,
      imageSubjects: imageSubjects,
    );
  }

  Map<String, Object?> toJson() => {
    'kind': animatedEditorKind,
    'schema_version': schemaVersion,
    'durations_ms': durationsMs,
    'frames': frames.map((f) => f.toJson()).toList(),
    'outline': outline.toJson(),
    'image_subjects': imageSubjects.map((s) => s.toJson()).toList(),
  };

  String encode() => jsonEncode(toJson());

  static AnimatedEditorProject decode(String projectJson) {
    final decoded = jsonDecode(projectJson);
    if (decoded is! Map) {
      throw const FormatException('expected JSON object');
    }
    return AnimatedEditorProject.fromJson(Map<String, Object?>.from(decoded));
  }

  factory AnimatedEditorProject.fromJson(Map<String, Object?> json) {
    if (json['kind'] != animatedEditorKind) {
      throw const FormatException('expected kind animated_frames');
    }
    final schema = json['schema_version'];
    final schemaVersion = schema is num ? schema.toInt() : 1;

    final rawDurations = json['durations_ms'];
    if (rawDurations is! List) {
      throw const FormatException('missing required key: durations_ms');
    }
    final durationsMs = <int>[];
    for (final entry in rawDurations) {
      if (entry is! num) {
        throw const FormatException('invalid value for key: durations_ms');
      }
      durationsMs.add(entry.toInt());
    }

    final rawFrames = json['frames'];
    if (rawFrames is! List || rawFrames.isEmpty) {
      throw const FormatException('missing required key: frames');
    }
    final frames = <FrameEditState>[];
    for (final entry in rawFrames) {
      if (entry is! Map) {
        throw const FormatException('invalid value for key: frames');
      }
      frames.add(FrameEditState.fromJson(Map<String, Object?>.from(entry)));
    }
    if (frames.length != durationsMs.length) {
      throw const FormatException('frames and durations_ms length mismatch');
    }

    OutlineSettings outline = const OutlineSettings(enabled: false);
    if (json['outline'] is Map) {
      outline = OutlineSettings.fromJson(
        Map<String, Object?>.from(json['outline']! as Map),
      );
    }

    final imageSubjects = <ImageSubject>[];
    if (json.containsKey('image_subjects') && json['image_subjects'] != null) {
      final raw = json['image_subjects'];
      if (raw is! List) {
        throw const FormatException('invalid value for key: image_subjects');
      }
      for (final entry in raw) {
        if (entry is! Map) {
          throw const FormatException('invalid value for key: image_subjects');
        }
        imageSubjects.add(
          ImageSubject.fromJson(
            Map<String, Object?>.from(entry),
            fallbackOutline: const OutlineSettings(enabled: false),
          ),
        );
      }
    }

    return AnimatedEditorProject(
      schemaVersion: schemaVersion,
      durationsMs: durationsMs,
      frames: frames,
      outline: outline,
      imageSubjects: imageSubjects,
    );
  }
}

int _clampToTimeline(int ms, int totalMs) {
  if (ms < 0) return 0;
  if (ms > totalMs) return totalMs;
  return ms;
}
