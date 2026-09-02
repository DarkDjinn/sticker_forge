// Tests for PackPublisher: writing the provider-ready packs.json + WebP
// snapshot, diffing against the previous publish, and startWatching's
// republish-on-change behavior.
//
// Bytes are arbitrary (the publisher only copies them, never inspects their
// format), and files are real files in a temp directory via
// FileStorageService (source) / a second root (publish target) — same
// storage+dao arrangement as test/features/sticker_import_service_test.dart.
//
// Plain test() bodies on purpose: these await real file and database I/O,
// which hangs under the fake-async clock inside testWidgets.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/features/export/pack_publisher.dart';
import 'package:sticker_forge/features/whatsapp/publish_contract.dart';

void main() {
  late AppDatabase db;
  late PackDao dao;
  late Directory tempDir;
  late FileStorageService storage;
  late int onPublishedCount;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dao = PackDao(db);
    tempDir = Directory.systemTemp.createTempSync('pack_publisher_test_');
    storage = FileStorageService(rootProvider: () async => tempDir);
    onPublishedCount = 0;
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  PackPublisher buildPublisher() {
    return PackPublisher(
      dao: dao,
      storage: storage,
      publishRootProvider: () async => tempDir,
      onPublished: () async {
        onPublishedCount++;
      },
    );
  }

  Directory publishDir() =>
      Directory(p.join(tempDir.path, publishedPacksDirName));

  File manifestFile() =>
      File(p.join(publishDir().path, publishedManifestFileName));

  Map<String, dynamic> readManifest() =>
      jsonDecode(manifestFile().readAsStringSync()) as Map<String, dynamic>;

  List<dynamic> packEntries() =>
      readManifest()[PublishKeys.packs] as List<dynamic>;

  Map<String, dynamic>? entryFor(String identifier) {
    for (final entry in packEntries()) {
      final map = entry as Map<String, dynamic>;
      if (map[PublishKeys.identifier] == identifier) return map;
    }
    return null;
  }

  Future<Sticker> writeSticker(
    String packId,
    String id,
    Uint8List bytes, {
    int sortOrder = 0,
    List<String> emojis = const ['🙂'],
    String? accessibilityText,
  }) async {
    final filePath = await storage.saveStickerBytes(packId, id, bytes);
    return Sticker(
      id: id,
      filePath: filePath,
      emojis: emojis,
      accessibilityText: accessibilityText,
      sortOrder: sortOrder,
    );
  }

  Future<String> writeTray(String packId, Uint8List bytes) {
    return storage.saveTrayBytes(packId, bytes);
  }

  StickerPack buildPack({
    required String identifier,
    required String trayImagePath,
    required List<Sticker> stickers,
    bool isAnimated = false,
    int imageDataVersion = 1,
    String name = 'My Pack',
    String publisher = 'Me',
  }) {
    final now = DateTime.utc(2026, 1, 1, 12);
    return StickerPack(
      identifier: identifier,
      name: name,
      publisher: publisher,
      trayImagePath: trayImagePath,
      isAnimated: isAnimated,
      imageDataVersion: imageDataVersion,
      createdAt: now,
      updatedAt: now,
      stickers: stickers,
    );
  }

  /// A pack with two stickers and a tray, all backed by real files —
  /// eligible for publishing (the 3-sticker install minimum is WhatsApp's
  /// own check, not the publisher's).
  Future<StickerPack> writeEligiblePack(
    String identifier, {
    int imageDataVersion = 1,
  }) async {
    // Sticker ids are globally unique (the Stickers table's primary key is
    // `id` alone), so they're namespaced by pack identifier here.
    final stickers = [
      await writeSticker(
        identifier,
        '$identifier-a',
        Uint8List.fromList([1, 2, 3]),
        sortOrder: 0,
      ),
      await writeSticker(
        identifier,
        '$identifier-b',
        Uint8List.fromList([4, 5, 6]),
        sortOrder: 1,
      ),
    ];
    final trayPath = await writeTray(identifier, Uint8List.fromList([9, 9]));
    return buildPack(
      identifier: identifier,
      trayImagePath: trayPath,
      stickers: stickers,
      imageDataVersion: imageDataVersion,
    );
  }

  group('publishAll — eligible packs', () {
    test('two eligible packs are published with exact PublishKeys and matching bytes', () async {
      final packA = await writeEligiblePack('pack-a');
      final packB = await writeEligiblePack('pack-b');
      await dao.createPack(packA);
      await dao.createPack(packB);

      await buildPublisher().publishAll();

      expect(onPublishedCount, 1);
      final manifest = readManifest();
      expect(manifest.keys.toSet(), {PublishKeys.packs});
      expect(packEntries(), hasLength(2));

      const expectedPackKeys = {
        PublishKeys.identifier,
        PublishKeys.name,
        PublishKeys.publisher,
        PublishKeys.trayImageFile,
        PublishKeys.imageDataVersion,
        PublishKeys.avoidCache,
        PublishKeys.animatedStickerPack,
        PublishKeys.publisherEmail,
        PublishKeys.publisherWebsite,
        PublishKeys.privacyPolicyWebsite,
        PublishKeys.licenseAgreementWebsite,
        PublishKeys.androidPlayStoreLink,
        PublishKeys.iosAppDownloadLink,
        PublishKeys.stickers,
      };

      final entryA = entryFor('pack-a')!;
      expect(entryA.keys.toSet(), expectedPackKeys);
      expect(entryA[PublishKeys.name], 'My Pack');
      expect(entryA[PublishKeys.publisher], 'Me');
      expect(entryA[PublishKeys.trayImageFile], publishedTrayFileName);
      expect(entryA[PublishKeys.imageDataVersion], 1);
      expect(entryA[PublishKeys.avoidCache], false);
      expect(entryA[PublishKeys.animatedStickerPack], false);
      expect(entryA[PublishKeys.publisherEmail], '');
      expect(entryA[PublishKeys.publisherWebsite], '');
      expect(entryA[PublishKeys.privacyPolicyWebsite], '');
      expect(entryA[PublishKeys.licenseAgreementWebsite], '');
      expect(entryA[PublishKeys.androidPlayStoreLink], '');
      expect(entryA[PublishKeys.iosAppDownloadLink], '');

      final stickerEntries = entryA[PublishKeys.stickers] as List<dynamic>;
      expect(stickerEntries, hasLength(2));
      final stickerA = stickerEntries[0] as Map<String, dynamic>;
      expect(stickerA.keys.toSet(), {
        PublishKeys.imageFile,
        PublishKeys.emojis,
        PublishKeys.accessibilityText,
      });
      expect(stickerA[PublishKeys.imageFile], 'pack-a-a.webp');
      expect(stickerA[PublishKeys.emojis], ['🙂']);
      expect(stickerA[PublishKeys.accessibilityText], '');

      final packDirA = Directory(p.join(publishDir().path, 'pack-a'));
      expect(
        File(p.join(packDirA.path, publishedTrayFileName)).readAsBytesSync(),
        [9, 9],
      );
      expect(
        File(p.join(packDirA.path, 'pack-a-a.webp')).readAsBytesSync(),
        [1, 2, 3],
      );
      expect(
        File(p.join(packDirA.path, 'pack-a-b.webp')).readAsBytesSync(),
        [4, 5, 6],
      );
    });

    test('accessibilityText null becomes an empty string, not null', () async {
      final pack = await writeEligiblePack('pack-a');
      await dao.createPack(pack);

      await buildPublisher().publishAll();

      final stickerEntry =
          (entryFor('pack-a')![PublishKeys.stickers] as List<dynamic>)[0]
              as Map<String, dynamic>;
      expect(stickerEntry[PublishKeys.accessibilityText], '');
    });

    test('publisher email and websites are written into the manifest', () async {
      final pack = (await writeEligiblePack('pack-a')).copyWith(
        publisherEmail: 'me@example.com',
        publisherWebsite: 'https://example.com',
        privacyPolicyWebsite: 'https://example.com/privacy',
        licenseAgreementWebsite: 'https://example.com/license',
        playStoreLink: 'https://play.google.com/store/apps/details?id=x',
        iosAppStoreLink: 'https://apps.apple.com/app/id1',
      );
      await dao.createPack(pack);
      await buildPublisher().publishAll();

      final entry = entryFor('pack-a')!;
      expect(entry[PublishKeys.publisherEmail], 'me@example.com');
      expect(entry[PublishKeys.publisherWebsite], 'https://example.com');
      expect(
        entry[PublishKeys.privacyPolicyWebsite],
        'https://example.com/privacy',
      );
      expect(entry[PublishKeys.licenseAgreementWebsite], 'https://example.com/license');
      expect(entry[PublishKeys.androidPlayStoreLink], 'https://play.google.com/store/apps/details?id=x');
      expect(entry[PublishKeys.iosAppDownloadLink], 'https://apps.apple.com/app/id1');
    });
  });

  group('publishAll — ineligibility', () {
    test('a pack with zero stickers is excluded from packs.json', () async {
      final trayPath = await writeTray('pack-a', Uint8List.fromList([1]));
      await dao.createPack(
        buildPack(identifier: 'pack-a', trayImagePath: trayPath, stickers: []),
      );

      await buildPublisher().publishAll();

      // Nothing was ever eligible, so nothing on disk changed: no manifest
      // is created at all and onPublished never fires.
      expect(manifestFile().existsSync(), isFalse);
      expect(onPublishedCount, 0);
    });

    test('a pack with an empty trayImagePath is excluded from packs.json', () async {
      final sticker = await writeSticker(
        'pack-a',
        'pack-a-a',
        Uint8List.fromList([1]),
      );
      await dao.createPack(
        buildPack(
          identifier: 'pack-a',
          trayImagePath: '',
          stickers: [sticker],
        ),
      );

      await buildPublisher().publishAll();

      expect(manifestFile().existsSync(), isFalse);
      expect(onPublishedCount, 0);
    });

    test('a pack that becomes ineligible after being published has its directory deleted', () async {
      final pack = await writeEligiblePack('pack-a');
      await dao.createPack(pack);
      final publisher = buildPublisher();
      await publisher.publishAll();
      expect(Directory(p.join(publishDir().path, 'pack-a')).existsSync(), isTrue);

      await dao.deleteSticker('pack-a', 'pack-a-a');
      await dao.deleteSticker('pack-a', 'pack-a-b');
      await publisher.publishAll();

      expect(Directory(p.join(publishDir().path, 'pack-a')).existsSync(), isFalse);
      expect(entryFor('pack-a'), isNull);
    });
  });

  group('publishAll — diffing / idempotency', () {
    test('a second publishAll with no changes is a no-op', () async {
      await dao.createPack(await writeEligiblePack('pack-a'));
      final publisher = buildPublisher();

      await publisher.publishAll();
      expect(onPublishedCount, 1);
      final manifestMtime = manifestFile().statSync().modified;
      final trayBytesBefore = File(
        p.join(publishDir().path, 'pack-a', publishedTrayFileName),
      ).readAsBytesSync();

      await publisher.publishAll();

      expect(onPublishedCount, 1, reason: 'onPublished must not fire again');
      expect(manifestFile().statSync().modified, manifestMtime);
      expect(
        File(
          p.join(publishDir().path, 'pack-a', publishedTrayFileName),
        ).readAsBytesSync(),
        trayBytesBefore,
      );
    });

    test('an imageDataVersion bump alone republishes only that pack', () async {
      await dao.createPack(await writeEligiblePack('pack-a'));
      await dao.createPack(await writeEligiblePack('pack-b'));
      final publisher = buildPublisher();
      await publisher.publishAll();

      final packBFile = File(
        p.join(publishDir().path, 'pack-b', 'pack-b-a.webp'),
      );
      final packBMtimeBefore = packBFile.statSync().modified;

      // Bumps imageDataVersion without changing any other field.
      final trayPath = (await dao.getPack('pack-a'))!.trayImagePath;
      await dao.updatePackMetadata('pack-a', trayImagePath: trayPath);
      onPublishedCount = 0;

      await publisher.publishAll();

      expect(onPublishedCount, 1);
      expect(entryFor('pack-a')![PublishKeys.imageDataVersion], 2);
      expect(packBFile.statSync().modified, packBMtimeBefore);
    });
  });

  group('publishAll — deletion', () {
    test('deleting a pack from the database removes its dir and manifest entry', () async {
      await dao.createPack(await writeEligiblePack('pack-a'));
      await dao.createPack(await writeEligiblePack('pack-b'));
      final publisher = buildPublisher();
      await publisher.publishAll();
      expect(entryFor('pack-a'), isNotNull);

      await dao.deletePack('pack-a');
      await publisher.publishAll();

      expect(Directory(p.join(publishDir().path, 'pack-a')).existsSync(), isFalse);
      expect(entryFor('pack-a'), isNull);
      expect(entryFor('pack-b'), isNotNull);
    });
  });

  group('publishAll — corrupt manifest', () {
    test('a corrupt packs.json is treated as empty and triggers a full rebuild', () async {
      await dao.createPack(await writeEligiblePack('pack-a'));
      final publisher = buildPublisher();
      await publisher.publishAll();

      manifestFile().writeAsStringSync('{not valid json');
      onPublishedCount = 0;

      await publisher.publishAll();

      expect(onPublishedCount, 1);
      final entry = entryFor('pack-a');
      expect(entry, isNotNull);
      expect(entry![PublishKeys.imageDataVersion], 1);
      expect(
        File(
          p.join(publishDir().path, 'pack-a', publishedTrayFileName),
        ).readAsBytesSync(),
        [9, 9],
      );
    });
  });

  group('publishAll — unreadable files', () {
    test('an unreadable sticker file excludes that pack but still publishes others', () async {
      final trayPath = await writeTray('pack-broken', Uint8List.fromList([1]));
      final brokenSticker = Sticker(
        id: 'a',
        filePath: p.join(tempDir.path, 'does-not-exist.webp'),
        emojis: const ['🙂'],
        sortOrder: 0,
      );
      await dao.createPack(
        buildPack(
          identifier: 'pack-broken',
          trayImagePath: trayPath,
          stickers: [brokenSticker],
        ),
      );
      await dao.createPack(await writeEligiblePack('pack-ok'));

      await buildPublisher().publishAll();

      expect(entryFor('pack-broken'), isNull);
      expect(entryFor('pack-ok'), isNotNull);
      expect(
        Directory(p.join(publishDir().path, 'pack-broken')).existsSync(),
        isFalse,
      );
    });
  });

  group('publishAll — atomic write', () {
    test('no .tmp manifest file is left behind after publishing', () async {
      await dao.createPack(await writeEligiblePack('pack-a'));

      await buildPublisher().publishAll();

      final leftoverTmp = publishDir()
          .listSync()
          .where((entity) => entity.path.endsWith('.tmp'));
      expect(leftoverTmp, isEmpty);
      expect(manifestFile().existsSync(), isTrue);
    });
  });

  group('startWatching', () {
    test('republishes automatically when the DAO emits a mutation', () async {
      final publisher = buildPublisher();
      final subscription = publisher.startWatching();
      await pumpEventQueue();

      await dao.createPack(await writeEligiblePack('pack-a'));

      // A short, real async settle (real file + DB I/O, not fake time): poll
      // until the watched republish has landed instead of guessing a fixed
      // number of event-queue pumps.
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!manifestFile().existsSync() && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      expect(manifestFile().existsSync(), isTrue);
      expect(entryFor('pack-a'), isNotNull);
      expect(onPublishedCount, greaterThanOrEqualTo(1));

      await subscription.cancel();
    });
  });
}
