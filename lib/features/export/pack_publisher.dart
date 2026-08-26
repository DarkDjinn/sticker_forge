/// FROZEN INTERFACE — publishes pack snapshots for the Android
/// StickerContentProvider (see lib/features/whatsapp/publish_contract.dart
/// for the on-disk format). Implemented in M4 T3.
library;

import 'dart:async';
import 'dart:io';

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';

/// Rewrites the published snapshot (packs.json + copied WebP files) whenever
/// pack content changes, so the ContentProvider always serves current data
/// without touching the database.
class PackPublisher {
  PackPublisher({
    required this._dao,
    required this._storage,
    required this._publishRootProvider,
    this._onPublished,
  });

  // ignore: unused_field
  final PackDao _dao;
  // ignore: unused_field
  final FileStorageService _storage;

  /// Returns the parent directory that will contain
  /// [publishedPacksDirName]. In production: the app documents directory.
  // ignore: unused_field
  final Future<Directory> Function() _publishRootProvider;

  /// Called after any publish that changed bytes on disk — production wiring
  /// passes WhatsAppService.notifyContentChanged.
  // ignore: unused_field
  final Future<void> Function()? _onPublished;

  /// Publishes every pack and removes snapshots of packs that no longer
  /// exist. Skips packs whose snapshot already matches (same
  /// imageDataVersion AND identical metadata in packs.json). Packs with zero
  /// stickers or an empty trayImagePath are excluded from packs.json (not
  /// installable; WhatsApp must never see them) but their directories are
  /// left untouched until deletion. Never throws for individual unreadable
  /// sticker files — the affected pack is excluded from the manifest for
  /// this publish. Calls onPublished once when anything changed.
  Future<void> publishAll() {
    throw UnimplementedError('T3');
  }

  /// Starts watching [PackDao.watchAllPacks] and republishing on change
  /// (each emission triggers publishAll; publishAll's own diffing makes
  /// this cheap). Returns the subscription; caller owns cancellation.
  StreamSubscription<List<StickerPack>> startWatching() {
    throw UnimplementedError('T3');
  }
}
