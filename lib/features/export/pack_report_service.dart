/// Produces a ValidationReport for a pack by reading its files from disk,
/// inspecting them (AssetInspector), and running PackValidator.
library;

// Constructor exposes public named params mapped onto private fields.
// ignore_for_file: prefer_initializing_formals

import '../../data/file_storage_service.dart';
import '../../domain/asset_inspector.dart';
import '../../domain/models.dart';
import '../../domain/pack_validator.dart';

class PackReportService {
  final FileStorageService _storage;
  final AssetInspector _inspector;
  final PackValidator _validator;

  PackReportService({
    required FileStorageService storage,
    AssetInspector inspector = const AssetInspector(),
    PackValidator validator = const PackValidator(),
  })  : _storage = storage,
        _inspector = inspector,
        _validator = validator;

  /// Reads the tray and every sticker file, inspects each, and validates.
  ///
  /// A file that is missing, unreadable, or unparseable yields a null
  /// StickerAssetInfo (missing tray) / a missing map entry (sticker), so the
  /// validator reports it as trayMissing / stickerFileMissing rather than this
  /// method throwing. This method itself never throws on bad files.
  Future<ValidationReport> audit(StickerPack pack) async {
    final trayInfo = await _inspectFile(pack.trayImagePath);
    final stickerInfoById = <String, StickerAssetInfo>{};
    for (final sticker in pack.stickers) {
      final info = await _inspectFile(sticker.filePath);
      if (info != null) {
        stickerInfoById[sticker.id] = info;
      }
    }
    return _validator.validatePack(
      pack,
      trayInfo: trayInfo,
      stickerInfoById: stickerInfoById,
      links: PackLinks.fromPack(pack),
    );
  }

  /// Returns null for an empty path, an unreadable file, or bytes the
  /// inspector cannot parse — the validator turns each of those into the
  /// matching "file missing" issue.
  Future<StickerAssetInfo?> _inspectFile(String filePath) async {
    if (filePath.isEmpty) return null;
    try {
      final bytes = await _storage.readBytes(filePath);
      return _inspector.inspect(bytes);
    } catch (_) {
      return null;
    }
  }
}
