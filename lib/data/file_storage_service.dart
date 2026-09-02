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

  /// Reads [fromPath] and writes the bytes via [saveStickerBytes].
  Future<String> copyStickerFile({
    required String fromPath,
    required String toPackIdentifier,
    required String toStickerId,
  }) async {
    final bytes = await readBytes(fromPath);
    return saveStickerBytes(toPackIdentifier, toStickerId, bytes);
  }

  /// Copies `packs/<from>/editor/<fromStickerId>/` onto the dest sticker.
  /// No-op if the source directory does not exist.
  Future<void> copyEditorAssets({
    required String fromPackIdentifier,
    required String fromStickerId,
    required String toPackIdentifier,
    required String toStickerId,
  }) async {
    _requireSafePathSegment(fromPackIdentifier, 'fromPackIdentifier');
    _requireSafePathSegment(fromStickerId, 'fromStickerId');
    _requireSafePathSegment(toPackIdentifier, 'toPackIdentifier');
    _requireSafePathSegment(toStickerId, 'toStickerId');
    final root = await _rootProvider();
    final fromDir = Directory(
      p.join(root.path, 'packs', fromPackIdentifier, 'editor', fromStickerId),
    );
    if (!await fromDir.exists()) return;
    final toDir = Directory(
      p.join(root.path, 'packs', toPackIdentifier, 'editor', toStickerId),
    );
    await _copyDirectoryContents(fromDir, toDir);
  }

  /// Reads [fromPath] and writes `tray.<ext>` on the dest pack. Extension
  /// is taken from [fromPath] (`png` / `webp`); missing extension → `webp`.
  Future<String> copyTrayFile({
    required String fromPath,
    required String toPackIdentifier,
  }) async {
    final bytes = await readBytes(fromPath);
    return saveTrayBytes(
      toPackIdentifier,
      bytes,
      extension: _trayExtensionFromPath(fromPath),
    );
  }

  Future<void> _copyDirectoryContents(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final entity in from.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is File) {
        await entity.copy(p.join(to.path, name));
      } else if (entity is Directory) {
        await _copyDirectoryContents(entity, Directory(p.join(to.path, name)));
      }
    }
  }

  static String _trayExtensionFromPath(String fromPath) {
    final ext = p.extension(fromPath);
    if (ext.isEmpty || ext == '.') return 'webp';
    return ext.startsWith('.') ? ext.substring(1) : ext;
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
