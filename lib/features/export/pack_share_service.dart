import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';

/// Zips one pack's sticker files and offers the system share sheet.
class PackShareService {
  PackShareService({
    required this.dao,
    required this.storage,
    Future<void> Function(String zipPath)? shareOverride,
  }) : _share = shareOverride ?? _shareViaSystem;

  final PackDao dao;
  final FileStorageService storage;
  final Future<void> Function(String zipPath) _share;

  /// Writes a zip of the pack's tray + sticker webps and shares it.
  /// Throws [StateError] if the pack is missing.
  Future<void> sharePack(String identifier) async {
    final pack = await dao.getPack(identifier);
    if (pack == null) {
      throw StateError('No StickerPack with identifier "$identifier"');
    }

    final archive = Archive();

    if (pack.trayImagePath.isNotEmpty) {
      final trayBytes = await storage.readBytes(pack.trayImagePath);
      archive.addFile(
        ArchiveFile(
          _trayEntryName(pack.trayImagePath),
          trayBytes.length,
          trayBytes,
        ),
      );
    }

    for (final sticker in pack.stickers) {
      final bytes = await storage.readBytes(sticker.filePath);
      archive.addFile(ArchiveFile('${sticker.id}.webp', bytes.length, bytes));
    }

    final zipBytes = ZipEncoder().encode(archive);
    final shareDir = await Directory.systemTemp.createTemp(
      'sticker_forge_share_',
    );
    try {
      final zipPath = p.join(shareDir.path, '$identifier.zip');
      await File(zipPath).writeAsBytes(zipBytes, flush: true);
      await _share(zipPath);
    } finally {
      try {
        if (shareDir.existsSync()) {
          shareDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    }
  }

  static String _trayEntryName(String trayPath) {
    final ext = p.extension(trayPath).toLowerCase();
    if (ext == '.png') return 'tray.png';
    return 'tray.webp';
  }

  static Future<void> _shareViaSystem(String zipPath) async {
    await SharePlus.instance.share(ShareParams(files: [XFile(zipPath)]));
  }
}
