/// Cache-busting display of sticker and tray files.
///
/// Why this exists: [FileStorageService] overwrites sticker and tray files in
/// place at a stable path (`<pack>/<stickerId>.webp`, `<pack>/tray.<ext>`),
/// and Flutter's [ImageCache] keys a [FileImage] by path alone. Rendering
/// such a file with `Image.file` therefore keeps showing the *previous*
/// decode after an edit until the process restarts. Every place that shows a
/// stored sticker or tray must go through [StoredImage] instead, passing a
/// [version] that changes whenever the bytes at [path] change:
///
/// - stickers: `sticker.updatedAt` (stamped by PackDao on every write)
/// - tray icons: `pack.imageDataVersion` (bumped on every tray change)
library;

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// An [ImageProvider] for a file whose bytes may change under a stable path.
///
/// Two providers are equal — and share one [ImageCache] entry — only when
/// [path], [version] and [scale] are all equal, so bumping [version] forces
/// a fresh decode without touching the global cache. Loads the file with
/// [ui.ImmutableBuffer.fromFilePath] and hands it to the framework decoder,
/// so animated WebP keeps animating exactly as with [FileImage].
@immutable
class VersionedFileImage extends ImageProvider<VersionedFileImage> {
  const VersionedFileImage(
    this.path, {
    required this.version,
    this.scale = 1.0,
  });

  /// Absolute path of the file on disk.
  final String path;

  /// Any value that changes when the bytes at [path] change. Null is a valid
  /// version (rows created before schema v4) and is treated as a constant.
  final Object? version;

  /// Device pixel ratio the image was encoded for; 1.0 for stickers.
  final double scale;

  @override
  Future<VersionedFileImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<VersionedFileImage>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    VersionedFileImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadCodec(key, decode),
      scale: key.scale,
      debugLabel: key.path,
      informationCollector: () => <DiagnosticsNode>[
        ErrorDescription('Path: ${key.path}'),
        ErrorDescription('Version: ${key.version}'),
      ],
    );
  }

  Future<ui.Codec> _loadCodec(
    VersionedFileImage key,
    ImageDecoderCallback decode,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(key.path);
    if (buffer.length == 0) {
      buffer.dispose();
      // Evict so a later write at the same path + version is retried
      // instead of pinning an empty-file error in the cache.
      PaintingBinding.instance.imageCache.evict(key);
      throw StateError('${key.path} is empty and cannot be loaded as an image.');
    }
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) {
    if (other.runtimeType != runtimeType) return false;
    return other is VersionedFileImage &&
        other.path == path &&
        other.version == version &&
        other.scale == scale;
  }

  @override
  int get hashCode => Object.hash(path, version, scale);

  @override
  String toString() =>
      'VersionedFileImage("$path", version: $version, scale: $scale)';
}

/// Drop-in replacement for `Image.file(File(path), ...)` for stored sticker
/// and tray files. Thin wrapper over [Image] with a [VersionedFileImage]
/// provider; exposes only the [Image] parameters the app actually uses.
///
/// Uses `gaplessPlayback: true` so a version bump swaps the old frame for the
/// new one without flashing the empty checkerboard in between.
class StoredImage extends StatelessWidget {
  const StoredImage({
    super.key,
    required this.path,
    required this.version,
    this.fit,
    this.errorBuilder,
    this.excludeFromSemantics = false,
    this.semanticLabel,
  });

  /// Absolute path of the file on disk.
  final String path;

  /// See [VersionedFileImage.version].
  final Object? version;

  final BoxFit? fit;

  final ImageErrorWidgetBuilder? errorBuilder;

  final bool excludeFromSemantics;

  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Image(
      image: VersionedFileImage(path, version: version),
      fit: fit,
      gaplessPlayback: true,
      errorBuilder: errorBuilder,
      excludeFromSemantics: excludeFromSemantics,
      semanticLabel: semanticLabel,
    );
  }
}
