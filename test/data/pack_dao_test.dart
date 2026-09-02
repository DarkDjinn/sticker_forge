import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';

StickerPack _buildPack({
  String identifier = 'pack-1',
  List<Sticker> stickers = const [],
}) {
  final now = DateTime.utc(2026, 1, 1, 12);
  return StickerPack(
    identifier: identifier,
    name: 'My Pack',
    publisher: 'Me',
    trayImagePath: '/tmp/tray.png',
    isAnimated: false,
    imageDataVersion: 1,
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

    test('updatePackMetadata(name:) does NOT bump version', () async {
      final pack = _buildPack();
      await dao.createPack(pack);

      await dao.updatePackMetadata('pack-1', name: 'Renamed');
      final updated = await dao.getPack('pack-1');

      expect(updated!.name, 'Renamed');
      expect(updated.imageDataVersion, pack.imageDataVersion);
      expect(updated.updatedAt.isAfter(pack.updatedAt), isTrue);
    });

    test('updatePackMetadata publisher links persist and empty string clears',
        () async {
      await dao.createPack(
        _buildPack().copyWith(
          publisherEmail: 'me@example.com',
          publisherWebsite: 'https://example.com',
          privacyPolicyWebsite: 'https://example.com/privacy',
        ),
      );

      var fetched = await dao.getPack('pack-1');
      expect(fetched!.publisherEmail, 'me@example.com');
      expect(fetched.publisherWebsite, 'https://example.com');
      expect(fetched.privacyPolicyWebsite, 'https://example.com/privacy');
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
    });

    test('updatePackMetadata(trayImagePath:) DOES bump version', () async {
      final pack = _buildPack();
      await dao.createPack(pack);

      await dao.updatePackMetadata('pack-1', trayImagePath: '/tmp/new_tray.png');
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
  });
}
