// Tests for StickerImportService: decode -> contain-fit -> encode -> save ->
// DB, plus the failure codes and the auto-generated tray.
//
// The platform encoder is mocked, so no real WebP encoding happens: the
// handler echoes back a synthetic VP8X file at the requested dimensions (same
// byte-building technique as test/domain/asset_inspector_test.dart) and every
// call is recorded so the RGBA the service produced can be asserted on.
//
// Plain test() bodies on purpose: these await real file and database I/O,
// which hangs under the fake-async clock inside testWidgets.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/export/sticker_import_service.dart';
import 'package:sticker_forge/features/export/webp_encoder.dart';

// --- Synthetic WebP builders (duplicated from asset_inspector_test.dart) ---

List<int> _le24(int value) => [
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
];

List<int> _le32(int value) => [
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 24) & 0xFF,
];

Uint8List _riffFile(String tag, List<int> payload) {
  final paddedPayload = List<int>.from(payload);
  if (paddedPayload.length.isOdd) {
    paddedPayload.add(0);
  }
  final content = <int>[
    ...'WEBP'.codeUnits,
    ...tag.codeUnits,
    ..._le32(payload.length),
    ...paddedPayload,
  ];
  return Uint8List.fromList([
    ...'RIFF'.codeUnits,
    ..._le32(content.length),
    ...content,
  ]);
}

Uint8List _buildVp8x({
  required int width,
  required int height,
  bool alpha = true,
}) {
  final payload = <int>[
    alpha ? 0x10 : 0,
    0, 0, 0, // reserved
    ..._le24(width - 1),
    ..._le24(height - 1),
  ];
  return _riffFile('VP8X', payload);
}

// --- Test image sources ---

/// Renders a fully opaque red rectangle and returns it as PNG bytes, so the
/// service gets a real image in a format dart:ui decodes.
Future<Uint8List> _opaquePng({required int width, required int height}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
}

/// Alpha byte of the pixel at ([x], [y]) in a tightly packed RGBA buffer.
int _alphaAt(
  Uint8List rgba, {
  required int x,
  required int y,
  required int side,
}) {
  return rgba[(y * side + x) * 4 + 3];
}

int _redAt(
  Uint8List rgba, {
  required int x,
  required int y,
  required int side,
}) {
  return rgba[(y * side + x) * 4];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(WebPEncoder.channelName);
  const packId = 'pack-1';

  late AppDatabase db;
  late PackDao dao;
  late Directory tempDir;
  late FileStorageService storage;
  late StickerImportService service;
  late List<MethodCall> encodeCalls;

  /// Installs a channel handler; [respond] maps a recorded call to the bytes
  /// the fake encoder returns.
  void setEncoderResponse(Uint8List Function(MethodCall call) respond) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          encodeCalls.add(call);
          return respond(call);
        });
  }

  /// The default fake encoder: a valid WebP at exactly the requested size, so
  /// the encoder's own verification step passes.
  void setValidEncoderResponse() {
    setEncoderResponse((call) {
      final args = call.arguments as Map;
      return _buildVp8x(
        width: args['width'] as int,
        height: args['height'] as int,
      );
    });
  }

  MethodCall callForSide(int side) {
    return encodeCalls.firstWhere(
      (call) => (call.arguments as Map)['width'] == side,
    );
  }

  Uint8List rgbaSentForSide(int side) {
    return (callForSide(side).arguments as Map)['rgba'] as Uint8List;
  }

  Future<void> createPack({
    String identifier = packId,
    String trayImagePath = '',
    bool isAnimated = false,
    List<Sticker> stickers = const [],
  }) {
    final now = DateTime.utc(2026, 1, 1, 12);
    return dao.createPack(
      StickerPack(
        identifier: identifier,
        name: 'My Pack',
        publisher: 'Me',
        trayImagePath: trayImagePath,
        isAnimated: isAnimated,
        imageDataVersion: 1,
        createdAt: now,
        updatedAt: now,
        stickers: stickers,
      ),
    );
  }

  setUp(() {
    encodeCalls = [];
    db = AppDatabase(NativeDatabase.memory());
    dao = PackDao(db);
    tempDir = Directory.systemTemp.createTempSync('sticker_import_test_');
    storage = FileStorageService(rootProvider: () async => tempDir);
    service = StickerImportService(
      encoder: WebPEncoder(channel: channel),
      storage: storage,
      dao: dao,
    );
    setValidEncoderResponse();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('importImageAsSticker happy path', () {
    test('persists a 512x512 sticker and auto-generates the tray', () async {
      await createPack();

      final sticker = await service.importImageAsSticker(
        packIdentifier: packId,
        imageBytes: await _opaquePng(width: 64, height: 64),
      );

      expect(sticker.sortOrder, 0);
      expect(sticker.emojis, ['🙂']);
      expect(sticker.accessibilityText, isNull);
      expect(sticker.projectJson, isNull);
      expect(File(sticker.filePath).existsSync(), isTrue);

      final pack = await dao.getPack(packId);
      expect(pack!.stickers, hasLength(1));
      expect(pack.stickers.single.id, sticker.id);
      expect(pack.stickers.single.filePath, sticker.filePath);
      expect(pack.stickers.single.sortOrder, 0);

      // Created at 1, +1 for upsertSticker, +1 for the tray path update.
      expect(pack.imageDataVersion, 3);
      expect(pack.trayImagePath, isNotEmpty);
      expect(File(pack.trayImagePath).existsSync(), isTrue);
    });

    test(
      'encodes the sticker at 512 and the tray at 96 with the spec caps',
      () async {
        await createPack();

        await service.importImageAsSticker(
          packIdentifier: packId,
          imageBytes: await _opaquePng(width: 64, height: 64),
        );

        final sides = encodeCalls
            .map((call) => (call.arguments as Map)['width'] as int)
            .toSet();
        expect(sides, {StickerSpecs.stickerSidePx, StickerSpecs.traySidePx});

        for (final call in encodeCalls) {
          final args = call.arguments as Map;
          expect(call.method, WebPEncoder.encodeMethod);
          expect(args['height'], args['width']);
          final side = args['width'] as int;
          expect((args['rgba'] as Uint8List).length, side * side * 4);
        }
      },
    );

    test(
      'second import appends at sortOrder 1 and keeps the existing tray',
      () async {
        await createPack();
        final png = await _opaquePng(width: 64, height: 64);

        final first = await service.importImageAsSticker(
          packIdentifier: packId,
          imageBytes: png,
        );
        final trayAfterFirst = (await dao.getPack(packId))!.trayImagePath;
        encodeCalls.clear();

        final second = await service.importImageAsSticker(
          packIdentifier: packId,
          imageBytes: png,
        );

        expect(second.sortOrder, 1);
        expect(second.id, isNot(first.id));
        expect(second.filePath, isNot(first.filePath));

        final pack = await dao.getPack(packId);
        expect(pack!.stickers, hasLength(2));
        expect(pack.trayImagePath, trayAfterFirst);
        // Only the sticker upsert bumps the version the second time around.
        expect(pack.imageDataVersion, 4);
        expect(
          encodeCalls.map((call) => (call.arguments as Map)['width']).toList(),
          [StickerSpecs.stickerSidePx],
        );
      },
    );

    test(
      'autoGenerateTrayIfMissing: false leaves the tray untouched',
      () async {
        await createPack();

        await service.importImageAsSticker(
          packIdentifier: packId,
          imageBytes: await _opaquePng(width: 64, height: 64),
          autoGenerateTrayIfMissing: false,
        );

        final pack = await dao.getPack(packId);
        expect(pack!.trayImagePath, isEmpty);
        expect(pack.imageDataVersion, 2);
        expect(
          Directory('${tempDir.path}/packs/$packId')
              .listSync()
              .where((entry) => entry.path.contains('tray')),
          isEmpty,
        );
        expect(
          encodeCalls.map((call) => (call.arguments as Map)['width']).toList(),
          [StickerSpecs.stickerSidePx],
        );
      },
    );
  });

  group('contain-fit', () {
    test(
      'letterboxes a 100x50 source: transparent bands, opaque center',
      () async {
        await createPack();

        await service.importImageAsSticker(
          packIdentifier: packId,
          imageBytes: await _opaquePng(width: 100, height: 50),
        );

        const side = StickerSpecs.stickerSidePx;
        final rgba = rgbaSentForSide(side);
        expect(rgba.length, side * side * 4);

        // Scale is 512/100, so the drawn image is 512x256 centered vertically:
        // rows 0..127 and 384..511 stay transparent.
        for (final y in [2, 40, 100, 120]) {
          expect(
            _alphaAt(rgba, x: side ~/ 2, y: y, side: side),
            0,
            reason: 'top letterbox row $y should be transparent',
          );
        }
        for (final y in [392, 450, 509]) {
          expect(
            _alphaAt(rgba, x: side ~/ 2, y: y, side: side),
            0,
            reason: 'bottom letterbox row $y should be transparent',
          );
        }
        for (final x in [4, 256, 507]) {
          expect(
            _alphaAt(rgba, x: x, y: side ~/ 2, side: side),
            255,
            reason: 'row through the center should be opaque at x=$x',
          );
          expect(
            _redAt(rgba, x: x, y: side ~/ 2, side: side),
            greaterThan(200),
            reason: 'the source is red, so the center band should be red',
          );
        }
      },
    );

    test('a square source fills the canvas edge to edge', () async {
      await createPack();

      await service.importImageAsSticker(
        packIdentifier: packId,
        imageBytes: await _opaquePng(width: 40, height: 40),
      );

      const side = StickerSpecs.stickerSidePx;
      final rgba = rgbaSentForSide(side);
      for (final point in [
        [4, 4],
        [256, 256],
        [507, 507],
      ]) {
        expect(
          _alphaAt(rgba, x: point[0], y: point[1], side: side),
          255,
          reason: 'square sources need no letterbox',
        );
      }
    });

    test('the tray is rendered from the same image at 96x96', () async {
      await createPack();

      await service.importImageAsSticker(
        packIdentifier: packId,
        imageBytes: await _opaquePng(width: 100, height: 50),
      );

      const side = StickerSpecs.traySidePx;
      final rgba = rgbaSentForSide(side);
      expect(rgba.length, side * side * 4);
      expect(_alphaAt(rgba, x: side ~/ 2, y: 2, side: side), 0);
      expect(_alphaAt(rgba, x: side ~/ 2, y: side ~/ 2, side: side), 255);
    });
  });

  group('failures', () {
    test(
      "garbage bytes throw 'unreadable_image' and persist nothing",
      () async {
        await createPack();

        await expectLater(
          service.importImageAsSticker(
            packIdentifier: packId,
            imageBytes: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
          ),
          throwsA(
            isA<StickerImportException>().having(
              (e) => e.code,
              'code',
              'unreadable_image',
            ),
          ),
        );

        final pack = await dao.getPack(packId);
        expect(pack!.stickers, isEmpty);
        expect(pack.imageDataVersion, 1);
        expect(encodeCalls, isEmpty);
      },
    );

    test("empty bytes throw 'unreadable_image'", () async {
      await createPack();

      await expectLater(
        service.importImageAsSticker(
          packIdentifier: packId,
          imageBytes: Uint8List(0),
        ),
        throwsA(
          isA<StickerImportException>().having(
            (e) => e.code,
            'code',
            'unreadable_image',
          ),
        ),
      );
    });

    test("an unknown pack throws 'pack_missing' before decoding", () async {
      await expectLater(
        service.importImageAsSticker(
          packIdentifier: 'does-not-exist',
          imageBytes: await _opaquePng(width: 64, height: 64),
        ),
        throwsA(
          isA<StickerImportException>().having(
            (e) => e.code,
            'code',
            'pack_missing',
          ),
        ),
      );
      expect(encodeCalls, isEmpty);
    });

    test("a pack holding 30 stickers throws 'pack_full'", () async {
      await createPack();
      for (var index = 0; index < StickerSpecs.maxStickersPerPack; index++) {
        await dao.upsertSticker(
          packId,
          Sticker(
            id: 'existing-$index',
            filePath: '/tmp/existing-$index.webp',
            emojis: const ['🙂'],
            sortOrder: index,
          ),
        );
      }

      await expectLater(
        service.importImageAsSticker(
          packIdentifier: packId,
          imageBytes: await _opaquePng(width: 64, height: 64),
        ),
        throwsA(
          isA<StickerImportException>()
              .having((e) => e.code, 'code', 'pack_full')
              .having(
                (e) => e.message,
                'message',
                'This pack is full — remove a sticker to add another',
              ),
        ),
      );
      expect(encodeCalls, isEmpty);
      expect((await dao.getPack(packId))!.stickers, hasLength(30));
    });

    test(
      "an oversized encode at every quality passes 'too_large' through",
      () async {
        await createPack();
        final oversized = Uint8List(StickerSpecs.maxStaticStickerBytes + 1);
        setEncoderResponse((call) => oversized);

        await expectLater(
          service.importImageAsSticker(
            packIdentifier: packId,
            imageBytes: await _opaquePng(width: 64, height: 64),
          ),
          throwsA(
            isA<StickerImportException>().having(
              (e) => e.code,
              'code',
              'too_large',
            ),
          ),
        );

        expect(encodeCalls, hasLength(WebPEncoder.defaultQualityLadder.length));
        final pack = await dao.getPack(packId);
        expect(pack!.stickers, isEmpty);
        expect(pack.imageDataVersion, 1);
      },
    );

    test("a wrong-sized encode passes 'verify_failed' through", () async {
      await createPack();
      setEncoderResponse((call) => _buildVp8x(width: 256, height: 256));

      await expectLater(
        service.importImageAsSticker(
          packIdentifier: packId,
          imageBytes: await _opaquePng(width: 64, height: 64),
        ),
        throwsA(
          isA<StickerImportException>().having(
            (e) => e.code,
            'code',
            'verify_failed',
          ),
        ),
      );
      expect((await dao.getPack(packId))!.stickers, isEmpty);
    });

    test('a tray-only encode failure throws before any sticker file or row '
        'exists', () async {
      await createPack();
      // Succeeds at the sticker size, but the tray-sized encode is always
      // oversized — this only distinguishes the fixed ordering (tray
      // encoded first) from the old one (sticker persisted first).
      setEncoderResponse((call) {
        final args = call.arguments as Map;
        final width = args['width'] as int;
        if (width == StickerSpecs.traySidePx) {
          return Uint8List(StickerSpecs.maxTrayBytes + 1);
        }
        return _buildVp8x(width: width, height: args['height'] as int);
      });

      await expectLater(
        service.importImageAsSticker(
          packIdentifier: packId,
          imageBytes: await _opaquePng(width: 64, height: 64),
        ),
        throwsA(
          isA<StickerImportException>().having(
            (e) => e.code,
            'code',
            'too_large',
          ),
        ),
      );

      final pack = await dao.getPack(packId);
      expect(pack!.stickers, isEmpty);
      expect(pack.trayImagePath, isEmpty);
      expect(pack.imageDataVersion, 1);
      // No pack directory was ever created — the tray failed before the
      // sticker file, the sticker row, or the tray file were written.
      expect(Directory('${tempDir.path}/packs/$packId').existsSync(), isFalse);
      // Only the tray-sized encode ran; the sticker-sized encode never
      // started because the tray — the failure-prone step — goes first.
      expect(
        encodeCalls.map((call) => (call.arguments as Map)['width']).toSet(),
        {StickerSpecs.traySidePx},
      );
    });

    test(
      "an animated pack throws 'pack_is_animated' before decoding",
      () async {
        await createPack(isAnimated: true);

        await expectLater(
          service.importImageAsSticker(
            packIdentifier: packId,
            imageBytes: await _opaquePng(width: 64, height: 64),
          ),
          throwsA(
            isA<StickerImportException>()
                .having((e) => e.code, 'code', 'pack_is_animated')
                .having(
                  (e) => e.message,
                  'message',
                  'This pack holds animated stickers — still images need a '
                      'still pack',
                ),
          ),
        );
        expect(encodeCalls, isEmpty);
        expect((await dao.getPack(packId))!.stickers, isEmpty);
      },
    );
  });

  group('generateTrayFromImage', () {
    test(
      'writes a 96x96 tray and returns its path without touching the pack',
      () async {
        await createPack();

        final path = await service.generateTrayFromImage(
          packIdentifier: packId,
          imageBytes: await _opaquePng(width: 64, height: 64),
        );

        expect(path.endsWith('tray.webp'), isTrue);
        expect(File(path).existsSync(), isTrue);
        expect(
          encodeCalls.map((call) => (call.arguments as Map)['width']).toList(),
          [StickerSpecs.traySidePx],
        );

        final pack = await dao.getPack(packId);
        expect(pack!.trayImagePath, isEmpty);
        expect(pack.imageDataVersion, 1);
      },
    );

    test("garbage bytes throw 'unreadable_image'", () async {
      await expectLater(
        service.generateTrayFromImage(
          packIdentifier: packId,
          imageBytes: Uint8List.fromList([9, 9, 9]),
        ),
        throwsA(
          isA<StickerImportException>().having(
            (e) => e.code,
            'code',
            'unreadable_image',
          ),
        ),
      );
    });
  });
}
