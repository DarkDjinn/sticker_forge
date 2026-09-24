// Tests for PackShareService.sharePack: zipping a pack's tray + sticker
// webps into a temp file and invoking shareOverride (never the real sheet).
//
// Bytes are arbitrary (the service only copies them), and files are real
// files in a temp directory via FileStorageService plus an in-memory
// PackDao — same storage+dao arrangement as
// test/features/pack_publisher_test.dart.
//
// Plain test() bodies on purpose: these await real file and database I/O,
// which hangs under the fake-async clock inside testWidgets.

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:path/path.dart' as p;
import 'package:sticker_forge/features/export/pack_share_service.dart';

void main() {
  late AppDatabase db;
  late PackDao dao;
  late Directory tempDir;
  late FileStorageService storage;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dao = PackDao(db);
    tempDir = Directory.systemTemp.createTempSync('pack_share_test_');
    storage = FileStorageService(rootProvider: () async => tempDir);
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  PackShareService buildService(
    Future<void> Function(String zipPath) shareOverride,
  ) {
    return PackShareService(
      dao: dao,
      storage: storage,
      shareOverride: shareOverride,
    );
  }

  StickerPack buildPack({
    required String identifier,
    required String trayImagePath,
    required List<Sticker> stickers,
  }) {
    final now = DateTime.utc(2026, 1, 1, 12);
    return StickerPack(
      identifier: identifier,
      name: 'My Pack',
      publisher: 'Me',
      trayImagePath: trayImagePath,
      isAnimated: false,
      imageDataVersion: 1,
      createdAt: now,
      updatedAt: now,
      stickers: stickers,
    );
  }

  test('sharePack throws StateError when the pack is missing', () async {
    final service = buildService((_) async {});

    await expectLater(
      service.sharePack('missing-pack'),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'sharePack zips sticker webp and tray, then invokes shareOverride',
    () async {
      const packId = 'pack-1';
      const stickerId = 'sticker-1';
      final stickerBytes = Uint8List.fromList([1, 2, 3, 4, 5]);
      final trayBytes = Uint8List.fromList([9, 8, 7, 6]);

      final stickerPath = await storage.saveStickerBytes(
        packId,
        stickerId,
        stickerBytes,
      );
      final trayPath = await storage.saveTrayBytes(packId, trayBytes);

      await dao.createPack(
        buildPack(
          identifier: packId,
          trayImagePath: trayPath,
          stickers: [
            Sticker(
              id: stickerId,
              filePath: stickerPath,
              emojis: const ['🙂'],
              sortOrder: 0,
            ),
          ],
        ),
      );

      final sharedPaths = <String>[];
      late Uint8List zipBytes;
      final service = buildService((zipPath) async {
        sharedPaths.add(zipPath);
        zipBytes = File(zipPath).readAsBytesSync();
      });

      await service.sharePack(packId);

      expect(sharedPaths, hasLength(1));
      final zipPath = sharedPaths.single;
      expect(File(zipPath).existsSync(), isFalse);
      expect(Directory(p.dirname(zipPath)).existsSync(), isFalse);

      final decoded = ZipDecoder().decodeBytes(zipBytes);
      final byName = {for (final file in decoded) file.name: file};

      expect(byName.keys, containsAll(['$stickerId.webp', 'tray.webp']));
      expect(byName['$stickerId.webp']!.content, stickerBytes);
      expect(byName['tray.webp']!.content, trayBytes);
    },
  );

  test('sharePack omits tray when trayImagePath is empty', () async {
    const packId = 'pack-no-tray';
    const stickerId = 'sticker-2';
    final stickerBytes = Uint8List.fromList([11, 12, 13]);

    final stickerPath = await storage.saveStickerBytes(
      packId,
      stickerId,
      stickerBytes,
    );

    await dao.createPack(
      buildPack(
        identifier: packId,
        trayImagePath: '',
        stickers: [
          Sticker(
            id: stickerId,
            filePath: stickerPath,
            emojis: const ['🙂'],
            sortOrder: 0,
          ),
        ],
      ),
    );

    final sharedPaths = <String>[];
    late Uint8List zipBytes;
    final service = buildService((zipPath) async {
      sharedPaths.add(zipPath);
      zipBytes = File(zipPath).readAsBytesSync();
    });

    await service.sharePack(packId);

    expect(sharedPaths, hasLength(1));
    expect(File(sharedPaths.single).existsSync(), isFalse);

    final decoded = ZipDecoder().decodeBytes(zipBytes);
    final names = decoded.map((file) => file.name).toList();
    expect(names, ['$stickerId.webp']);
    expect(decoded.first.content, stickerBytes);
  });

  test('concurrent sharePack calls use distinct zip paths', () async {
    const packId = 'pack-concurrent';
    const stickerId = 'sticker-c';
    final stickerBytes = Uint8List.fromList([1, 2, 3]);

    final stickerPath = await storage.saveStickerBytes(
      packId,
      stickerId,
      stickerBytes,
    );

    await dao.createPack(
      buildPack(
        identifier: packId,
        trayImagePath: '',
        stickers: [
          Sticker(
            id: stickerId,
            filePath: stickerPath,
            emojis: const ['🙂'],
            sortOrder: 0,
          ),
        ],
      ),
    );

    final sharedPaths = <String>[];
    final service = buildService((zipPath) async {
      sharedPaths.add(zipPath);
    });

    await Future.wait([service.sharePack(packId), service.sharePack(packId)]);

    expect(sharedPaths, hasLength(2));
    expect(sharedPaths[0], isNot(sharedPaths[1]));
    for (final path in sharedPaths) {
      expect(File(path).existsSync(), isFalse);
    }
  });

  test('sharePack rethrows when shareOverride fails and removes zip', () async {
    const packId = 'pack-throw';
    const stickerId = 'sticker-t';
    final stickerPath = await storage.saveStickerBytes(
      packId,
      stickerId,
      Uint8List.fromList([4, 5, 6]),
    );

    await dao.createPack(
      buildPack(
        identifier: packId,
        trayImagePath: '',
        stickers: [
          Sticker(
            id: stickerId,
            filePath: stickerPath,
            emojis: const ['🙂'],
            sortOrder: 0,
          ),
        ],
      ),
    );

    String? capturedPath;
    final service = buildService((zipPath) async {
      capturedPath = zipPath;
      throw StateError('share failed');
    });

    await expectLater(service.sharePack(packId), throwsA(isA<StateError>()));

    expect(capturedPath, isNotNull);
    expect(File(capturedPath!).existsSync(), isFalse);
    expect(Directory(p.dirname(capturedPath!)).existsSync(), isFalse);
  });
}
