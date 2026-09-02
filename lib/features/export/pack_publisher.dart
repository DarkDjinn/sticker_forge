/// FROZEN INTERFACE — publishes pack snapshots for the Android
/// StickerContentProvider (see lib/features/whatsapp/publish_contract.dart
/// for the on-disk format). Implemented in M4 T3.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../data/file_storage_service.dart';
import '../../data/pack_dao.dart';
import '../../domain/models.dart';
import '../whatsapp/publish_contract.dart';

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

  final PackDao _dao;
  final FileStorageService _storage;

  /// Returns the parent directory that will contain
  /// [publishedPacksDirName]. In production: the app documents directory.
  final Future<Directory> Function() _publishRootProvider;

  /// Called after any publish that changed bytes on disk — production wiring
  /// passes WhatsAppService.notifyContentChanged.
  final Future<void> Function()? _onPublished;

  /// Chains successive [publishAll] calls so they never interleave. Always
  /// resolves (errors are swallowed here) so a failed publish doesn't block
  /// the next one from running; callers still observe their own failures
  /// through the future [publishAll] returns to them.
  Future<void> _queue = Future<void>.value();

  /// Publishes every pack and removes snapshots of packs that no longer
  /// exist. Skips packs whose snapshot already matches (same
  /// imageDataVersion AND identical metadata in packs.json). Packs with zero
  /// stickers or an empty trayImagePath are excluded from packs.json (not
  /// installable; WhatsApp must never see them) but their directories are
  /// left untouched until deletion. Never throws for individual unreadable
  /// sticker files — the affected pack is excluded from the manifest for
  /// this publish. Calls onPublished once when anything changed.
  Future<void> publishAll() {
    final scheduled = _queue.then((_) => _publishOnce());
    _queue = scheduled.then((_) {}, onError: (_) {});
    return scheduled;
  }

  /// Starts watching [PackDao.watchAllPacks] and republishing on change
  /// (each emission triggers publishAll; publishAll's own diffing makes
  /// this cheap). Returns the subscription; caller owns cancellation.
  StreamSubscription<List<StickerPack>> startWatching() {
    return _dao.watchAllPacks().listen((_) {
      unawaited(
        publishAll().catchError((Object error, StackTrace stackTrace) {
          debugPrint('PackPublisher: publish failed: $error\n$stackTrace');
        }),
      );
    });
  }

  Future<void> _publishOnce() async {
    final packs = await _dao.watchAllPacks().first;
    final root = await _publishRootProvider();
    final publishDir = Directory(p.join(root.path, publishedPacksDirName));
    await publishDir.create(recursive: true);
    final manifestFile = File(
      p.join(publishDir.path, publishedManifestFileName),
    );

    final oldEntries = await _readOldManifestEntries(manifestFile);
    final eligiblePacks = packs
        .where((pack) => pack.stickers.isNotEmpty && pack.trayImagePath.isNotEmpty)
        .toList();
    final eligibleIdentifiers = eligiblePacks.map((pack) => pack.identifier).toSet();

    var diskChanged = await _deleteStaleDirectories(
      publishDir,
      eligibleIdentifiers,
    );

    final newEntries = <String, dynamic>{};
    final publishedOrder = <String>[];

    for (final pack in eligiblePacks) {
      final proposedEntry = _buildEntry(pack);
      final previousEntry = oldEntries[pack.identifier];
      if (previousEntry != null && _deepEquals(previousEntry, proposedEntry)) {
        newEntries[pack.identifier] = proposedEntry;
        publishedOrder.add(pack.identifier);
        continue;
      }

      final bytesByFileName = await _readPackBytes(pack);
      if (bytesByFileName == null) {
        // Unreadable file: excluded from this publish's manifest, directory
        // (if any, from a previous successful publish) left untouched.
        continue;
      }

      final packDir = Directory(p.join(publishDir.path, pack.identifier));
      await _writePackFiles(packDir, bytesByFileName);
      diskChanged = true;
      newEntries[pack.identifier] = proposedEntry;
      publishedOrder.add(pack.identifier);
    }

    final manifestChanged = !_deepEquals(oldEntries, newEntries);
    if (!diskChanged && !manifestChanged) {
      return;
    }

    final manifestJson = <String, dynamic>{
      PublishKeys.packs: [
        for (final identifier in publishedOrder) newEntries[identifier],
      ],
    };
    await _writeManifestAtomically(manifestFile, manifestJson);

    if (_onPublished != null) {
      await _onPublished();
    }
  }

  /// Reads the tray and every sticker's bytes for [pack], keyed by the file
  /// name they'll be written under. Returns null (reading nothing partially)
  /// if any single read fails.
  Future<Map<String, Uint8List>?> _readPackBytes(StickerPack pack) async {
    try {
      final bytesByFileName = <String, Uint8List>{
        publishedTrayFileName: await _storage.readBytes(pack.trayImagePath),
      };
      for (final sticker in pack.stickers) {
        bytesByFileName['${sticker.id}.webp'] = await _storage.readBytes(
          sticker.filePath,
        );
      }
      return bytesByFileName;
    } catch (_) {
      return null;
    }
  }

  /// Recreates [packDir] with exactly [bytesByFileName]'s contents, deleting
  /// any stale file left over from a previous publish (e.g. a removed
  /// sticker).
  Future<void> _writePackFiles(
    Directory packDir,
    Map<String, Uint8List> bytesByFileName,
  ) async {
    await packDir.create(recursive: true);

    for (final entity in packDir.listSync()) {
      if (entity is File && !bytesByFileName.containsKey(p.basename(entity.path))) {
        await entity.delete();
      }
    }

    for (final entry in bytesByFileName.entries) {
      await File(
        p.join(packDir.path, entry.key),
      ).writeAsBytes(entry.value, flush: true);
    }
  }

  /// Deletes every immediate subdirectory of [publishDir] whose name isn't in
  /// [keepIdentifiers] — packs removed from the database or that became
  /// ineligible. Returns whether anything was deleted.
  Future<bool> _deleteStaleDirectories(
    Directory publishDir,
    Set<String> keepIdentifiers,
  ) async {
    var changed = false;
    for (final entity in publishDir.listSync()) {
      if (entity is! Directory) continue;
      if (!keepIdentifiers.contains(p.basename(entity.path))) {
        await entity.delete(recursive: true);
        changed = true;
      }
    }
    return changed;
  }

  /// Writes [manifestJson] to [manifestFile] via a temp file + rename so the
  /// ContentProvider never observes a partially-written manifest.
  Future<void> _writeManifestAtomically(
    File manifestFile,
    Map<String, dynamic> manifestJson,
  ) async {
    final tmpFile = File('${manifestFile.path}.tmp');
    await tmpFile.writeAsString(jsonEncode(manifestJson), flush: true);
    await tmpFile.rename(manifestFile.path);
  }

  /// Parses an existing packs.json into identifier -> raw entry. An
  /// unreadable or corrupt manifest is treated as empty, which republishes
  /// everything.
  Future<Map<String, dynamic>> _readOldManifestEntries(
    File manifestFile,
  ) async {
    try {
      final decoded = jsonDecode(await manifestFile.readAsString());
      if (decoded is! Map || decoded[PublishKeys.packs] is! List) {
        return <String, dynamic>{};
      }
      final entries = <String, dynamic>{};
      for (final entry in decoded[PublishKeys.packs] as List) {
        if (entry is Map && entry[PublishKeys.identifier] is String) {
          entries[entry[PublishKeys.identifier] as String] = entry;
        }
      }
      return entries;
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  /// Builds the provider-cursor-shaped manifest entry for [pack] per
  /// [PublishKeys]. Unset optional fields are empty strings.
  Map<String, dynamic> _buildEntry(StickerPack pack) {
    return {
      PublishKeys.identifier: pack.identifier,
      PublishKeys.name: pack.name,
      PublishKeys.publisher: pack.publisher,
      PublishKeys.trayImageFile: publishedTrayFileName,
      PublishKeys.imageDataVersion: pack.imageDataVersion,
      PublishKeys.avoidCache: false,
      PublishKeys.animatedStickerPack: pack.isAnimated,
      PublishKeys.publisherEmail: pack.publisherEmail ?? '',
      PublishKeys.publisherWebsite: pack.publisherWebsite ?? '',
      PublishKeys.privacyPolicyWebsite: pack.privacyPolicyWebsite ?? '',
      PublishKeys.licenseAgreementWebsite: pack.licenseAgreementWebsite ?? '',
      PublishKeys.androidPlayStoreLink: pack.playStoreLink ?? '',
      PublishKeys.iosAppDownloadLink: pack.iosAppStoreLink ?? '',
      PublishKeys.stickers: [
        for (final sticker in pack.stickers)
          {
            PublishKeys.imageFile: '${sticker.id}.webp',
            PublishKeys.emojis: sticker.emojis,
            PublishKeys.accessibilityText: sticker.accessibilityText ?? '',
          },
      ],
    };
  }

  /// Structural equality across JSON-decoded values (Map/List/primitives),
  /// independent of whether a value came from `jsonDecode` or was built by
  /// [_buildEntry] — no `package:collection` dependency needed for this.
  bool _deepEquals(dynamic a, dynamic b) {
    if (identical(a, b)) return true;
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final key in a.keys) {
        if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) return false;
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_deepEquals(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }
}
