// Tests for PackReportService.audit: reading the tray and sticker files from
// disk, inspecting them, and folding the result into a ValidationReport.
//
// Files are real files in a temp directory, written from synthetic WebP bytes
// (same byte-building technique as test/domain/asset_inspector_test.dart), so
// nothing here depends on a platform encoder.
//
// Plain test() bodies on purpose: these await real file I/O, which hangs under
// the fake-async clock inside testWidgets.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/data/file_storage_service.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/pack_validator.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';
import 'package:sticker_forge/features/export/pack_report_service.dart';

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

Uint8List _riffFile(String tag, List<int> payload, {int trailingPadBytes = 0}) {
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
    // Bytes past the first chunk do not change what the inspector parses, but
    // they do change the file size it reports.
    ...List<int>.filled(trailingPadBytes, 0),
  ]);
}

Uint8List _buildVp8x({
  required int width,
  required int height,
  bool alpha = true,
  bool animation = false,
  int trailingPadBytes = 0,
}) {
  final flags = (alpha ? 0x10 : 0) | (animation ? 0x02 : 0);
  final payload = <int>[
    flags,
    0, 0, 0, // reserved
    ..._le24(width - 1),
    ..._le24(height - 1),
  ];
  return _riffFile('VP8X', payload, trailingPadBytes: trailingPadBytes);
}

Uint8List _validStickerBytes({bool alpha = true}) =>
    _buildVp8x(width: StickerSpecs.stickerSidePx, height: StickerSpecs.stickerSidePx, alpha: alpha);

Uint8List _validTrayBytes() =>
    _buildVp8x(width: StickerSpecs.traySidePx, height: StickerSpecs.traySidePx);

void main() {
  const packId = 'pack-1';

  late Directory tempDir;
  late FileStorageService storage;
  late PackReportService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('pack_report_test_');
    storage = FileStorageService(rootProvider: () async => tempDir);
    service = PackReportService(storage: storage);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  StickerPack buildPack({
    required String trayImagePath,
    required List<Sticker> stickers,
  }) {
    final now = DateTime.utc(2026, 1, 1, 12);
    return StickerPack(
      identifier: packId,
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

  Future<Sticker> writeSticker(
    String id, {
    required int sortOrder,
    Uint8List? bytes,
  }) async {
    final filePath = await storage.saveStickerBytes(
      packId,
      id,
      bytes ?? _validStickerBytes(),
    );
    return Sticker(
      id: id,
      filePath: filePath,
      emojis: const ['🙂'],
      sortOrder: sortOrder,
    );
  }

  /// Three valid stickers plus a valid tray: the minimum installable pack.
  Future<StickerPack> writeInstallablePack() async {
    final stickers = [
      await writeSticker('a', sortOrder: 0),
      await writeSticker('b', sortOrder: 1),
      await writeSticker('c', sortOrder: 2),
    ];
    final trayPath = await storage.saveTrayBytes(packId, _validTrayBytes());
    return buildPack(trayImagePath: trayPath, stickers: stickers);
  }

  List<ValidationCode> codesOf(ValidationReport report) =>
      report.issues.map((issue) => issue.code).toList();

  group('valid pack', () {
    test('a spec-compliant pack is installable with no issues at all', () async {
      final report = await service.audit(await writeInstallablePack());

      expect(report.issues, isEmpty);
      expect(report.isInstallable, isTrue);
    });

    test('a sticker without alpha stays installable with a warning', () async {
      final pack = await writeInstallablePack();
      final opaque = await writeSticker(
        'd',
        sortOrder: 3,
        bytes: _validStickerBytes(alpha: false),
      );

      final report = await service.audit(
        buildPack(
          trayImagePath: pack.trayImagePath,
          stickers: [...pack.stickers, opaque],
        ),
      );

      expect(report.isInstallable, isTrue);
      expect(codesOf(report), [ValidationCode.stickerNoTransparency]);
      expect(report.warnings.single.stickerId, 'd');
    });
  });

  group('tray problems', () {
    test('a tray path pointing at nothing reports trayMissing', () async {
      final pack = await writeInstallablePack();
      File(pack.trayImagePath).deleteSync();

      final report = await service.audit(pack);

      expect(codesOf(report), contains(ValidationCode.trayMissing));
      expect(report.isInstallable, isFalse);
    });

    test('an empty tray path reports trayMissing without reading anything', () async {
      final pack = await writeInstallablePack();

      final report = await service.audit(
        buildPack(trayImagePath: '', stickers: pack.stickers),
      );

      expect(codesOf(report), [ValidationCode.trayMissing]);
    });

    test('unparseable tray bytes report trayMissing, not an exception', () async {
      final pack = await writeInstallablePack();
      File(pack.trayImagePath).writeAsBytesSync(
        Uint8List.fromList([7, 7, 7, 7, 7, 7, 7, 7]),
      );

      final report = await service.audit(pack);

      expect(codesOf(report), [ValidationCode.trayMissing]);
    });

    test('a tray over the size cap reports trayTooLarge', () async {
      final stickers = [
        await writeSticker('a', sortOrder: 0),
        await writeSticker('b', sortOrder: 1),
        await writeSticker('c', sortOrder: 2),
      ];
      final trayPath = await storage.saveTrayBytes(
        packId,
        _buildVp8x(
          width: StickerSpecs.traySidePx,
          height: StickerSpecs.traySidePx,
          trailingPadBytes: StickerSpecs.maxTrayBytes + 1,
        ),
      );

      final report = await service.audit(
        buildPack(trayImagePath: trayPath, stickers: stickers),
      );

      expect(codesOf(report), [ValidationCode.trayTooLarge]);
    });
  });

  group('sticker problems', () {
    test('a garbage sticker file reports stickerFileMissing for that sticker', () async {
      final pack = await writeInstallablePack();
      File(pack.stickers[1].filePath).writeAsBytesSync(
        Uint8List.fromList([1, 2, 3, 4, 5]),
      );

      final report = await service.audit(pack);

      expect(codesOf(report), [ValidationCode.stickerFileMissing]);
      expect(report.errors.single.stickerId, 'b');
      expect(report.issuesFor('a'), isEmpty);
      expect(report.issuesFor('c'), isEmpty);
      expect(report.isInstallable, isFalse);
    });

    test('a deleted sticker file reports stickerFileMissing', () async {
      final pack = await writeInstallablePack();
      File(pack.stickers.first.filePath).deleteSync();

      final report = await service.audit(pack);

      expect(codesOf(report), [ValidationCode.stickerFileMissing]);
      expect(report.errors.single.stickerId, 'a');
    });

    test('a wrong-sized sticker file reports stickerWrongDimensions', () async {
      final pack = await writeInstallablePack();
      File(pack.stickers.last.filePath).writeAsBytesSync(
        _buildVp8x(width: 256, height: 256),
      );

      final report = await service.audit(pack);

      expect(codesOf(report), [ValidationCode.stickerWrongDimensions]);
      expect(report.errors.single.stickerId, 'c');
    });

    test('an animated sticker file in a static pack reports the mismatch', () async {
      final pack = await writeInstallablePack();
      File(pack.stickers.first.filePath).writeAsBytesSync(
        _buildVp8x(
          width: StickerSpecs.stickerSidePx,
          height: StickerSpecs.stickerSidePx,
          animation: true,
        ),
      );

      final report = await service.audit(pack);

      expect(
        codesOf(report),
        containsAll([
          ValidationCode.mixedAnimation,
          ValidationCode.stickerAnimationMismatch,
        ]),
      );
    });
  });

  group('never throws', () {
    test('a pack whose every file is broken still returns a report', () async {
      final report = await service.audit(
        buildPack(
          trayImagePath: '${tempDir.path}/packs/$packId/tray.webp',
          stickers: [
            Sticker(
              id: 'a',
              filePath: '${tempDir.path}/nope-a.webp',
              emojis: const ['🙂'],
              sortOrder: 0,
            ),
            Sticker(
              id: 'b',
              filePath: '${tempDir.path}/nope-b.webp',
              emojis: const ['🙂'],
              sortOrder: 1,
            ),
          ],
        ),
      );

      expect(
        codesOf(report),
        containsAll([
          ValidationCode.tooFewStickers,
          ValidationCode.trayMissing,
          ValidationCode.stickerFileMissing,
        ]),
      );
      expect(
        report.issues
            .where((i) => i.code == ValidationCode.stickerFileMissing)
            .length,
        2,
      );
      expect(report.isInstallable, isFalse);
    });

    test('an empty pack reports the pack-level gaps only', () async {
      final report = await service.audit(
        buildPack(trayImagePath: '', stickers: const []),
      );

      expect(codesOf(report), [
        ValidationCode.tooFewStickers,
        ValidationCode.trayMissing,
      ]);
    });
  });
}
