/// Drift schema for StickerForge. Sticker byte payloads live on disk (see
/// [FileStorageService]); this database only stores paths and metadata.
library;

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

/// A user-created sticker pack row. Domain-level validation (identifier
/// charset, name/publisher length, etc.) is owned by `lib/domain`; this table
/// only enforces storage-level constraints.
///
/// Named `StickerPackRow` (not `StickerPack`) so the generated data class
/// doesn't collide with the domain model of the same name.
@DataClassName('StickerPackRow')
class StickerPacks extends Table {
  TextColumn get identifier => text()();
  TextColumn get name => text()();
  TextColumn get publisher => text()();
  TextColumn get trayImagePath => text()();
  BoolColumn get isAnimated => boolean()();

  /// Bumped on every content mutation (see [PackDao]). WhatsApp on Android
  /// only refreshes a cached pack when this value increases.
  IntColumn get imageDataVersion => integer().withDefault(const Constant(1))();

  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  /// Optional WhatsApp pack-info fields. Empty string is stored as null.
  TextColumn get publisherEmail => text().nullable()();
  TextColumn get publisherWebsite => text().nullable()();
  TextColumn get privacyPolicyWebsite => text().nullable()();
  TextColumn get licenseAgreementWebsite => text().nullable()();
  TextColumn get playStoreLink => text().nullable()();
  TextColumn get iosAppStoreLink => text().nullable()();

  @override
  Set<Column> get primaryKey => {identifier};
}

/// A single sticker row, owned by exactly one pack.
///
/// Named `StickerRow` (not `Sticker`) so the generated data class doesn't
/// collide with the domain model of the same name.
@DataClassName('StickerRow')
class Stickers extends Table {
  TextColumn get id => text()();
  TextColumn get packIdentifier => text().references(
    StickerPacks,
    #identifier,
    onDelete: KeyAction.cascade,
  )();
  TextColumn get filePath => text()();

  /// JSON-encoded `List<String>`; drift has no native list column type.
  TextColumn get emojis => text()();
  TextColumn get accessibilityText => text().nullable()();
  IntColumn get sortOrder => integer()();
  TextColumn get projectJson => text().nullable()();

  /// UTC instant the row was last written (see [PackDao]); UI image caches
  /// use it to detect in-place file rewrites. Null for pre-v4 rows.
  DateTimeColumn get updatedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [StickerPacks, Stickers])
class AppDatabase extends _$AppDatabase {
  /// Takes an explicit [QueryExecutor] so tests can inject
  /// `NativeDatabase.memory()` instead of touching the filesystem.
  AppDatabase(super.executor);

  /// Production entry point: opens (or creates) the on-disk database in the
  /// app's documents directory via `package:drift_flutter`.
  factory AppDatabase.open() {
    return AppDatabase(driftDatabase(name: 'sticker_forge'));
  }

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await migrator.addColumn(stickerPacks, stickerPacks.publisherEmail);
        await migrator.addColumn(stickerPacks, stickerPacks.publisherWebsite);
        await migrator.addColumn(
          stickerPacks,
          stickerPacks.privacyPolicyWebsite,
        );
      }
      if (from < 3) {
        await migrator.addColumn(
          stickerPacks,
          stickerPacks.licenseAgreementWebsite,
        );
        await migrator.addColumn(stickerPacks, stickerPacks.playStoreLink);
        await migrator.addColumn(stickerPacks, stickerPacks.iosAppStoreLink);
      }
      if (from < 4) {
        await migrator.addColumn(stickers, stickers.updatedAt);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
