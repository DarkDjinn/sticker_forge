// Tests for WhatsAppService: target-string mapping, install/whitelist
// queries against a mocked platform channel, addPack's response shapes and
// error mapping, buildIosPayload's pasteboard structure, and
// notifyContentChanged's error swallowing.
//
// Channel mocking follows test/features/webp_encoder_test.dart. addPack and
// buildIosPayload exercise a real AppDatabase(NativeDatabase.memory()) plus a
// temp-dir FileStorageService, following test/features/pack_report_service_test.dart.
//
// Plain test() bodies on purpose: these await real file and database I/O,
// which hangs under the fake-async clock inside testWidgets.

import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/data/database.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/data/pack_dao.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/features/whatsapp/providers.dart';
import 'package:sticker_forge/features/whatsapp/whatsapp_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.stickerforge/whatsapp');
  const packId = 'pack-1';

  late AppDatabase db;
  late PackDao dao;
  late Directory tempDir;
  late FileStorageService storage;
  late WhatsAppService service;
  final List<MethodCall> calls = [];

  void setHandler(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return handler(call);
        });
  }

  StickerPack buildPack({
    required String trayImagePath,
    required List<Sticker> stickers,
    bool isAnimated = false,
  }) {
    final now = DateTime.utc(2026, 1, 1, 12);
    return StickerPack(
      identifier: packId,
      name: 'My Pack',
      publisher: 'Me',
      trayImagePath: trayImagePath,
      isAnimated: isAnimated,
      imageDataVersion: 1,
      createdAt: now,
      updatedAt: now,
      stickers: stickers,
    );
  }

  Future<Sticker> writeSticker(
    String id, {
    required int sortOrder,
    required List<String> emojis,
    Uint8List? bytes,
  }) async {
    final filePath = await storage.saveStickerBytes(
      packId,
      id,
      bytes ?? Uint8List.fromList([1, 2, 3, id.codeUnitAt(0)]),
    );
    return Sticker(
      id: id,
      filePath: filePath,
      emojis: emojis,
      sortOrder: sortOrder,
    );
  }

  setUp(() {
    calls.clear();
    db = AppDatabase(NativeDatabase.memory());
    dao = PackDao(db);
    tempDir = Directory.systemTemp.createTempSync('whatsapp_service_test_');
    storage = FileStorageService(rootProvider: () async => tempDir);
    service = WhatsAppService(dao: dao, storage: storage, channel: channel);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('target string mapping', () {
    test('WhatsAppTarget.whatsapp maps to "whatsapp"', () async {
      setHandler((call) async => true);

      await service.isInstalled(WhatsAppTarget.whatsapp);

      expect(calls.single.arguments['target'], 'whatsapp');
    });

    test(
      'WhatsAppTarget.whatsappBusiness maps to "whatsapp_business"',
      () async {
        setHandler((call) async => true);

        await service.isInstalled(WhatsAppTarget.whatsappBusiness);

        expect(calls.single.arguments['target'], 'whatsapp_business');
      },
    );
  });

  group('isInstalled', () {
    test('true when the channel reports true', () async {
      setHandler((call) async => true);

      final result = await service.isInstalled(WhatsAppTarget.whatsapp);

      expect(result, isTrue);
      expect(calls.single.method, 'isInstalled');
    });

    test('false when the channel reports false', () async {
      setHandler((call) async => false);

      final result = await service.isInstalled(WhatsAppTarget.whatsapp);

      expect(result, isFalse);
    });

    test('false when the channel is missing (no plugin registered)', () async {
      // No handler set: invoking hits MissingPluginException.
      final result = await service.isInstalled(WhatsAppTarget.whatsapp);

      expect(result, isFalse);
    });

    test('false when the channel returns null', () async {
      setHandler((call) async => null);

      final result = await service.isInstalled(WhatsAppTarget.whatsapp);

      expect(result, isFalse);
    });
  });

  group('isPackWhitelisted', () {
    test('true when the channel reports true', () async {
      setHandler((call) async => true);

      final result = await service.isPackWhitelisted(
        'id-1',
        WhatsAppTarget.whatsapp,
      );

      expect(result, isTrue);
      expect(calls.single.method, 'isPackWhitelisted');
      expect(calls.single.arguments['identifier'], 'id-1');
    });

    test('false when the channel reports false', () async {
      setHandler((call) async => false);

      final result = await service.isPackWhitelisted(
        'id-1',
        WhatsAppTarget.whatsapp,
      );

      expect(result, isFalse);
    });

    test('null on PlatformException (query failed)', () async {
      setHandler(
        (call) async =>
            throw PlatformException(code: 'bridge_error', message: 'boom'),
      );

      final result = await service.isPackWhitelisted(
        'id-1',
        WhatsAppTarget.whatsapp,
      );

      expect(result, isNull);
    });

    test('null when the channel is missing', () async {
      final result = await service.isPackWhitelisted(
        'id-1',
        WhatsAppTarget.whatsapp,
      );

      expect(result, isNull);
    });
  });

  group('addPack', () {
    test('added: returns AddPackStatus.added', () async {
      await dao.createPack(buildPack(trayImagePath: '', stickers: const []));
      setHandler((call) async => {'status': 'added'});

      final result = await service.addPack(packId, WhatsAppTarget.whatsapp);

      expect(result.status, AddPackStatus.added);
      expect(result.message, isNull);
      final args = calls.single.arguments as Map;
      expect(args['identifier'], packId);
      expect(args['name'], 'My Pack');
      expect(args['target'], 'whatsapp');
      expect(args.containsKey('payload'), isFalse);
    });

    test('cancelled: carries WhatsApp\'s message through', () async {
      await dao.createPack(buildPack(trayImagePath: '', stickers: const []));
      setHandler(
        (call) async => {'status': 'cancelled', 'message': 'user backed out'},
      );

      final result = await service.addPack(packId, WhatsAppTarget.whatsapp);

      expect(result.status, AddPackStatus.cancelled);
      expect(result.message, 'user backed out');
    });

    test(
      'error status: throws WhatsAppException(bridge_error, message)',
      () async {
        await dao.createPack(buildPack(trayImagePath: '', stickers: const []));
        setHandler(
          (call) async => {'status': 'error', 'message': 'validation failed'},
        );

        await expectLater(
          service.addPack(packId, WhatsAppTarget.whatsapp),
          throwsA(
            isA<WhatsAppException>()
                .having((e) => e.code, 'code', 'bridge_error')
                .having((e) => e.message, 'message', 'validation failed'),
          ),
        );
      },
    );

    test(
      'error status without message: falls back to the frozen copy',
      () async {
        await dao.createPack(buildPack(trayImagePath: '', stickers: const []));
        setHandler((call) async => {'status': 'error'});

        await expectLater(
          service.addPack(packId, WhatsAppTarget.whatsapp),
          throwsA(
            isA<WhatsAppException>().having(
              (e) => e.message,
              'message',
              "Couldn't hand the pack to WhatsApp — try again",
            ),
          ),
        );
      },
    );

    test(
      'PlatformException with a frozen code passes the code through',
      () async {
        await dao.createPack(buildPack(trayImagePath: '', stickers: const []));
        setHandler(
          (call) async => throw PlatformException(
            code: 'activity_not_found',
            message: 'no whatsapp activity',
          ),
        );

        await expectLater(
          service.addPack(packId, WhatsAppTarget.whatsapp),
          throwsA(
            isA<WhatsAppException>()
                .having((e) => e.code, 'code', 'activity_not_found')
                .having((e) => e.message, 'message', 'no whatsapp activity'),
          ),
        );
      },
    );

    test('PlatformException bad_args passes the code through', () async {
      await dao.createPack(buildPack(trayImagePath: '', stickers: const []));
      setHandler(
        (call) async => throw PlatformException(code: 'bad_args', message: 'x'),
      );

      await expectLater(
        service.addPack(packId, WhatsAppTarget.whatsapp),
        throwsA(
          isA<WhatsAppException>()
              .having((e) => e.code, 'code', 'bad_args')
              .having((e) => e.message, 'message', 'x'),
        ),
      );
    });

    test(
      'PlatformException with an unknown code maps to bridge_error',
      () async {
        await dao.createPack(buildPack(trayImagePath: '', stickers: const []));
        setHandler(
          (call) async => throw PlatformException(
            code: 'weird_native_code',
            message: 'huh',
          ),
        );

        await expectLater(
          service.addPack(packId, WhatsAppTarget.whatsapp),
          throwsA(
            isA<WhatsAppException>()
                .having((e) => e.code, 'code', 'bridge_error')
                .having((e) => e.message, 'message', 'huh'),
          ),
        );
      },
    );

    test('MissingPluginException maps to not_installed', () async {
      await dao.createPack(buildPack(trayImagePath: '', stickers: const []));
      // No handler set: invoking hits MissingPluginException.

      await expectLater(
        service.addPack(packId, WhatsAppTarget.whatsapp),
        throwsA(
          isA<WhatsAppException>()
              .having((e) => e.code, 'code', 'not_installed')
              .having(
                (e) => e.message,
                'message',
                "WhatsApp isn't available on this device",
              ),
        ),
      );
    });

    test('missing pack throws bridge_error without touching the channel', () async {
      setHandler((call) async => {'status': 'added'});

      await expectLater(
        service.addPack('does-not-exist', WhatsAppTarget.whatsapp),
        throwsA(
          isA<WhatsAppException>()
              .having((e) => e.code, 'code', 'bridge_error')
              .having(
                (e) => e.message,
                'message',
                "That pack isn't there anymore — go back and pick another pack",
              ),
        ),
      );
      expect(calls, isEmpty);
    });
  });

  group('buildIosPayload', () {
    test(
      'builds the pasteboard structure with base64-round-tripped bytes',
      () async {
        final trayBytes = Uint8List.fromList([10, 20, 30, 40]);
        final stickerABytes = Uint8List.fromList([1, 2, 3]);
        final stickerBBytes = Uint8List.fromList([4, 5, 6, 7]);
        final trayPath = await storage.saveTrayBytes(packId, trayBytes);
        final stickerA = await writeSticker(
          'a',
          sortOrder: 0,
          emojis: const ['🙂'],
          bytes: stickerABytes,
        );
        final stickerB = await writeSticker(
          'b',
          sortOrder: 1,
          emojis: const ['😀', '🎉'],
          bytes: stickerBBytes,
        );
        final pack = buildPack(
          trayImagePath: trayPath,
          stickers: [stickerA, stickerB],
        );

        final payload = await service.buildIosPayload(pack);

        expect(payload['identifier'], packId);
        expect(payload['name'], 'My Pack');
        expect(payload['publisher'], 'Me');
        expect(payload['tray_image'], base64Encode(trayBytes));

        final stickers = payload['stickers'] as List;
        expect(stickers, hasLength(2));
        expect(stickers[0], {
          'image_data': base64Encode(stickerABytes),
          'emojis': const ['🙂'],
          'accessibility_text': '',
        });
        expect(stickers[1], {
          'image_data': base64Encode(stickerBBytes),
          'emojis': const ['😀', '🎉'],
          'accessibility_text': '',
        });

        // Round-trip sanity: decoding the base64 gets the original bytes back.
        expect(base64Decode(payload['tray_image'] as String), trayBytes);
        expect(payload['animated_sticker_pack'], isFalse);
      },
    );

    test('animated pack sets animated_sticker_pack to true', () async {
      final trayBytes = Uint8List.fromList([10, 20]);
      final trayPath = await storage.saveTrayBytes(packId, trayBytes);
      final pack = buildPack(
        trayImagePath: trayPath,
        stickers: const [],
        isAnimated: true,
      );

      final payload = await service.buildIosPayload(pack);

      expect(payload['animated_sticker_pack'], isTrue);
    });

    test('static pack sets animated_sticker_pack to false', () async {
      final trayBytes = Uint8List.fromList([10, 20]);
      final trayPath = await storage.saveTrayBytes(packId, trayBytes);
      final pack = buildPack(
        trayImagePath: trayPath,
        stickers: const [],
        isAnimated: false,
      );

      final payload = await service.buildIosPayload(pack);

      expect(payload['animated_sticker_pack'], isFalse);
    });

    test('a missing file throws the frozen read-failure message', () async {
      final pack = buildPack(
        trayImagePath: '${tempDir.path}/nope.webp',
        stickers: const [],
      );

      await expectLater(
        service.buildIosPayload(pack),
        throwsA(
          isA<WhatsAppException>()
              .having((e) => e.code, 'code', 'bridge_error')
              .having(
                (e) => e.message,
                'message',
                "Couldn't read this pack's images — re-add the stickers and try again",
              ),
        ),
      );
    });
  });

  group('notifyContentChanged', () {
    test('invokes the channel method with no arguments', () async {
      setHandler((call) async => null);

      await service.notifyContentChanged();

      expect(calls.single.method, 'notifyContentChanged');
    });

    test('swallows MissingPluginException (no channel)', () async {
      // No handler set: invoking hits MissingPluginException.
      await expectLater(service.notifyContentChanged(), completes);
    });

    test('swallows PlatformException from the native side', () async {
      setHandler(
        (call) async =>
            throw PlatformException(code: 'bridge_error', message: 'boom'),
      );

      await expectLater(service.notifyContentChanged(), completes);
    });
  });
}
