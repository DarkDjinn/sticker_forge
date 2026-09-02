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

import 'database.dart';
import '../domain/models.dart';

class PackDao {
  PackDao(this._db);

  final AppDatabase _db;

  /// Emits whenever any pack-level or sticker-level mutation happens.
  ///
  /// Implementation note: every content mutation (sticker add/edit/delete/
  /// reorder, tray change) also updates the owning pack row in the same
  /// transaction, so watching [StickerPacks] alone is sufficient to observe
  /// every change without a separate join-stream over [Stickers].
  Stream<List<StickerPack>> watchAllPacks() {
    return _db.select(_db.stickerPacks).watch().asyncMap((packRows) async {
      final packs = await Future.wait(
        packRows.map((row) => _hydratePack(row)),
      );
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
          publisher: publisher != null ? Value(publisher) : const Value.absent(),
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
          .insertOnConflictUpdate(
            _stickerCompanion(packIdentifier, sticker),
          );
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
                s.id.equals(stickerId) & s.packIdentifier.equals(packIdentifier),
          ))
          .go();
      await _bumpVersionAndTouch(packIdentifier);
    });
  }

  /// Rewrites `sortOrder` for every sticker in [packIdentifier] to match the
  /// position of its id in [orderedStickerIds], then bumps the version once.
  Future<void> reorderStickers(
    String packIdentifier,
    List<String> orderedStickerIds,
  ) async {
    await _db.transaction(() async {
      await _requirePackRow(packIdentifier);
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
    );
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
    );
  }

  StickersCompanion _stickerCompanion(String packIdentifier, Sticker sticker) {
    return StickersCompanion.insert(
      id: sticker.id,
      packIdentifier: packIdentifier,
      filePath: sticker.filePath,
      emojis: jsonEncode(sticker.emojis),
      accessibilityText: Value(sticker.accessibilityText),
      sortOrder: sticker.sortOrder,
      projectJson: Value(sticker.projectJson),
    );
  }
}
