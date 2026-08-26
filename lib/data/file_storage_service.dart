/// Owns the on-disk layout for sticker and tray image bytes.
///
/// Layout: `<root>/packs/<packIdentifier>/<stickerId>.webp` and
/// `<root>/packs/<packIdentifier>/tray.<ext>`. The database only stores the
/// paths this service returns.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

class FileStorageService {
  /// [rootProvider] returns the base directory; production callers pass
  /// `getApplicationDocumentsDirectory` from `package:path_provider`.
  /// Injected so tests can point at a temp directory instead.
  FileStorageService({required Future<Directory> Function() rootProvider})
    // ignore: prefer_initializing_formals
    : _rootProvider = rootProvider;

  final Future<Directory> Function() _rootProvider;

  Future<String> saveStickerBytes(
    String packIdentifier,
    String stickerId,
    Uint8List bytes,
  ) async {
    _requireSafePathSegment(packIdentifier, 'packIdentifier');
    _requireSafePathSegment(stickerId, 'stickerId');
    final packDir = await _packDirectory(packIdentifier);
    final file = File(p.join(packDir.path, '$stickerId.webp'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<String> saveTrayBytes(
    String packIdentifier,
    Uint8List bytes, {
    String extension = 'webp',
  }) async {
    _requireSafePathSegment(packIdentifier, 'packIdentifier');
    final packDir = await _packDirectory(packIdentifier);
    final file = File(p.join(packDir.path, 'tray.$extension'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Editor working assets (source image, cutout mask) for one sticker.
  /// Layout: `<root>/packs/<packIdentifier>/editor/<stickerId>/<fileName>`.
  Future<String> saveEditorAssetBytes(
    String packIdentifier,
    String stickerId,
    String fileName,
    Uint8List bytes,
  ) async {
    _requireSafePathSegment(packIdentifier, 'packIdentifier');
    _requireSafePathSegment(stickerId, 'stickerId');
    _requireSafePathSegment(fileName, 'fileName');
    final root = await _rootProvider();
    final dir = Directory(
      p.join(root.path, 'packs', packIdentifier, 'editor', stickerId),
    );
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Absolute path of an editor asset (whether or not it exists yet); same
  /// layout as [saveEditorAssetBytes]. Resolves the root, no other I/O.
  Future<String> editorAssetPath(
    String packIdentifier,
    String stickerId,
    String fileName,
  ) async {
    _requireSafePathSegment(packIdentifier, 'packIdentifier');
    _requireSafePathSegment(stickerId, 'stickerId');
    _requireSafePathSegment(fileName, 'fileName');
    final root = await _rootProvider();
    return p.join(
      root.path,
      'packs',
      packIdentifier,
      'editor',
      stickerId,
      fileName,
    );
  }

  /// Removes all editor working assets for one sticker (call on sticker
  /// delete; harmless when none exist).
  Future<void> deleteEditorAssets(
    String packIdentifier,
    String stickerId,
  ) async {
    _requireSafePathSegment(packIdentifier, 'packIdentifier');
    _requireSafePathSegment(stickerId, 'stickerId');
    final root = await _rootProvider();
    final dir = Directory(
      p.join(root.path, 'packs', packIdentifier, 'editor', stickerId),
    );
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  Future<Uint8List> readBytes(String filePath) {
    return File(filePath).readAsBytes();
  }

  Future<void> deleteFile(String filePath) async {
    final file = File(filePath);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> deletePackDirectory(String packIdentifier) async {
    _requireSafePathSegment(packIdentifier, 'packIdentifier');
    final root = await _rootProvider();
    final dir = Directory(p.join(root.path, 'packs', packIdentifier));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  Future<Directory> _packDirectory(String packIdentifier) async {
    final root = await _rootProvider();
    final dir = Directory(p.join(root.path, 'packs', packIdentifier));
    await dir.create(recursive: true);
    return dir;
  }

  /// These identifiers become ContentProvider path segments later (Milestone
  /// 4), so a separator or traversal sequence must never reach [Directory]
  /// or [File] APIs.
  void _requireSafePathSegment(String value, String paramName) {
    if (value.isEmpty ||
        value.contains('/') ||
        value.contains('\\') ||
        value.contains('..')) {
      throw ArgumentError.value(
        value,
        paramName,
        'must be a single path segment without separators or ".."',
      );
    }
  }
}
