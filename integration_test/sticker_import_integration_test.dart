// On-device integration test for the full sticker import pipeline (decode →
// contain-fit → real native WebP encode → save → DB) — requires a real
// Android device or emulator with native encode support wired up. iOS is not
// exercised here (see integration_test/webp_encoder_integration_test.dart).

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/asset_inspector.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/pack_validator.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/export/sticker_import_service.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';

const _packId = 'sticker-import-integration-pack';
const _noiseSeed = 99;

/// A 400x200 opaque colored rect on an otherwise transparent canvas,
/// returned as PNG bytes — a real image dart:ui can decode.
Future<Uint8List> _rectPng({int width = 400, int height = 200}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(
      width * 0.1,
      height * 0.1,
      width * 0.8,
      height * 0.8,
    ),
    ui.Paint()..color = const ui.Color(0xFF3399CC),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
}

/// A large photo-like image: a smooth gradient overlaid with pseudo-random
/// noise, which is nearly incompressible and exercises the quality ladder.
Future<Uint8List> _noisyGradientPng({
  int width = 2000,
  int height = 1500,
}) async {
  final random = Random(_noiseSeed);
  final rgba = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final idx = (y * width + x) * 4;
      final gradR = (255 * x / width).round();
      final gradG = (255 * y / height).round();
      rgba[idx] = (gradR + random.nextInt(64)).clamp(0, 255);
      rgba[idx + 1] = (gradG + random.nextInt(64)).clamp(0, 255);
      rgba[idx + 2] = random.nextInt(256);
      rgba[idx + 3] = 255;
    }
  }

  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  final image = await completer.future;
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
}

Future<void> _createEmptyPack(PackDao dao, {String identifier = _packId}) {
  final now = DateTime.utc(2026, 1, 1, 12);
  return dao.createPack(
    StickerPack(
      identifier: identifier,
      name: 'Integration Pack',
      publisher: 'StickerForge Tests',
      trayImagePath: '',
      isAnimated: false,
      imageDataVersion: 1,
      createdAt: now,
      updatedAt: now,
      stickers: const [],
    ),
  );
}

StickerAssetInfo _inspect(Uint8List bytes) => const AssetInspector().inspect(bytes);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('StickerImportService on-device integration', () {
    late AppDatabase db;
    late PackDao dao;
    late FileStorageService storage;
    late StickerImportService service;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      dao = PackDao(db);
      storage = FileStorageService(rootProvider: () async => Directory.systemTemp);
      service = StickerImportService(
        encoder: WebPEncoder(),
        storage: storage,
        dao: dao,
      );
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'first import produces a spec-compliant sticker and auto-generated tray',
      () async {
        await _createEmptyPack(dao);

        final sticker = await service.importImageAsSticker(
          packIdentifier: _packId,
          imageBytes: await _rectPng(),
        );

        expect(sticker.sortOrder, 0);

        final pack = await dao.getPack(_packId);
        expect(pack, isNotNull);
        expect(pack!.stickers, hasLength(1));
        expect(pack.stickers.single.id, sticker.id);
        expect(pack.stickers.single.sortOrder, 0);

        final stickerBytes = await storage.readBytes(sticker.filePath);
        final stickerInfo = _inspect(stickerBytes);
        expect(stickerInfo.format, ImageFormat.webp);
        expect(stickerInfo.width, StickerSpecs.stickerSidePx);
        expect(stickerInfo.height, StickerSpecs.stickerSidePx);
        expect(
          stickerBytes.length,
          lessThanOrEqualTo(StickerSpecs.maxStaticStickerBytes),
        );

        expect(pack.trayImagePath, isNotEmpty);
        final trayBytes = await storage.readBytes(pack.trayImagePath);
        final trayInfo = _inspect(trayBytes);
        expect(trayInfo.format, ImageFormat.webp);
        expect(trayInfo.width, StickerSpecs.traySidePx);
        expect(trayInfo.height, StickerSpecs.traySidePx);
        expect(trayBytes.length, lessThanOrEqualTo(StickerSpecs.maxTrayBytes));
      },
    );

    test('second import appends at sortOrder 1 and keeps the tray unchanged', () async {
      await _createEmptyPack(dao);
      final firstImage = await _rectPng();

      await service.importImageAsSticker(
        packIdentifier: _packId,
        imageBytes: firstImage,
      );
      final trayAfterFirst = (await dao.getPack(_packId))!.trayImagePath;

      final second = await service.importImageAsSticker(
        packIdentifier: _packId,
        imageBytes: await _rectPng(width: 300, height: 300),
      );

      expect(second.sortOrder, 1);

      final pack = await dao.getPack(_packId);
      expect(pack!.stickers, hasLength(2));
      expect(pack.trayImagePath, trayAfterFirst);
    });

    test(
      "garbage bytes throw 'unreadable_image' and persist nothing",
      () async {
        await _createEmptyPack(dao);

        await expectLater(
          service.importImageAsSticker(
            packIdentifier: _packId,
            imageBytes: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
          ),
          throwsA(
            isA<StickerImportException>()
                .having((e) => e.code, 'code', 'unreadable_image'),
          ),
        );

        final pack = await dao.getPack(_packId);
        expect(pack!.stickers, isEmpty);
      },
    );

    test(
      'a large noisy photo-like image still lands under the byte cap',
      () async {
        await _createEmptyPack(dao);

        final sticker = await service.importImageAsSticker(
          packIdentifier: _packId,
          imageBytes: await _noisyGradientPng(),
        );

        final stickerBytes = await storage.readBytes(sticker.filePath);
        final stickerInfo = _inspect(stickerBytes);
        expect(stickerInfo.format, ImageFormat.webp);
        expect(stickerInfo.width, StickerSpecs.stickerSidePx);
        expect(stickerInfo.height, StickerSpecs.stickerSidePx);
        expect(
          stickerBytes.length,
          lessThanOrEqualTo(StickerSpecs.maxStaticStickerBytes),
        );
      },
    );
  });
}
