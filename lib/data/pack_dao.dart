/// Data-access layer bridging domain models and the Drift database.
///
/// This is the single place that maintains the `imageDataVersion` invariant:
/// every method that changes sticker pack content bumps the version and
/// touches `updatedAt`, atomically, in one transaction. Metadata-only edits
/// (name, publisher) do not bump the version; a tray image change does,
/// because WhatsApp treats it as content.
library;

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'database.dart';
import 'file_storage_service.dart';
import '../domain/models.dart';
import '../domain/sticker_specs.dart';

class PackDao {
  PackDao(this._db, {FileStorageService? storage})
    // ignore: prefer_initializing_formals
    : _storage = storage;

  final AppDatabase _db;
  final FileStorageService? _storage;

  /// Emits whenever any pack-level or sticker-level mutation happens.
  ///
  /// Implementation note: every content mutation (sticker add/edit/delete/
  /// reorder, tray change) also updates the owning pack row in the same
  /// transaction, so watching [StickerPacks] alone is sufficient to observe
  /// every change without a separate join-stream over [Stickers].
  Stream<List<StickerPack>> watchAllPacks() {
    return _db.select(_db.stickerPacks).watch().asyncMap((packRows) async {
      final packs = await Future.wait(packRows.map((row) => _hydratePack(row)));
      return packs;
    });
  }

  Future<StickerPack?> getPack(String identifier) async {
    final row = await _getPackRow(identifier);
    if (row == null) return null;
    return _hydratePack(row);
  }

  /// Inserts [pack] and all of its stickers. Does not itself bump the
  /// version; the caller provides the initial `imageDataVersion`.
  Future<void> createPack(StickerPack pack) async {
    await _db.transaction(() async {
      await _db
          .into(_db.stickerPacks)
          .insert(
            StickerPacksCompanion.insert(
              identifier: pack.identifier,
              name: pack.name,
              publisher: pack.publisher,
              trayImagePath: pack.trayImagePath,
              isAnimated: pack.isAnimated,
              imageDataVersion: Value(pack.imageDataVersion),
              createdAt: pack.createdAt,
              updatedAt: pack.updatedAt,
              publisherEmail: Value(_emptyToNull(pack.publisherEmail)),
              publisherWebsite: Value(_emptyToNull(pack.publisherWebsite)),
              privacyPolicyWebsite: Value(
                _emptyToNull(pack.privacyPolicyWebsite),
              ),
              licenseAgreementWebsite: Value(
                _emptyToNull(pack.licenseAgreementWebsite),
              ),
              playStoreLink: Value(_emptyToNull(pack.playStoreLink)),
              iosAppStoreLink: Value(_emptyToNull(pack.iosAppStoreLink)),
            ),
          );

      for (final sticker in pack.stickers) {
        await _db
            .into(_db.stickers)
            .insert(_stickerCompanion(pack.identifier, sticker));
      }
    });
  }

  /// Metadata-only update: does NOT bump `imageDataVersion`, unless
  /// [trayImagePath] is provided, since a tray image swap is content that
  /// WhatsApp must refresh.
  Future<void> updatePackMetadata(
    String identifier, {
    String? name,
    String? publisher,
    String? trayImagePath,
    String? publisherEmail,
    String? publisherWebsite,
    String? privacyPolicyWebsite,
    String? licenseAgreementWebsite,
    String? playStoreLink,
    String? iosAppStoreLink,
  }) async {
    await _db.transaction(() async {
      final current = await _getPackRow(identifier);
      if (current == null) {
        throw StateError('No StickerPack with identifier "$identifier"');
      }

      final bumpsVersion = trayImagePath != null;
      await (_db.update(
        _db.stickerPacks,
      )..where((p) => p.identifier.equals(identifier))).write(
        StickerPacksCompanion(
          name: name != null ? Value(name) : const Value.absent(),
          publisher: publisher != null
              ? Value(publisher)
              : const Value.absent(),
          trayImagePath: trayImagePath != null
              ? Value(trayImagePath)
              : const Value.absent(),
          publisherEmail: publisherEmail != null
              ? Value(_emptyToNull(publisherEmail))
              : const Value.absent(),
          publisherWebsite: publisherWebsite != null
              ? Value(_emptyToNull(publisherWebsite))
              : const Value.absent(),
          privacyPolicyWebsite: privacyPolicyWebsite != null
              ? Value(_emptyToNull(privacyPolicyWebsite))
              : const Value.absent(),
          licenseAgreementWebsite: licenseAgreementWebsite != null
              ? Value(_emptyToNull(licenseAgreementWebsite))
              : const Value.absent(),
          playStoreLink: playStoreLink != null
              ? Value(_emptyToNull(playStoreLink))
              : const Value.absent(),
          iosAppStoreLink: iosAppStoreLink != null
              ? Value(_emptyToNull(iosAppStoreLink))
              : const Value.absent(),
          imageDataVersion: bumpsVersion
              ? Value(current.imageDataVersion + 1)
              : const Value.absent(),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
    });
  }

  /// Deletes the pack row; [Stickers] rows cascade via the foreign key.
  Future<void> deletePack(String identifier) async {
    await (_db.delete(
      _db.stickerPacks,
    )..where((p) => p.identifier.equals(identifier))).go();
  }

  /// Inserts or replaces the sticker with [sticker.id], then bumps the
  /// owning pack's version by exactly 1.
  Future<void> upsertSticker(String packIdentifier, Sticker sticker) async {
    await _db.transaction(() async {
      await _requirePackRow(packIdentifier);
      await _db
          .into(_db.stickers)
          .insertOnConflictUpdate(_stickerCompanion(packIdentifier, sticker));
      await _bumpVersionAndTouch(packIdentifier);
    });
  }

  /// Deletes the sticker with [stickerId] from [packIdentifier], then bumps
  /// the owning pack's version by exactly 1.
  Future<void> deleteSticker(String packIdentifier, String stickerId) async {
    await _db.transaction(() async {
      await _requirePackRow(packIdentifier);
      await (_db.delete(_db.stickers)..where(
            (s) =>
                s.id.equals(stickerId) &
                s.packIdentifier.equals(packIdentifier),
          ))
          .go();
      await _bumpVersionAndTouch(packIdentifier);
    });
  }

  /// Rewrites `sortOrder` for every sticker in [packIdentifier] to match the
  /// position of its id in [orderedStickerIds], then bumps the version once.
  /// Does NOT touch `updatedAt` on the reordered stickers: reordering does
  /// not change sticker bytes, so thumbnail caches must not re-decode.
  ///
  /// Throws [ArgumentError] if [orderedStickerIds] is not exactly a
  /// permutation of the pack's current sticker ids (missing id, extra/
  /// unknown id, or a duplicate) — nothing is written in that case.
  Future<void> reorderStickers(
    String packIdentifier,
    List<String> orderedStickerIds,
  ) async {
    await _db.transaction(() async {
      await _requirePackRow(packIdentifier);
      final existingIds =
          await (_db.select(_db.stickers)
                ..where((s) => s.packIdentifier.equals(packIdentifier)))
              .map((row) => row.id)
              .get();
      _requirePermutation(existingIds.toSet(), orderedStickerIds);

      for (var index = 0; index < orderedStickerIds.length; index++) {
        final stickerId = orderedStickerIds[index];
        await (_db.update(_db.stickers)..where(
              (s) =>
                  s.id.equals(stickerId) &
                  s.packIdentifier.equals(packIdentifier),
            ))
            .write(StickersCompanion(sortOrder: Value(index)));
      }
      await _bumpVersionAndTouch(packIdentifier);
    });
  }

  /// Throws [ArgumentError] unless [orderedStickerIds] contains every id in
  /// [existingIds] exactly once (no missing id, no extra/unknown id, no
  /// duplicate).
  void _requirePermutation(
    Set<String> existingIds,
    List<String> orderedStickerIds,
  ) {
    final orderedIdsSet = orderedStickerIds.toSet();
    final noDuplicates = orderedIdsSet.length == orderedStickerIds.length;
    final isPermutation =
        noDuplicates &&
        orderedIdsSet.length == existingIds.length &&
        orderedIdsSet.containsAll(existingIds);
    if (!isPermutation) {
      throw ArgumentError.value(
        orderedStickerIds,
        'orderedStickerIds',
        'must contain every sticker of the pack exactly once',
      );
    }
  }

  /// Copies [identifier] to a new pack. New identifier is Uuid().v4().
  /// Name is `$name (copy)` trimmed to StickerSpecs.maxNameLength.
  /// Stickers get new UUIDs; files and editor dirs are copied.
  /// Source pack is untouched. Returns the new identifier.
  /// Throws StateError if the source pack is missing.
  /// If anything fails after a file was copied, the partially-written
  /// `packs/<newId>/` directory is removed (best-effort) before the
  /// original error is rethrown; the source pack is untouched either way.
  Future<String> duplicatePack(String identifier) async {
    final source = await getPack(identifier);
    if (source == null) {
      throw StateError('No StickerPack with identifier "$identifier"');
    }
    final storage = _requireStorage();
    const uuid = Uuid();
    final newId = uuid.v4();
    final now = DateTime.now().toUtc();

    try {
      final trayPath = source.trayImagePath.isEmpty
          ? source.trayImagePath
          : await storage.copyTrayFile(
              fromPath: source.trayImagePath,
              toPackIdentifier: newId,
            );

      final newStickers = <Sticker>[];
      for (final sticker in source.stickers) {
        final newStickerId = uuid.v4();
        final newPath = await storage.copyStickerFile(
          fromPath: sticker.filePath,
          toPackIdentifier: newId,
          toStickerId: newStickerId,
        );
        await storage.copyEditorAssets(
          fromPackIdentifier: source.identifier,
          fromStickerId: sticker.id,
          toPackIdentifier: newId,
          toStickerId: newStickerId,
        );
        newStickers.add(
          Sticker(
            id: newStickerId,
            filePath: newPath,
            emojis: sticker.emojis,
            accessibilityText: sticker.accessibilityText,
            sortOrder: sticker.sortOrder,
            projectJson: sticker.projectJson,
          ),
        );
      }

      await createPack(
        StickerPack(
          identifier: newId,
          name: _duplicatedPackName(source.name),
          publisher: source.publisher,
          trayImagePath: trayPath,
          isAnimated: source.isAnimated,
          imageDataVersion: 1,
          createdAt: now,
          updatedAt: now,
          stickers: newStickers,
          publisherEmail: source.publisherEmail,
          publisherWebsite: source.publisherWebsite,
          privacyPolicyWebsite: source.privacyPolicyWebsite,
          licenseAgreementWebsite: source.licenseAgreementWebsite,
          playStoreLink: source.playStoreLink,
          iosAppStoreLink: source.iosAppStoreLink,
        ),
      );
      return newId;
    } catch (error) {
      try {
        await storage.deletePackDirectory(newId);
      } catch (_) {
        // Best-effort cleanup; the original error below is what matters.
      }
      rethrow;
    }
  }

  /// Copies one sticker into [toPackId]. New sticker id is Uuid().v4().
  /// Copies webp + editor asset directory. Appends at end sortOrder.
  /// Bumps dest imageDataVersion by 1.
  /// Throws StateError if source pack, dest pack, or sticker is missing.
  /// Throws StateError if dest.isAnimated != source.isAnimated.
  /// Throws StateError if dest already has StickerSpecs.maxStickersPerPack.
  /// If anything fails after the sticker file was copied, the copied file
  /// and editor assets at `toPackId`/`newStickerId` are removed
  /// (best-effort) before the original error is rethrown.
  Future<String> copyStickerToPack({
    required String fromPackId,
    required String stickerId,
    required String toPackId,
  }) async {
    final sourcePack = await getPack(fromPackId);
    if (sourcePack == null) {
      throw StateError('No StickerPack with identifier "$fromPackId"');
    }
    final destPack = await getPack(toPackId);
    if (destPack == null) {
      throw StateError('No StickerPack with identifier "$toPackId"');
    }
    Sticker? sticker;
    for (final candidate in sourcePack.stickers) {
      if (candidate.id == stickerId) {
        sticker = candidate;
        break;
      }
    }
    if (sticker == null) {
      throw StateError('No sticker "$stickerId" in pack "$fromPackId"');
    }
    if (destPack.isAnimated != sourcePack.isAnimated) {
      throw StateError(
        'Cannot copy sticker: dest.isAnimated (${destPack.isAnimated}) '
        '!= source.isAnimated (${sourcePack.isAnimated})',
      );
    }
    if (destPack.stickers.length >= StickerSpecs.maxStickersPerPack) {
      throw StateError(
        'Pack "$toPackId" already has ${StickerSpecs.maxStickersPerPack} stickers',
      );
    }

    final storage = _requireStorage();
    const uuid = Uuid();
    final newStickerId = uuid.v4();
    String? newPath;
    try {
      newPath = await storage.copyStickerFile(
        fromPath: sticker.filePath,
        toPackIdentifier: toPackId,
        toStickerId: newStickerId,
      );
      await storage.copyEditorAssets(
        fromPackIdentifier: fromPackId,
        fromStickerId: stickerId,
        toPackIdentifier: toPackId,
        toStickerId: newStickerId,
      );

      await upsertSticker(
        toPackId,
        Sticker(
          id: newStickerId,
          filePath: newPath,
          emojis: sticker.emojis,
          accessibilityText: sticker.accessibilityText,
          sortOrder: destPack.stickers.length,
          projectJson: sticker.projectJson,
        ),
      );
      return newStickerId;
    } catch (error) {
      if (newPath != null) {
        try {
          await storage.deleteFile(newPath);
        } catch (_) {
          // Best-effort cleanup; the original error below is what matters.
        }
        try {
          await storage.deleteEditorAssets(toPackId, newStickerId);
        } catch (_) {
          // Best-effort cleanup; the original error below is what matters.
        }
      }
      rethrow;
    }
  }

  Future<StickerPackRow?> _getPackRow(String identifier) {
    return (_db.select(
      _db.stickerPacks,
    )..where((p) => p.identifier.equals(identifier))).getSingleOrNull();
  }

  Future<StickerPackRow> _requirePackRow(String identifier) async {
    final row = await _getPackRow(identifier);
    if (row == null) {
      throw StateError('No StickerPack with identifier "$identifier"');
    }
    return row;
  }

  Future<void> _bumpVersionAndTouch(String packIdentifier) async {
    final current = await _requirePackRow(packIdentifier);
    await (_db.update(
      _db.stickerPacks,
    )..where((p) => p.identifier.equals(packIdentifier))).write(
      StickerPacksCompanion(
        imageDataVersion: Value(current.imageDataVersion + 1),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  Future<StickerPack> _hydratePack(StickerPackRow row) async {
    final stickerRows =
        await (_db.select(_db.stickers)
              ..where((s) => s.packIdentifier.equals(row.identifier))
              ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
            .get();

    return StickerPack(
      identifier: row.identifier,
      name: row.name,
      publisher: row.publisher,
      trayImagePath: row.trayImagePath,
      isAnimated: row.isAnimated,
      imageDataVersion: row.imageDataVersion,
      // Drift/SQLite round-trips DateTimeColumn through a unix epoch and
      // decodes it back as local time, dropping the UTC flag even though the
      // instant is preserved. Normalize to UTC so domain-level timestamps
      // are consistent regardless of how they were written.
      createdAt: row.createdAt.toUtc(),
      updatedAt: row.updatedAt.toUtc(),
      stickers: stickerRows.map(_toDomainSticker).toList(),
      publisherEmail: row.publisherEmail,
      publisherWebsite: row.publisherWebsite,
      privacyPolicyWebsite: row.privacyPolicyWebsite,
      licenseAgreementWebsite: row.licenseAgreementWebsite,
      playStoreLink: row.playStoreLink,
      iosAppStoreLink: row.iosAppStoreLink,
    );
  }

  FileStorageService _requireStorage() {
    final storage = _storage;
    if (storage == null) {
      throw StateError(
        'PackDao requires FileStorageService for pack/sticker copy',
      );
    }
    return storage;
  }

  static String _duplicatedPackName(String name) {
    final candidate = '$name (copy)';
    if (candidate.length <= StickerSpecs.maxNameLength) return candidate;
    return candidate.substring(0, StickerSpecs.maxNameLength);
  }

  static String? _emptyToNull(String? value) {
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Sticker _toDomainSticker(StickerRow row) {
    return Sticker(
      id: row.id,
      filePath: row.filePath,
      emojis: (jsonDecode(row.emojis) as List<dynamic>).cast<String>(),
      accessibilityText: row.accessibilityText,
      sortOrder: row.sortOrder,
      projectJson: row.projectJson,
      // Same UTC normalisation as `_hydratePack` (see comment there): Drift
      // round-trips DateTimeColumn through a unix epoch and decodes it back
      // as local time, dropping the UTC flag even though the instant is
      // preserved. Null is passed through for pre-v4 rows.
      updatedAt: row.updatedAt?.toUtc(),
    );
  }

  /// Builds the row to insert/update for [sticker] under [packIdentifier].
  /// Always stamps `updatedAt` with the current UTC instant — the caller's
  /// `sticker.updatedAt` is ignored — so every write (insert or upsert)
  /// carries a fresh cache-busting timestamp. [reorderStickers] deliberately
  /// bypasses this method and writes `sortOrder` alone, since a reorder does
  /// not change sticker bytes.
  StickersCompanion _stickerCompanion(String packIdentifier, Sticker sticker) {
    return StickersCompanion.insert(
      id: sticker.id,
      packIdentifier: packIdentifier,
      filePath: sticker.filePath,
      emojis: jsonEncode(sticker.emojis),
      accessibilityText: Value(sticker.accessibilityText),
      sortOrder: sticker.sortOrder,
      projectJson: Value(sticker.projectJson),
      updatedAt: Value(DateTime.now().toUtc()),
    );
  }
}
