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
import 'playback_mode.dart';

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

/// Per-frame extra mask override (`subject_{id}_frame_001_mask.png`).
/// Frame 0 writes the shared `subject_{id}_mask.png` instead.
String animatedExtraFrameMaskAssetName(String id, int frameIndex) {
  if (id.isEmpty) {
    throw ArgumentError.value(id, 'id', 'must not be empty');
  }
  if (frameIndex < 0) {
    throw ArgumentError.value(frameIndex, 'frameIndex', 'must be >= 0');
  }
  return 'subject_${id}_frame_${frameIndex.toString().padLeft(3, '0')}_mask.png';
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

/// Per-frame extra placement. Absent from [FrameEditState.extraPlacements]
/// means this frame holds the nearest previous placement (walk back);
/// if none, the extra is visible and uses [ImageSubject] transform + mask.
class ExtraFramePlacement {
  const ExtraFramePlacement({
    required this.transform,
    this.visible = true,
    this.maskOverridden = false,
    this.maskImageName,
  });

  final LayerTransform transform;
  final bool visible;

  /// When true, this frame uses [maskImageName] instead of
  /// [ImageSubject.maskImageName]. A null [maskImageName] means no cutout
  /// on this frame.
  final bool maskOverridden;
  final String? maskImageName;

  ExtraFramePlacement copyWith({
    LayerTransform? transform,
    bool? visible,
    bool? maskOverridden,
    String? Function()? maskImageName,
  }) {
    return ExtraFramePlacement(
      transform: transform ?? this.transform,
      visible: visible ?? this.visible,
      maskOverridden: maskOverridden ?? this.maskOverridden,
      maskImageName: maskImageName != null
          ? maskImageName()
          : this.maskImageName,
    );
  }

  Map<String, Object?> toJson() => {
    'transform': transform.toJson(),
    'visible': visible,
    'mask_overridden': maskOverridden,
    'mask_image_name': maskImageName,
  };

  factory ExtraFramePlacement.fromJson(Map<String, Object?> json) {
    LayerTransform transform = const LayerTransform();
    if (json['transform'] is Map) {
      transform = LayerTransform.fromJson(
        Map<String, Object?>.from(json['transform']! as Map),
      );
    }
    final visible = json['visible'];
    final overridden = json['mask_overridden'];
    final mask = json['mask_image_name'];
    return ExtraFramePlacement(
      transform: transform,
      visible: visible is bool ? visible : true,
      maskOverridden: overridden is bool ? overridden : false,
      maskImageName: mask is String && mask.isNotEmpty ? mask : null,
    );
  }
}

/// One frame's editable state. Timing lives on the parent project.
class FrameEditState {
  const FrameEditState({
    required this.sourceImageName,
    this.maskImageName,
    this.adjust = const SubjectAdjust(),
    this.drawStrokes,
    this.textLayers,
    this.extraPlacements = const {},
  });

  final String sourceImageName;
  final String? maskImageName;
  final SubjectAdjust adjust;

  /// Null = inherit [AnimatedEditorProject.drawStrokesOnFrame] from the
  /// nearest previous explicit frame. A present list (including empty) is
  /// this frame's hold value until a later frame sets its own.
  final List<DrawStroke>? drawStrokes;

  /// Null = inherit [AnimatedEditorProject.textLayersOnFrame]. Same hold
  /// rule as [drawStrokes].
  final List<TextLayer>? textLayers;

  /// Per-frame extra transform, visibility, and optional mask override.
  final Map<String, ExtraFramePlacement> extraPlacements;

  FrameEditState copyWith({
    String? Function()? maskImageName,
    SubjectAdjust? adjust,
    List<DrawStroke>? Function()? drawStrokes,
    List<TextLayer>? Function()? textLayers,
    Map<String, ExtraFramePlacement>? extraPlacements,
  }) {
    return FrameEditState(
      sourceImageName: sourceImageName,
      maskImageName: maskImageName != null
          ? maskImageName()
          : this.maskImageName,
      adjust: adjust ?? this.adjust,
      drawStrokes: drawStrokes != null ? drawStrokes() : this.drawStrokes,
      textLayers: textLayers != null ? textLayers() : this.textLayers,
      extraPlacements: extraPlacements ?? this.extraPlacements,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'source_image_name': sourceImageName,
      'mask_image_name': maskImageName,
      'adjust': adjust.toJson(),
      if (drawStrokes != null)
        'draw_strokes': drawStrokes!.map((s) => s.toJson()).toList(),
      if (textLayers != null)
        'text_layers': textLayers!.map((s) => s.toJson()).toList(),
      'extra_placements': {
        for (final entry in extraPlacements.entries)
          entry.key: entry.value.toJson(),
      },
    };
  }

  factory FrameEditState.fromJson(Map<String, Object?> json) {
    SubjectAdjust adjust = const SubjectAdjust();
    if (json['adjust'] is Map) {
      adjust = SubjectAdjust.fromJson(
        Map<String, Object?>.from(json['adjust']! as Map),
      );
    }
    List<DrawStroke>? strokes;
    if (json.containsKey('draw_strokes')) {
      final rawStrokes = json['draw_strokes'];
      if (rawStrokes is! List) {
        throw const FormatException('invalid value for key: draw_strokes');
      }
      strokes = <DrawStroke>[];
      for (final entry in rawStrokes) {
        if (entry is! Map) {
          throw const FormatException('invalid value for key: draw_strokes');
        }
        strokes.add(DrawStroke.fromJson(Map<String, Object?>.from(entry)));
      }
    }
    List<TextLayer>? textLayers;
    if (json.containsKey('text_layers')) {
      final rawText = json['text_layers'];
      if (rawText is! List) {
        throw const FormatException('invalid value for key: text_layers');
      }
      textLayers = <TextLayer>[];
      for (final entry in rawText) {
        if (entry is! Map) {
          throw const FormatException('invalid value for key: text_layers');
        }
        textLayers.add(TextLayer.fromJson(Map<String, Object?>.from(entry)));
      }
    }
    final source = json['source_image_name'];
    if (source is! String || source.isEmpty) {
      throw const FormatException('missing required key: source_image_name');
    }
    final mask = json['mask_image_name'];
    final extraPlacements = <String, ExtraFramePlacement>{};
    final rawPlacements = json['extra_placements'];
    if (rawPlacements != null) {
      if (rawPlacements is! Map) {
        throw const FormatException('invalid value for key: extra_placements');
      }
      for (final entry in rawPlacements.entries) {
        final value = entry.value;
        if (value is! Map) {
          throw const FormatException(
            'invalid value for key: extra_placements',
          );
        }
        extraPlacements[entry.key.toString()] = ExtraFramePlacement.fromJson(
          Map<String, Object?>.from(value),
        );
      }
    }
    return FrameEditState(
      sourceImageName: source,
      maskImageName: mask is String && mask.isNotEmpty ? mask : null,
      adjust: adjust,
      drawStrokes: strokes,
      textLayers: textLayers,
      extraPlacements: extraPlacements,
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
    this.subjectTransform = const LayerTransform(),
    this.cropRect,
    this.trimStartMs = 0,
    this.trimEndMs,
    this.playbackMode = PlaybackMode.forward,
    this.playbackSpeed = 1.0,
  });

  final int schemaVersion;
  final List<int> durationsMs;
  final List<FrameEditState> frames;
  final OutlineSettings outline;

  /// Project-wide extra assets (pixels, mask, default transform). Per-frame
  /// transform and visibility live on [FrameEditState.extraPlacements].
  /// [toEditorProject] uses [subjectsForFrame].
  final List<ImageSubject> imageSubjects;

  /// Project-wide move/scale/rotate/flip of the primary animation. Applies
  /// to every frame. Per-frame extras stay on [FrameEditState.extraPlacements].
  final LayerTransform subjectTransform;

  /// Project-wide crop of each frame PNG, in that PNG's source pixels.
  /// Null = full frame. Same [CropRect] contract as [EditorProject.cropRect].
  final CropRect? cropRect;

  /// Inclusive in-point on the full timeline. Default 0. Does not delete
  /// frames — [slicedForExport] / playback honor this window.
  final int trimStartMs;

  /// Exclusive out-point. Null means the end of [totalDurationMs].
  final int? trimEndMs;

  /// Preview + export direction. Default [PlaybackMode.forward].
  final PlaybackMode playbackMode;

  /// One of [kAllowedPlaybackSpeeds]. Default 1.0.
  final double playbackSpeed;

  /// Sum of [durationsMs]. Used by in-editor trim sliders.
  int get totalDurationMs =>
      durationsMs.fold<int>(0, (sum, duration) => sum + duration);

  /// Exclusive out-point, defaulting to [totalDurationMs] when unset.
  int get effectiveTrimEndMs => trimEndMs ?? totalDurationMs;

  /// True when the stored window is narrower than the full timeline.
  bool get isTrimmed => trimStartMs != 0 || trimEndMs != null;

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

    return copyWith(
      durationsMs: keptDurations,
      frames: keptFrames,
      trimStartMs: 0,
      trimEndMs: () => null,
    );
  }

  /// Frame indices whose overlap with `[trimStartMs, effectiveTrimEndMs)`
  /// is at least [StickerSpecs.minAnimationFrameMs], in timeline order.
  List<int> get playableFrameIndices {
    final start = trimStartMs;
    final end = effectiveTrimEndMs;
    final indices = <int>[];
    var frameStart = 0;
    for (var i = 0; i < durationsMs.length; i++) {
      final duration = durationsMs[i];
      final frameEnd = frameStart + duration;
      final overlapStart = math.max(frameStart, start);
      final overlapEnd = math.min(frameEnd, end);
      if (overlapEnd - overlapStart >= StickerSpecs.minAnimationFrameMs) {
        indices.add(i);
      }
      frameStart = frameEnd;
    }
    return indices;
  }

  /// Overlap of [frameIndex] with the trim window, or the full frame
  /// duration when the frame sits outside the window.
  int playbackDurationMs(int frameIndex) {
    if (frameIndex < 0 || frameIndex >= frames.length) {
      throw RangeError.index(frameIndex, frames, 'frameIndex');
    }
    var frameStart = 0;
    for (var i = 0; i < frameIndex; i++) {
      frameStart += durationsMs[i];
    }
    final frameEnd = frameStart + durationsMs[frameIndex];
    final overlapStart = math.max(frameStart, trimStartMs);
    final overlapEnd = math.min(frameEnd, effectiveTrimEndMs);
    final overlap = overlapEnd - overlapStart;
    return overlap > 0 ? overlap : durationsMs[frameIndex];
  }

  /// Play order after [playbackMode] (trim window only; speed is duration).
  List<int> get playbackSequenceIndices {
    return buildPlaybackSequence(
      playable: playableFrameIndices,
      mode: playbackMode,
    );
  }

  /// [playbackDurationMs] scaled by [playbackSpeed].
  int scaledPlaybackDurationMs(int frameIndex) {
    return scaleFrameDurationMs(playbackDurationMs(frameIndex), playbackSpeed);
  }

  /// Materializes reverse / boomerang / speed onto a trim-baked copy.
  /// Resets mode/speed to defaults so a second apply is identity.
  AnimatedEditorProject applyPlaybackTransform() {
    var nextFrames = List<FrameEditState>.of(frames);
    var nextDurations = scalePlaybackDurations(durationsMs, playbackSpeed);
    switch (playbackMode) {
      case PlaybackMode.forward:
        break;
      case PlaybackMode.reverse:
        nextFrames = nextFrames.reversed.toList();
        nextDurations = nextDurations.reversed.toList();
      case PlaybackMode.boomerang:
        if (nextFrames.length >= 2) {
          nextFrames = [
            ...nextFrames,
            ...nextFrames.sublist(1, nextFrames.length - 1).reversed,
          ];
          nextDurations = [
            ...nextDurations,
            ...nextDurations.sublist(1, nextDurations.length - 1).reversed,
          ];
        }
    }
    nextDurations = fitDurationsToMaxTotal(nextDurations);
    if (nextDurations.length < nextFrames.length) {
      nextFrames = nextFrames.sublist(0, nextDurations.length);
    }
    return copyWith(
      frames: nextFrames,
      durationsMs: nextDurations,
      trimStartMs: 0,
      trimEndMs: () => null,
      playbackMode: PlaybackMode.forward,
      playbackSpeed: 1.0,
    );
  }

  ExtraFramePlacement? extraPlacementOn(String subjectId, int frameIndex) {
    if (frameIndex < 0 || frameIndex >= frames.length) {
      throw RangeError.index(frameIndex, frames, 'frameIndex');
    }
    return frames[frameIndex].extraPlacements[subjectId];
  }

  ExtraFramePlacement? _nearestExtraPlacement(String subjectId, int frameIndex) {
    if (frameIndex < 0 || frameIndex >= frames.length) {
      throw RangeError.index(frameIndex, frames, 'frameIndex');
    }
    for (var i = frameIndex; i >= 0; i--) {
      final placement = frames[i].extraPlacements[subjectId];
      if (placement != null) return placement;
    }
    return null;
  }

  bool isExtraVisibleOnFrame(String subjectId, int frameIndex) {
    return _nearestExtraPlacement(subjectId, frameIndex)?.visible ?? true;
  }

  LayerTransform extraTransformOnFrame(String subjectId, int frameIndex) {
    final placement = _nearestExtraPlacement(subjectId, frameIndex);
    if (placement != null) return placement.transform;
    for (final subject in imageSubjects) {
      if (subject.id == subjectId) return subject.transform;
    }
    throw StateError('No image subject "$subjectId" in this editor project');
  }

  /// Nearest previous [ExtraFramePlacement.maskOverridden], else
  /// [ImageSubject.maskImageName].
  String? extraMaskImageNameOnFrame(String subjectId, int frameIndex) {
    if (frameIndex < 0 || frameIndex >= frames.length) {
      throw RangeError.index(frameIndex, frames, 'frameIndex');
    }
    for (var i = frameIndex; i >= 0; i--) {
      final placement = frames[i].extraPlacements[subjectId];
      if (placement != null && placement.maskOverridden) {
        return placement.maskImageName;
      }
    }
    for (final subject in imageSubjects) {
      if (subject.id == subjectId) return subject.maskImageName;
    }
    throw StateError('No image subject "$subjectId" in this editor project');
  }

  /// Hold interpolation: nearest previous explicit list, else empty.
  List<DrawStroke> drawStrokesOnFrame(int frameIndex) {
    if (frameIndex < 0 || frameIndex >= frames.length) {
      throw RangeError.index(frameIndex, frames, 'frameIndex');
    }
    for (var i = frameIndex; i >= 0; i--) {
      final strokes = frames[i].drawStrokes;
      if (strokes != null) return List<DrawStroke>.unmodifiable(strokes);
    }
    return const [];
  }

  /// Hold interpolation: nearest previous explicit list, else empty.
  List<TextLayer> textLayersOnFrame(int frameIndex) {
    if (frameIndex < 0 || frameIndex >= frames.length) {
      throw RangeError.index(frameIndex, frames, 'frameIndex');
    }
    for (var i = frameIndex; i >= 0; i--) {
      final layers = frames[i].textLayers;
      if (layers != null) return List<TextLayer>.unmodifiable(layers);
    }
    return const [];
  }

  /// Visible extras on [frameIndex], each with the held transform and mask.
  List<ImageSubject> subjectsForFrame(int frameIndex) {
    if (frameIndex < 0 || frameIndex >= frames.length) {
      throw RangeError.index(frameIndex, frames, 'frameIndex');
    }
    final result = <ImageSubject>[];
    for (final subject in imageSubjects) {
      if (!isExtraVisibleOnFrame(subject.id, frameIndex)) continue;
      result.add(
        subject.copyWith(
          transform: extraTransformOnFrame(subject.id, frameIndex),
          maskImageName: () => extraMaskImageNameOnFrame(subject.id, frameIndex),
        ),
      );
    }
    return result;
  }

  /// Slice used for WebP encode. Persisted [encode] stays the full document.
  /// Default forward @ 1.0 is identity when untrimmed (`identical`).
  AnimatedEditorProject slicedForExport() {
    final trimmed = isTrimmed
        ? trimmedToRange(
            startMs: trimStartMs,
            endMs: effectiveTrimEndMs,
          )
        : this;
    if (isDefaultPlayback(playbackMode, playbackSpeed)) {
      return trimmed;
    }
    return trimmed.applyPlaybackTransform();
  }

  AnimatedEditorProject copyWith({
    List<int>? durationsMs,
    List<FrameEditState>? frames,
    OutlineSettings? outline,
    List<ImageSubject>? imageSubjects,
    LayerTransform? subjectTransform,
    CropRect? Function()? cropRect,
    int? trimStartMs,
    int? Function()? trimEndMs,
    PlaybackMode? playbackMode,
    double? playbackSpeed,
  }) {
    return AnimatedEditorProject(
      schemaVersion: schemaVersion,
      durationsMs: durationsMs ?? this.durationsMs,
      frames: frames ?? this.frames,
      outline: outline ?? this.outline,
      imageSubjects: imageSubjects ?? this.imageSubjects,
      subjectTransform: subjectTransform ?? this.subjectTransform,
      cropRect: cropRect != null ? cropRect() : this.cropRect,
      trimStartMs: trimStartMs ?? this.trimStartMs,
      trimEndMs: trimEndMs != null ? trimEndMs() : this.trimEndMs,
      playbackMode: playbackMode ?? this.playbackMode,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
    );
  }

  /// Synthetic static project for [EditorExportService.renderRgba] on
  /// [frameIndex]. Primary [cropRect] / [subjectTransform] pass through so
  /// export matches the editor; extras come from [subjectsForFrame].
  EditorProject toEditorProject(int frameIndex) {
    if (frameIndex < 0 || frameIndex >= frames.length) {
      throw RangeError.index(frameIndex, frames, 'frameIndex');
    }
    final frame = frames[frameIndex];
    return EditorProject(
      sourceImageName: frame.sourceImageName,
      maskImageName: frame.maskImageName,
      cropRect: cropRect,
      subjectTransform: subjectTransform,
      outline: outline,
      adjust: frame.adjust,
      drawStrokes: drawStrokesOnFrame(frameIndex),
      textLayers: textLayersOnFrame(frameIndex),
      imageSubjects: subjectsForFrame(frameIndex),
    );
  }

  Map<String, Object?> toJson() => {
    'kind': animatedEditorKind,
    'schema_version': schemaVersion,
    'durations_ms': durationsMs,
    'frames': frames.map((f) => f.toJson()).toList(),
    'outline': outline.toJson(),
    'image_subjects': imageSubjects.map((s) => s.toJson()).toList(),
    'subject_transform': subjectTransform.toJson(),
    'crop_rect': cropRect?.toJson(),
    'trim_start_ms': trimStartMs,
    'trim_end_ms': trimEndMs,
    'playback_mode': playbackMode.toJson(),
    'playback_speed': playbackSpeed,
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

    var trimStartMs = 0;
    final rawTrimStart = json['trim_start_ms'];
    if (rawTrimStart != null) {
      if (rawTrimStart is! num) {
        throw const FormatException('invalid value for key: trim_start_ms');
      }
      trimStartMs = rawTrimStart.toInt();
    }

    int? trimEndMs;
    final rawTrimEnd = json['trim_end_ms'];
    if (rawTrimEnd != null) {
      if (rawTrimEnd is! num) {
        throw const FormatException('invalid value for key: trim_end_ms');
      }
      trimEndMs = rawTrimEnd.toInt();
    }

    LayerTransform subjectTransform = const LayerTransform();
    if (json.containsKey('subject_transform') &&
        json['subject_transform'] != null) {
      final raw = json['subject_transform'];
      if (raw is! Map) {
        throw const FormatException('invalid value for key: subject_transform');
      }
      subjectTransform = LayerTransform.fromJson(
        Map<String, Object?>.from(raw),
      );
    }

    CropRect? cropRect;
    if (json.containsKey('crop_rect') && json['crop_rect'] != null) {
      final raw = json['crop_rect'];
      if (raw is! Map) {
        throw const FormatException('invalid value for key: crop_rect');
      }
      cropRect = CropRect.fromJson(Map<String, Object?>.from(raw));
    }

    final playbackMode = PlaybackMode.fromJson(json['playback_mode']);
    var playbackSpeed = 1.0;
    final rawSpeed = json['playback_speed'];
    if (rawSpeed != null) {
      if (rawSpeed is! num) {
        throw const FormatException('invalid value for key: playback_speed');
      }
      playbackSpeed = normalizePlaybackSpeed(rawSpeed.toDouble());
    }

    return AnimatedEditorProject(
      schemaVersion: schemaVersion,
      durationsMs: durationsMs,
      frames: frames,
      outline: outline,
      imageSubjects: imageSubjects,
      subjectTransform: subjectTransform,
      cropRect: cropRect,
      trimStartMs: trimStartMs,
      trimEndMs: trimEndMs,
      playbackMode: playbackMode,
      playbackSpeed: playbackSpeed,
    );
  }
}

int _clampToTimeline(int ms, int totalMs) {
  if (ms < 0) return 0;
  if (ms > totalMs) return totalMs;
  return ms;
}
