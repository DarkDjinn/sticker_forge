import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';

/// A [FileStorageService] whose `copyEditorAssets` always fails, used to
/// exercise the cleanup-on-failure paths in `duplicatePack` and
/// `copyStickerToPack`: it lets the preceding `copyStickerFile` write bytes
/// to disk (so there is something to clean up) before the failure happens.
class _ThrowingCopyEditorAssetsStorage extends FileStorageService {
  _ThrowingCopyEditorAssetsStorage({required super.rootProvider});

  @override
  Future<void> copyEditorAssets({
    required String fromPackIdentifier,
    required String fromStickerId,
    required String toPackIdentifier,
    required String toStickerId,
  }) {
    throw Exception('copyEditorAssets failed for testing');
  }
}

StickerPack _buildPack({
  String identifier = 'pack-1',
  String name = 'My Pack',
  String trayImagePath = '/tmp/tray.png',
  bool isAnimated = false,
  int imageDataVersion = 1,
  List<Sticker> stickers = const [],
}) {
  final now = DateTime.utc(2026, 1, 1, 12);
  return StickerPack(
    identifier: identifier,
    name: name,
    publisher: 'Me',
    trayImagePath: trayImagePath,
    isAnimated: isAnimated,
    imageDataVersion: imageDataVersion,
    createdAt: now,
    updatedAt: now,
    stickers: stickers,
  );
}

Sticker _buildSticker({
  String id = 'sticker-1',
  int sortOrder = 0,
  String? projectJson,
}) {
  return Sticker(
    id: id,
    filePath: '/tmp/$id.webp',
    emojis: const ['😀', '🎉'],
    accessibilityText: 'A happy face',
    sortOrder: sortOrder,
    projectJson: projectJson,
  );
}

void main() {
  late AppDatabase db;
  late PackDao dao;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dao = PackDao(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('PackDao', () {
    test('create -> getPack roundtrip preserves every field', () async {
      final sticker = _buildSticker(projectJson: '{"layers":[]}');
      final pack = _buildPack(stickers: [sticker]);

      await dao.createPack(pack);
      final fetched = await dao.getPack(pack.identifier);

      expect(fetched, isNotNull);
      expect(fetched!.identifier, pack.identifier);
      expect(fetched.name, pack.name);
      expect(fetched.publisher, pack.publisher);
      expect(fetched.trayImagePath, pack.trayImagePath);
      expect(fetched.isAnimated, pack.isAnimated);
      expect(fetched.imageDataVersion, pack.imageDataVersion);
      expect(fetched.createdAt, pack.createdAt);
      expect(fetched.updatedAt, pack.updatedAt);
      expect(fetched.publisherEmail, isNull);
      expect(fetched.publisherWebsite, isNull);
      expect(fetched.privacyPolicyWebsite, isNull);
      expect(fetched.stickers, hasLength(1));

      final fetchedSticker = fetched.stickers.single;
      expect(fetchedSticker.id, sticker.id);
      expect(fetchedSticker.filePath, sticker.filePath);
      expect(fetchedSticker.emojis, sticker.emojis);
      expect(fetchedSticker.accessibilityText, sticker.accessibilityText);
      expect(fetchedSticker.sortOrder, sticker.sortOrder);
      expect(fetchedSticker.projectJson, sticker.projectJson);
    });

    test('getPack returns null for unknown identifier', () async {
      expect(await dao.getPack('does-not-exist'), isNull);
    });

    test('watchAllPacks emits on change', () async {
      final emissions = <int>[];
      final subscription = dao.watchAllPacks().listen((packs) {
        emissions.add(packs.length);
      });

      await pumpEventQueue();
      expect(emissions, [0]);

      await dao.createPack(_buildPack());
      await pumpEventQueue();
      expect(emissions, [0, 1]);

      await dao.deletePack('pack-1');
      await pumpEventQueue();
      expect(emissions, [0, 1, 0]);

      await subscription.cancel();
    });

    test('upsertSticker bumps imageDataVersion by exactly 1', () async {
      await dao.createPack(_buildPack());

      await dao.upsertSticker('pack-1', _buildSticker());
      final afterInsert = await dao.getPack('pack-1');
      expect(afterInsert!.imageDataVersion, 2);

      await dao.upsertSticker('pack-1', _buildSticker(sortOrder: 5));
      final afterUpdate = await dao.getPack('pack-1');
      expect(afterUpdate!.imageDataVersion, 3);
      expect(afterUpdate.stickers.single.sortOrder, 5);
    });

    test('upsertSticker stamps a fresh UTC updatedAt on the sticker', () async {
      await dao.createPack(_buildPack());
      final before = DateTime.now().toUtc();

      await dao.upsertSticker('pack-1', _buildSticker());
      final pack = await dao.getPack('pack-1');
      final updatedAt = pack!.stickers.single.updatedAt;

      expect(updatedAt, isNotNull);
      expect(updatedAt!.isUtc, isTrue);
      expect(updatedAt.difference(before).inSeconds.abs(), lessThan(5));
    });

    test('re-upserting the same sticker strictly increases updatedAt even '
        'when the caller passes the old value back', () async {
      await dao.createPack(_buildPack());
      await dao.upsertSticker('pack-1', _buildSticker());
      final first = await dao.getPack('pack-1');
      final firstUpdatedAt = first!.stickers.single.updatedAt!;

      // Drift's DateTimeColumn round-trips through a unix-epoch integer in
      // whole seconds, so the delay must cross a full second boundary for
      // "strictly increases" to be observable after storage.
      await Future<void>.delayed(const Duration(seconds: 1, milliseconds: 100));

      // Caller reuses the old updatedAt (via copyWith, which defaults to
      // `this.updatedAt` when not overridden); the DAO must ignore it and
      // stamp its own fresh value.
      final staleSticker = first.stickers.single.copyWith(sortOrder: 3);
      expect(staleSticker.updatedAt, firstUpdatedAt);
      await dao.upsertSticker('pack-1', staleSticker);
      final second = await dao.getPack('pack-1');
      final secondUpdatedAt = second!.stickers.single.updatedAt!;

      expect(secondUpdatedAt.isAfter(firstUpdatedAt), isTrue);
    });

    test('deleteSticker bumps imageDataVersion by exactly 1', () async {
      await dao.createPack(_buildPack(stickers: [_buildSticker()]));

      await dao.deleteSticker('pack-1', 'sticker-1');
      final afterDelete = await dao.getPack('pack-1');

      expect(afterDelete!.imageDataVersion, 2);
      expect(afterDelete.stickers, isEmpty);
    });

    test('reorderStickers bumps version and rewrites sortOrder', () async {
      final stickers = [
        _buildSticker(id: 'a', sortOrder: 0),
        _buildSticker(id: 'b', sortOrder: 1),
        _buildSticker(id: 'c', sortOrder: 2),
      ];
      await dao.createPack(_buildPack(stickers: stickers));

      await dao.reorderStickers('pack-1', ['c', 'a', 'b']);
      final reordered = await dao.getPack('pack-1');

      expect(reordered!.imageDataVersion, 2);
      expect(reordered.stickers.map((s) => s.id).toList(), ['c', 'a', 'b']);
      expect(reordered.stickers.map((s) => s.sortOrder).toList(), [0, 1, 2]);
    });

    test('reorderStickers does not change any sticker\'s updatedAt', () async {
      final stickers = [
        _buildSticker(id: 'a', sortOrder: 0),
        _buildSticker(id: 'b', sortOrder: 1),
        _buildSticker(id: 'c', sortOrder: 2),
      ];
      await dao.createPack(_buildPack(stickers: stickers));

      // Back-date every row by a full minute. createPack and reorderStickers
      // otherwise run within the same whole second that drift stores, so a
      // reorder that (wrongly) re-stamped `updatedAt: now` would round-trip
      // to the same value and this test could not catch it.
      final nowSeconds = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final pastInstant = DateTime.fromMillisecondsSinceEpoch(
        (nowSeconds - 60) * 1000,
        isUtc: true,
      );
      await (db.update(db.stickers)
            ..where((s) => s.packIdentifier.equals('pack-1')))
          .write(StickersCompanion(updatedAt: Value(pastInstant)));

      final before = await dao.getPack('pack-1');
      final beforeUpdatedAt = {
        for (final s in before!.stickers) s.id: s.updatedAt,
      };
      expect(beforeUpdatedAt.values, everyElement(pastInstant));

      await dao.reorderStickers('pack-1', ['c', 'a', 'b']);
      final after = await dao.getPack('pack-1');

      for (final sticker in after!.stickers) {
        expect(sticker.updatedAt, beforeUpdatedAt[sticker.id]);
      }
    });

    test('reorderStickers throws ArgumentError and writes nothing for a '
        'missing id', () async {
      final stickers = [
        _buildSticker(id: 'a', sortOrder: 0),
        _buildSticker(id: 'b', sortOrder: 1),
        _buildSticker(id: 'c', sortOrder: 2),
      ];
      await dao.createPack(_buildPack(stickers: stickers));
      final before = await dao.getPack('pack-1');

      await expectLater(
        dao.reorderStickers('pack-1', ['a', 'b']), // missing 'c'
        throwsA(isA<ArgumentError>()),
      );

      final after = await dao.getPack('pack-1');
      expect(after!.imageDataVersion, before!.imageDataVersion);
      expect(after.stickers.map((s) => s.id).toList(), ['a', 'b', 'c']);
      expect(after.stickers.map((s) => s.sortOrder).toList(), [0, 1, 2]);
    });

    test('reorderStickers throws ArgumentError and writes nothing for an '
        'extra/unknown id', () async {
      final stickers = [
        _buildSticker(id: 'a', sortOrder: 0),
        _buildSticker(id: 'b', sortOrder: 1),
      ];
      await dao.createPack(_buildPack(stickers: stickers));
      final before = await dao.getPack('pack-1');

      await expectLater(
        dao.reorderStickers('pack-1', ['a', 'b', 'z']),
        throwsA(isA<ArgumentError>()),
      );

      final after = await dao.getPack('pack-1');
      expect(after!.imageDataVersion, before!.imageDataVersion);
      expect(after.stickers.map((s) => s.sortOrder).toList(), [0, 1]);
    });

    test('reorderStickers throws ArgumentError and writes nothing for a '
        'duplicated id', () async {
      final stickers = [
        _buildSticker(id: 'a', sortOrder: 0),
        _buildSticker(id: 'b', sortOrder: 1),
      ];
      await dao.createPack(_buildPack(stickers: stickers));
      final before = await dao.getPack('pack-1');

      await expectLater(
        dao.reorderStickers('pack-1', ['a', 'a']),
        throwsA(isA<ArgumentError>()),
      );

      final after = await dao.getPack('pack-1');
      expect(after!.imageDataVersion, before!.imageDataVersion);
      expect(after.stickers.map((s) => s.sortOrder).toList(), [0, 1]);
    });

    test('updatePackMetadata(name:) does NOT bump version', () async {
      final pack = _buildPack();
      await dao.createPack(pack);

      await dao.updatePackMetadata('pack-1', name: 'Renamed');
      final updated = await dao.getPack('pack-1');

      expect(updated!.name, 'Renamed');
      expect(updated.imageDataVersion, pack.imageDataVersion);
      expect(updated.updatedAt.isAfter(pack.updatedAt), isTrue);
    });

    test(
      'updatePackMetadata publisher links persist and empty string clears',
      () async {
        await dao.createPack(
          _buildPack().copyWith(
            publisherEmail: 'me@example.com',
            publisherWebsite: 'https://example.com',
            privacyPolicyWebsite: 'https://example.com/privacy',
            licenseAgreementWebsite: 'https://example.com/license',
            playStoreLink: 'https://play.google.com/store/apps/details?id=x',
            iosAppStoreLink: 'https://apps.apple.com/app/id1',
          ),
        );

        var fetched = await dao.getPack('pack-1');
        expect(fetched!.publisherEmail, 'me@example.com');
        expect(fetched.publisherWebsite, 'https://example.com');
        expect(fetched.privacyPolicyWebsite, 'https://example.com/privacy');
        expect(fetched.licenseAgreementWebsite, 'https://example.com/license');
        expect(
          fetched.playStoreLink,
          'https://play.google.com/store/apps/details?id=x',
        );
        expect(fetched.iosAppStoreLink, 'https://apps.apple.com/app/id1');
        expect(fetched.imageDataVersion, 1);

        await dao.updatePackMetadata(
          'pack-1',
          publisherEmail: '',
          publisherWebsite: 'https://new.example',
        );
        fetched = await dao.getPack('pack-1');
        expect(fetched!.publisherEmail, isNull);
        expect(fetched.publisherWebsite, 'https://new.example');
        expect(fetched.privacyPolicyWebsite, 'https://example.com/privacy');
        expect(fetched.imageDataVersion, 1);
      },
    );

    test('updatePackMetadata(trayImagePath:) DOES bump version', () async {
      final pack = _buildPack();
      await dao.createPack(pack);

      await dao.updatePackMetadata(
        'pack-1',
        trayImagePath: '/tmp/new_tray.png',
      );
      final updated = await dao.getPack('pack-1');

      expect(updated!.trayImagePath, '/tmp/new_tray.png');
      expect(updated.imageDataVersion, pack.imageDataVersion + 1);
    });

    test('deletePack cascades sticker rows', () async {
      await dao.createPack(_buildPack(stickers: [_buildSticker()]));

      await dao.deletePack('pack-1');

      final packRow = await db.select(db.stickerPacks).get();
      final stickerRows = await db.select(db.stickers).get();
      expect(packRow, isEmpty);
      expect(stickerRows, isEmpty);
    });

    group('duplicatePack and copyStickerToPack', () {
      late Directory tempDir;
      late FileStorageService storage;
      late PackDao copyDao;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('sticker_forge_copy_');
        storage = FileStorageService(rootProvider: () async => tempDir);
        copyDao = PackDao(db, storage: storage);
      });

      tearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      Future<StickerPack> seedPack({
        String identifier = 'pack-src',
        String name = 'My Pack',
        bool isAnimated = false,
        int stickerCount = 2,
        int imageDataVersion = 3,
      }) async {
        final trayBytes = Uint8List.fromList([10, 20, 30]);
        final trayPath = await storage.saveTrayBytes(
          identifier,
          trayBytes,
          extension: 'png',
        );
        final stickers = <Sticker>[];
        for (var i = 0; i < stickerCount; i++) {
          final stickerId = '$identifier-sticker-$i';
          final bytes = Uint8List.fromList([i + 1, i + 2, i + 3, 99]);
          final path = await storage.saveStickerBytes(
            identifier,
            stickerId,
            bytes,
          );
          await storage.saveEditorAssetBytes(
            identifier,
            stickerId,
            'source.png',
            Uint8List.fromList([7, i, 7]),
          );
          stickers.add(
            Sticker(
              id: stickerId,
              filePath: path,
              emojis: const ['😀', '🎉'],
              accessibilityText: 'Sticker $i',
              sortOrder: i,
              projectJson: '{"layers":[$i]}',
            ),
          );
        }
        final pack = _buildPack(
          identifier: identifier,
          name: name,
          trayImagePath: trayPath,
          isAnimated: isAnimated,
          imageDataVersion: imageDataVersion,
          stickers: stickers,
        );
        await copyDao.createPack(pack);
        return pack;
      }

      test('duplicatePack clones stickers, files, and (copy) name', () async {
        final source = await seedPack();
        final sourceStickerBytes = await Future.wait(
          source.stickers.map((s) => storage.readBytes(s.filePath)),
        );
        final sourceTrayBytes = await storage.readBytes(source.trayImagePath);

        final newId = await copyDao.duplicatePack(source.identifier);
        expect(newId, isNot(source.identifier));

        final duplicated = await copyDao.getPack(newId);
        expect(duplicated, isNotNull);
        expect(duplicated!.stickers, hasLength(source.stickers.length));
        expect(duplicated.name, 'My Pack (copy)');
        expect(duplicated.imageDataVersion, 1);
        expect(duplicated.isAnimated, source.isAnimated);
        expect(duplicated.publisher, source.publisher);

        for (var i = 0; i < source.stickers.length; i++) {
          final original = source.stickers[i];
          final copied = duplicated.stickers[i];
          expect(copied.id, isNot(original.id));
          expect(copied.filePath, isNot(original.filePath));
          expect(copied.emojis, original.emojis);
          expect(copied.accessibilityText, original.accessibilityText);
          expect(copied.sortOrder, original.sortOrder);
          expect(copied.projectJson, original.projectJson);
          expect(
            await storage.readBytes(copied.filePath),
            sourceStickerBytes[i],
          );
          final editorPath = await storage.editorAssetPath(
            newId,
            copied.id,
            'source.png',
          );
          expect(
            await storage.readBytes(editorPath),
            Uint8List.fromList([7, i, 7]),
          );
        }
        expect(
          await storage.readBytes(duplicated.trayImagePath),
          sourceTrayBytes,
        );
        expect(duplicated.trayImagePath, isNot(source.trayImagePath));
        expect(duplicated.trayImagePath.endsWith('tray.png'), isTrue);
      });

      test(
        'duplicatePack leaves source identifier, name, version, files',
        () async {
          final source = await seedPack();
          final sourceStickerBytes = await Future.wait(
            source.stickers.map((s) => storage.readBytes(s.filePath)),
          );
          final sourceTrayBytes = await storage.readBytes(source.trayImagePath);

          await copyDao.duplicatePack(source.identifier);

          final after = await copyDao.getPack(source.identifier);
          expect(after, isNotNull);
          expect(after!.identifier, source.identifier);
          expect(after.name, source.name);
          expect(after.imageDataVersion, source.imageDataVersion);
          expect(
            after.stickers.map((s) => s.id),
            source.stickers.map((s) => s.id),
          );
          expect(after.trayImagePath, source.trayImagePath);
          expect(await storage.readBytes(after.trayImagePath), sourceTrayBytes);
          for (var i = 0; i < after.stickers.length; i++) {
            expect(
              await storage.readBytes(after.stickers[i].filePath),
              sourceStickerBytes[i],
            );
          }
        },
      );

      test('duplicatePack truncates name to maxNameLength', () async {
        final longName = 'N' * StickerSpecs.maxNameLength;
        await seedPack(name: longName);

        final newId = await copyDao.duplicatePack('pack-src');
        final duplicated = await copyDao.getPack(newId);
        expect(duplicated!.name.length, StickerSpecs.maxNameLength);
        expect(duplicated.name, longName);
      });

      test(
        'copyStickerToPack adds sticker, bumps dest version, source unchanged',
        () async {
          final source = await seedPack(identifier: 'from');
          final dest = await seedPack(
            identifier: 'to',
            stickerCount: 1,
            imageDataVersion: 4,
          );
          final sourceVersion = source.imageDataVersion;
          final sourceCount = source.stickers.length;
          final destVersion = dest.imageDataVersion;
          final sourceBytes = await storage.readBytes(
            source.stickers.first.filePath,
          );

          final newStickerId = await copyDao.copyStickerToPack(
            fromPackId: source.identifier,
            stickerId: source.stickers.first.id,
            toPackId: dest.identifier,
          );

          final destAfter = await copyDao.getPack(dest.identifier);
          expect(destAfter!.stickers, hasLength(dest.stickers.length + 1));
          expect(destAfter.imageDataVersion, destVersion + 1);
          final copied = destAfter.stickers.singleWhere(
            (s) => s.id == newStickerId,
          );
          expect(copied.sortOrder, dest.stickers.length);
          expect(copied.emojis, source.stickers.first.emojis);
          expect(copied.projectJson, source.stickers.first.projectJson);
          expect(await storage.readBytes(copied.filePath), sourceBytes);
          final editorPath = await storage.editorAssetPath(
            dest.identifier,
            newStickerId,
            'source.png',
          );
          expect(
            await storage.readBytes(editorPath),
            Uint8List.fromList([7, 0, 7]),
          );

          final sourceAfter = await copyDao.getPack(source.identifier);
          expect(sourceAfter!.imageDataVersion, sourceVersion);
          expect(sourceAfter.stickers, hasLength(sourceCount));
          expect(
            sourceAfter.stickers.map((s) => s.id),
            source.stickers.map((s) => s.id),
          );
        },
      );

      test('copyStickerToPack throws StateError when dest is full', () async {
        await seedPack(identifier: 'from', stickerCount: 1);
        await copyDao.createPack(
          _buildPack(
            identifier: 'full',
            stickers: List.generate(
              StickerSpecs.maxStickersPerPack,
              (i) => _buildSticker(id: 'full-$i', sortOrder: i),
            ),
          ),
        );

        await expectLater(
          copyDao.copyStickerToPack(
            fromPackId: 'from',
            stickerId: 'from-sticker-0',
            toPackId: 'full',
          ),
          throwsA(isA<StateError>()),
        );
      });

      test(
        'copyStickerToPack throws StateError across animated/static',
        () async {
          await seedPack(identifier: 'static-src', isAnimated: false);
          await seedPack(
            identifier: 'anim-dest',
            isAnimated: true,
            stickerCount: 1,
          );

          await expectLater(
            copyDao.copyStickerToPack(
              fromPackId: 'static-src',
              stickerId: 'static-src-sticker-0',
              toPackId: 'anim-dest',
            ),
            throwsA(isA<StateError>()),
          );
        },
      );

      test(
        'duplicatePack throws StateError when source pack is missing',
        () async {
          await expectLater(
            copyDao.duplicatePack('missing'),
            throwsA(isA<StateError>()),
          );
        },
      );

      test(
        'copyStickerToPack throws StateError when source pack is missing',
        () async {
          await seedPack(identifier: 'to', stickerCount: 1);
          await expectLater(
            copyDao.copyStickerToPack(
              fromPackId: 'missing',
              stickerId: 'sticker-1',
              toPackId: 'to',
            ),
            throwsA(isA<StateError>()),
          );
        },
      );

      test(
        'copyStickerToPack throws StateError when dest pack is missing',
        () async {
          await seedPack(identifier: 'from', stickerCount: 1);
          await expectLater(
            copyDao.copyStickerToPack(
              fromPackId: 'from',
              stickerId: 'from-sticker-0',
              toPackId: 'missing',
            ),
            throwsA(isA<StateError>()),
          );
        },
      );

      test(
        'copyStickerToPack throws StateError when sticker is missing',
        () async {
          await seedPack(identifier: 'from', stickerCount: 1);
          await seedPack(identifier: 'to', stickerCount: 1);
          await expectLater(
            copyDao.copyStickerToPack(
              fromPackId: 'from',
              stickerId: 'no-such-sticker',
              toPackId: 'to',
            ),
            throwsA(isA<StateError>()),
          );
        },
      );

      test('duplicatePack removes the partially-written pack directory when '
          'a later step throws, and leaves the source untouched', () async {
        final source = await seedPack(identifier: 'pack-src');
        final throwingDao = PackDao(
          db,
          storage: _ThrowingCopyEditorAssetsStorage(
            rootProvider: () async => tempDir,
          ),
        );
        final packsDir = Directory(p.join(tempDir.path, 'packs'));
        final dirsBefore = await packsDir
            .list()
            .map((entity) => p.basename(entity.path))
            .toSet();
        final packRowsBefore = await db.select(db.stickerPacks).get();

        await expectLater(
          throwingDao.duplicatePack(source.identifier),
          throwsException,
        );

        final dirsAfter = await packsDir
            .list()
            .map((entity) => p.basename(entity.path))
            .toSet();
        expect(dirsAfter, dirsBefore);

        final packRowsAfter = await db.select(db.stickerPacks).get();
        expect(packRowsAfter.length, packRowsBefore.length);

        // Source pack is untouched.
        final sourceAfter = await throwingDao.getPack(source.identifier);
        expect(sourceAfter, isNotNull);
        expect(sourceAfter!.stickers, hasLength(source.stickers.length));
      });

      test('copyStickerToPack removes the copied sticker file and editor '
          'assets when a later step throws', () async {
        final source = await seedPack(identifier: 'from');
        final dest = await seedPack(identifier: 'to', stickerCount: 1);
        final throwingDao = PackDao(
          db,
          storage: _ThrowingCopyEditorAssetsStorage(
            rootProvider: () async => tempDir,
          ),
        );
        final destDir = Directory(
          p.join(tempDir.path, 'packs', dest.identifier),
        );
        final filesBefore = await destDir
            .list(recursive: true)
            .map((entity) => entity.path)
            .toSet();

        await expectLater(
          throwingDao.copyStickerToPack(
            fromPackId: source.identifier,
            stickerId: source.stickers.first.id,
            toPackId: dest.identifier,
          ),
          throwsException,
        );

        final filesAfter = await destDir
            .list(recursive: true)
            .map((entity) => entity.path)
            .toSet();
        expect(filesAfter, filesBefore);

        final destAfter = await throwingDao.getPack(dest.identifier);
        expect(destAfter!.stickers, hasLength(dest.stickers.length));
      });
    });
  });

  group('FileStorageService', () {
    late Directory tempDir;
    late FileStorageService storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sticker_forge_test_');
      storage = FileStorageService(rootProvider: () async => tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('save/read/delete sticker bytes roundtrip', () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);

      final path = await storage.saveStickerBytes('pack-1', 'sticker-1', bytes);
      expect(await File(path).exists(), isTrue);

      final readBack = await storage.readBytes(path);
      expect(readBack, bytes);

      await storage.deleteFile(path);
      expect(await File(path).exists(), isFalse);
    });

    test('save/read tray bytes roundtrip with default extension', () async {
      final bytes = Uint8List.fromList([9, 9, 9]);

      final path = await storage.saveTrayBytes('pack-1', bytes);
      expect(path.endsWith('tray.webp'), isTrue);
      expect(await storage.readBytes(path), bytes);
    });

    test('deletePackDirectory removes all files for a pack', () async {
      await storage.saveStickerBytes(
        'pack-1',
        'sticker-1',
        Uint8List.fromList([1]),
      );
      await storage.saveTrayBytes('pack-1', Uint8List.fromList([2]));

      await storage.deletePackDirectory('pack-1');

      final packDir = Directory('${tempDir.path}/packs/pack-1');
      expect(await packDir.exists(), isFalse);
    });

    test('rejects packIdentifier containing ".."', () {
      expect(
        () => storage.saveStickerBytes('../evil', 'sticker-1', Uint8List(0)),
        throwsArgumentError,
      );
    });

    test('rejects stickerId containing a path separator', () {
      expect(
        () => storage.saveStickerBytes('pack-1', 'a/b', Uint8List(0)),
        throwsArgumentError,
      );
    });

    test('copyStickerFile writes dest bytes via saveStickerBytes', () async {
      final bytes = Uint8List.fromList([4, 5, 6]);
      final fromPath = await storage.saveStickerBytes('from', 'src', bytes);

      final destPath = await storage.copyStickerFile(
        fromPath: fromPath,
        toPackIdentifier: 'to',
        toStickerId: 'dst',
      );

      expect(destPath.endsWith('dst.webp'), isTrue);
      expect(await storage.readBytes(destPath), bytes);
      expect(await storage.readBytes(fromPath), bytes);
    });

    test('copyTrayFile preserves png extension', () async {
      final bytes = Uint8List.fromList([8, 8, 8]);
      final fromPath = await storage.saveTrayBytes(
        'from',
        bytes,
        extension: 'png',
      );

      final destPath = await storage.copyTrayFile(
        fromPath: fromPath,
        toPackIdentifier: 'to',
      );

      expect(destPath.endsWith('tray.png'), isTrue);
      expect(await storage.readBytes(destPath), bytes);
    });

    test('copyEditorAssets copies files and no-ops when missing', () async {
      await storage.saveEditorAssetBytes(
        'from',
        'src',
        'mask.png',
        Uint8List.fromList([1, 2]),
      );

      await storage.copyEditorAssets(
        fromPackIdentifier: 'from',
        fromStickerId: 'src',
        toPackIdentifier: 'to',
        toStickerId: 'dst',
      );
      final destPath = await storage.editorAssetPath('to', 'dst', 'mask.png');
      expect(await storage.readBytes(destPath), Uint8List.fromList([1, 2]));

      await storage.copyEditorAssets(
        fromPackIdentifier: 'from',
        fromStickerId: 'absent',
        toPackIdentifier: 'to',
        toStickerId: 'other',
      );
      final missingDir = Directory('${tempDir.path}/packs/to/editor/other');
      expect(await missingDir.exists(), isFalse);
    });
  });
}
