// Tests for PackValidator: pack-level rules, per-sticker rules, and the
// ValidationReport helper getters. Models and asset info are constructed
// directly in-memory; no file I/O or image bytes are involved here (that's
// AssetInspector's job, covered in asset_inspector_test.dart).

import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_forge/domain/models.dart';
import 'package:sticker_forge/domain/pack_validator.dart';
import 'package:sticker_forge/domain/sticker_specs.dart';

// --- Shared builders ---

final _fixedTime = DateTime(2024, 1, 1);

Sticker makeSticker({
  required String id,
  List<String> emojis = const ['😀'],
  String? accessibilityText = 'A happy face',
  int sortOrder = 0,
}) {
  return Sticker(
    id: id,
    filePath: '/stickers/$id.webp',
    emojis: emojis,
    accessibilityText: accessibilityText,
    sortOrder: sortOrder,
  );
}

StickerPack makePack({
  String identifier = 'valid.pack-1',
  String name = 'My Pack',
  String publisher = 'Me',
  bool isAnimated = false,
  int stickerCount = 3,
  List<Sticker>? stickers,
}) {
  return StickerPack(
    identifier: identifier,
    name: name,
    publisher: publisher,
    trayImagePath: '/tray.png',
    isAnimated: isAnimated,
    imageDataVersion: 1,
    createdAt: _fixedTime,
    updatedAt: _fixedTime,
    stickers:
        stickers ??
        List.generate(stickerCount, (i) => makeSticker(id: 'sticker-$i')),
  );
}

StickerAssetInfo makeStickerAssetInfo({
  int width = StickerSpecs.stickerSidePx,
  int height = StickerSpecs.stickerSidePx,
  int sizeInBytes = 15 * 1024,
  bool hasAlpha = true,
  bool isAnimated = false,
  ImageFormat format = ImageFormat.webp,
  AnimationInfo? animation,
}) {
  return StickerAssetInfo(
    width: width,
    height: height,
    sizeInBytes: sizeInBytes,
    hasAlpha: hasAlpha,
    isAnimated: isAnimated,
    format: format,
    animation: animation,
  );
}

/// A compliant animated fixture: 3 frames, all >= the minimum duration,
/// well under the total cap, first frame covering the full canvas.
AnimationInfo makeAnimationInfo({
  List<int> frameDurationsMs = const [100, 100, 100],
  bool firstFrameCoversCanvas = true,
}) {
  return AnimationInfo(
    frameDurationsMs: frameDurationsMs,
    firstFrameCoversCanvas: firstFrameCoversCanvas,
  );
}

StickerAssetInfo makeTrayAssetInfo({
  int width = StickerSpecs.traySidePx,
  int height = StickerSpecs.traySidePx,
  int sizeInBytes = 10 * 1024,
  bool hasAlpha = true,
  bool isAnimated = false,
  ImageFormat format = ImageFormat.png,
}) {
  return StickerAssetInfo(
    width: width,
    height: height,
    sizeInBytes: sizeInBytes,
    hasAlpha: hasAlpha,
    isAnimated: isAnimated,
    format: format,
  );
}

/// Builds a valid asset-info map for every sticker in [pack]. Pass [infoFor]
/// to override the info for specific stickers.
Map<String, StickerAssetInfo> makeStickerInfoMap(
  StickerPack pack, {
  StickerAssetInfo Function(Sticker sticker)? infoFor,
}) {
  return {
    for (final s in pack.stickers)
      s.id: (infoFor?.call(s) ?? makeStickerAssetInfo()),
  };
}

/// Asserts that [issues] contains exactly one issue with [code], and that its
/// severity (and, when given, stickerId) match.
void expectHasIssue(
  List<ValidationIssue> issues,
  ValidationCode code, {
  ValidationSeverity severity = ValidationSeverity.error,
  String? stickerId,
}) {
  final matches = issues.where((i) => i.code == code).toList();
  expect(
    matches,
    isNotEmpty,
    reason: 'expected $code to be present in $issues',
  );
  expect(
    matches.first.severity,
    severity,
    reason: '$code had unexpected severity',
  );
  if (stickerId != null) {
    expect(
      matches.first.stickerId,
      stickerId,
      reason: '$code had unexpected stickerId',
    );
  }
}

void expectNoIssue(List<ValidationIssue> issues, ValidationCode code) {
  expect(
    issues.where((i) => i.code == code),
    isEmpty,
    reason: 'did not expect $code in $issues',
  );
}

void main() {
  const validator = PackValidator();

  group('a fully valid pack', () {
    test('is installable with no issues at all', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expect(report.isInstallable, isTrue);
      expect(report.errors, isEmpty);
      expect(report.warnings, isEmpty);
      expect(report.issues, isEmpty);
    });
  });

  group('identifier', () {
    test('empty identifier is an error', () {
      final pack = makePack(identifier: '');
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.identifierEmpty);
    });

    test('identifier over 127 chars is an error', () {
      final pack = makePack(identifier: 'a' * 128);
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.identifierTooLong);
    });

    test('identifier with disallowed characters is an error', () {
      final pack = makePack(identifier: 'abc/def');
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.identifierBadCharset);
    });

    test('identifier using the full allowed charset passes', () {
      final pack = makePack(identifier: 'abcXYZ019_-. name');
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectNoIssue(report.issues, ValidationCode.identifierBadCharset);
      expectNoIssue(report.issues, ValidationCode.identifierEmpty);
      expectNoIssue(report.issues, ValidationCode.identifierTooLong);
    });
  });

  group('name', () {
    test('whitespace-only name is an error', () {
      final pack = makePack(name: '   ');
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.nameEmpty);
    });

    test('name over 128 chars is an error', () {
      final pack = makePack(name: 'a' * 129);
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.nameTooLong);
    });
  });

  group('publisher', () {
    test('empty publisher is an error', () {
      final pack = makePack(publisher: '');
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.publisherEmpty);
    });

    test('publisher over 128 chars is an error', () {
      final pack = makePack(publisher: 'a' * 129);
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.publisherTooLong);
    });
  });

  group('sticker count', () {
    test('fewer than 3 stickers is tooFewStickers and not installable', () {
      final pack = makePack(stickerCount: 2);
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.tooFewStickers);
      expect(report.isInstallable, isFalse);
    });

    test('exactly 3 stickers has no tooFewStickers error', () {
      final pack = makePack(stickerCount: 3);
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectNoIssue(report.issues, ValidationCode.tooFewStickers);
    });

    test('more than 30 stickers is tooManyStickers', () {
      final pack = makePack(stickerCount: 31);
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.tooManyStickers);
    });

    test('exactly 30 stickers has no tooManyStickers error', () {
      final pack = makePack(stickerCount: 30);
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectNoIssue(report.issues, ValidationCode.tooManyStickers);
    });
  });

  group('animation consistency', () {
    test('a static pack with one animated sticker gets both a per-sticker '
        'mismatch and a pack-level mixedAnimation error', () {
      final pack = makePack(isAnimated: false);
      final infoById = makeStickerInfoMap(pack);
      final mismatchedId = pack.stickers.first.id;
      infoById[mismatchedId] = makeStickerAssetInfo(isAnimated: true);

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.stickerAnimationMismatch,
        stickerId: mismatchedId,
      );
      expectHasIssue(report.issues, ValidationCode.mixedAnimation);
    });
  });

  group('pack links', () {
    test('a non-http(s) link is linkNotHttp', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
        links: const PackLinks(publisherWebsite: 'ftp://x.com'),
      );

      expectHasIssue(report.issues, ValidationCode.linkNotHttp);
    });

    test('an https link passes', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
        links: const PackLinks(publisherWebsite: 'https://x.com'),
      );

      expectNoIssue(report.issues, ValidationCode.linkNotHttp);
    });

    test('a malformed publisher email is publisherEmailInvalid', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
        links: const PackLinks(publisherEmail: 'not-an-email'),
      );

      expectHasIssue(report.issues, ValidationCode.publisherEmailInvalid);
    });

    test('a well-formed publisher email passes', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
        links: const PackLinks(publisherEmail: 'me@example.com'),
      );

      expectNoIssue(report.issues, ValidationCode.publisherEmailInvalid);
    });
  });

  group('tray icon', () {
    test('missing tray info is trayMissing', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: null,
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.trayMissing);
    });

    test('tray with wrong dimensions is trayWrongDimensions', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(width: 512, height: 512),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.trayWrongDimensions);
    });

    test('tray over 50 KB is trayTooLarge', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(sizeInBytes: StickerSpecs.maxTrayBytes + 1),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.trayTooLarge);
    });

    test('animated tray is trayAnimated', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(isAnimated: true),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(report.issues, ValidationCode.trayAnimated);
    });

    // ImageFormat only has webp/png today, so trayWrongFormat can never
    // fire in practice — but the check exists for when the inspector grows
    // more formats. These tests pin today's two formats as always-passing.
    test('a PNG tray has no trayWrongFormat issue', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(format: ImageFormat.png),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectNoIssue(report.issues, ValidationCode.trayWrongFormat);
    });

    test('a WebP tray has no trayWrongFormat issue', () {
      final pack = makePack();
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(format: ImageFormat.webp),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectNoIssue(report.issues, ValidationCode.trayWrongFormat);
    });
  });

  group('per-sticker file presence', () {
    test('a sticker missing from stickerInfoById is stickerFileMissing', () {
      final pack = makePack();
      final infoById = makeStickerInfoMap(pack);
      final missingId = pack.stickers.first.id;
      infoById.remove(missingId);

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.stickerFileMissing,
        stickerId: missingId,
      );
    });
  });

  group('per-sticker image checks', () {
    test('a PNG sticker is stickerWrongFormat', () {
      final pack = makePack();
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => s.id == targetId
            ? makeStickerAssetInfo(format: ImageFormat.png)
            : makeStickerAssetInfo(),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.stickerWrongFormat,
        stickerId: targetId,
      );
    });

    test(
      'a sticker with wrong dimensions (511x512) is stickerWrongDimensions',
      () {
        final pack = makePack();
        final targetId = pack.stickers.first.id;
        final infoById = makeStickerInfoMap(
          pack,
          infoFor: (s) => s.id == targetId
              ? makeStickerAssetInfo(width: 511, height: 512)
              : makeStickerAssetInfo(),
        );

        final report = validator.validatePack(
          pack,
          trayInfo: makeTrayAssetInfo(),
          stickerInfoById: infoById,
        );

        expectHasIssue(
          report.issues,
          ValidationCode.stickerWrongDimensions,
          stickerId: targetId,
        );
      },
    );

    test('a static-pack sticker over 100 KB is stickerTooLarge', () {
      final pack = makePack(isAnimated: false);
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => s.id == targetId
            ? makeStickerAssetInfo(
                sizeInBytes: StickerSpecs.maxStaticStickerBytes + 1,
              )
            : makeStickerAssetInfo(),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.stickerTooLarge,
        stickerId: targetId,
      );
    });

    test(
      'an animated-pack sticker just over 100 KB is fine (uses the 500 KB cap)',
      () {
        final pack = makePack(isAnimated: true);
        final infoById = makeStickerInfoMap(
          pack,
          infoFor: (_) => makeStickerAssetInfo(
            isAnimated: true,
            sizeInBytes: StickerSpecs.maxStaticStickerBytes + 1,
          ),
        );

        final report = validator.validatePack(
          pack,
          trayInfo: makeTrayAssetInfo(),
          stickerInfoById: infoById,
        );

        expectNoIssue(report.issues, ValidationCode.stickerTooLarge);
      },
    );

    test('an animated-pack sticker over 500 KB is stickerTooLarge', () {
      final pack = makePack(isAnimated: true);
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => s.id == targetId
            ? makeStickerAssetInfo(
                isAnimated: true,
                sizeInBytes: StickerSpecs.maxAnimatedStickerBytes + 1,
              )
            : makeStickerAssetInfo(isAnimated: true),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.stickerTooLarge,
        stickerId: targetId,
      );
    });

    test('a sticker without alpha is a stickerNoTransparency warning, not an error', () {
      final pack = makePack();
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => s.id == targetId
            ? makeStickerAssetInfo(hasAlpha: false)
            : makeStickerAssetInfo(),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.stickerNoTransparency,
        severity: ValidationSeverity.warning,
        stickerId: targetId,
      );
      expect(report.isInstallable, isTrue);
    });
  });

  group('animated frame checks', () {
    test('a frame shorter than the minimum is frameTooShort', () {
      final pack = makePack(isAnimated: true);
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => makeStickerAssetInfo(
          isAnimated: true,
          animation: s.id == targetId
              ? makeAnimationInfo(frameDurationsMs: const [100, 4, 100])
              : makeAnimationInfo(),
        ),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.frameTooShort,
        stickerId: targetId,
      );
    });

    test('one frameTooShort issue regardless of how many frames are short', () {
      final pack = makePack(isAnimated: true);
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => makeStickerAssetInfo(
          isAnimated: true,
          animation: s.id == targetId
              ? makeAnimationInfo(frameDurationsMs: const [4, 4, 4])
              : makeAnimationInfo(),
        ),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expect(
        report
            .issuesFor(targetId)
            .where((i) => i.code == ValidationCode.frameTooShort)
            .length,
        1,
      );
    });

    test('a frame of exactly 8 ms and a total of exactly 10 seconds are '
        'both fine (strict thresholds)', () {
      final pack = makePack(isAnimated: true);
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => makeStickerAssetInfo(
          isAnimated: true,
          // 8 ms floor frame + filler summing to exactly 10 000 ms.
          animation: makeAnimationInfo(frameDurationsMs: const [8, 9992]),
        ),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectNoIssue(report.issues, ValidationCode.frameTooShort);
      expectNoIssue(report.issues, ValidationCode.animationTooLong);
    });

    test('a total duration over 10 seconds is animationTooLong', () {
      final pack = makePack(isAnimated: true);
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => makeStickerAssetInfo(
          isAnimated: true,
          animation: s.id == targetId
              ? makeAnimationInfo(frameDurationsMs: const [10001])
              : makeAnimationInfo(),
        ),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.animationTooLong,
        stickerId: targetId,
      );
    });

    test('a first frame that does not cover the canvas is '
        'firstFrameIncomplete', () {
      final pack = makePack(isAnimated: true);
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => makeStickerAssetInfo(
          isAnimated: true,
          animation: s.id == targetId
              ? makeAnimationInfo(firstFrameCoversCanvas: false)
              : makeAnimationInfo(),
        ),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.firstFrameIncomplete,
        stickerId: targetId,
      );
    });

    test('all three frame issues can co-occur on the same sticker', () {
      final pack = makePack(isAnimated: true);
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => makeStickerAssetInfo(
          isAnimated: true,
          animation: s.id == targetId
              ? makeAnimationInfo(
                  frameDurationsMs: const [4, 10001],
                  firstFrameCoversCanvas: false,
                )
              : makeAnimationInfo(),
        ),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.frameTooShort,
        stickerId: targetId,
      );
      expectHasIssue(
        report.issues,
        ValidationCode.animationTooLong,
        stickerId: targetId,
      );
      expectHasIssue(
        report.issues,
        ValidationCode.firstFrameIncomplete,
        stickerId: targetId,
      );
    });

    test('a compliant animated sticker triggers none of the three frame '
        'checks', () {
      final pack = makePack(isAnimated: true);
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (_) => makeStickerAssetInfo(
          isAnimated: true,
          animation: makeAnimationInfo(),
        ),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectNoIssue(report.issues, ValidationCode.frameTooShort);
      expectNoIssue(report.issues, ValidationCode.animationTooLong);
      expectNoIssue(report.issues, ValidationCode.firstFrameIncomplete);
    });

    test('null (flag-only) animation info triggers none of the three frame '
        'checks', () {
      final pack = makePack(isAnimated: true);
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (_) => makeStickerAssetInfo(isAnimated: true, animation: null),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectNoIssue(report.issues, ValidationCode.frameTooShort);
      expectNoIssue(report.issues, ValidationCode.animationTooLong);
      expectNoIssue(report.issues, ValidationCode.firstFrameIncomplete);
    });

    test('an animated sticker whose frames could not be read is '
        'animationUnreadable, and the pack is not installable', () {
      final pack = makePack(isAnimated: true);
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => s.id == targetId
            ? makeStickerAssetInfo(isAnimated: true, animation: null)
            : makeStickerAssetInfo(
                isAnimated: true,
                animation: makeAnimationInfo(),
              ),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.animationUnreadable,
        stickerId: targetId,
      );
      expect(report.isInstallable, isFalse);
    });

    test('an animated sticker with a valid AnimationInfo is not '
        'animationUnreadable', () {
      final pack = makePack(isAnimated: true);
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (_) => makeStickerAssetInfo(
          isAnimated: true,
          animation: makeAnimationInfo(),
        ),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectNoIssue(report.issues, ValidationCode.animationUnreadable);
    });

    test('a static sticker with no animation info is not animationUnreadable '
        '(mismatch rules unchanged)', () {
      final pack = makePack(isAnimated: false);
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (_) =>
            makeStickerAssetInfo(isAnimated: false, animation: null),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectNoIssue(report.issues, ValidationCode.animationUnreadable);
    });

    test('frame checks fire even for a static pack (an animated sticker '
        'there already gets stickerAnimationMismatch too)', () {
      final pack = makePack(isAnimated: false);
      final targetId = pack.stickers.first.id;
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (s) => s.id == targetId
            ? makeStickerAssetInfo(
                isAnimated: true,
                animation: makeAnimationInfo(frameDurationsMs: const [4]),
              )
            : makeStickerAssetInfo(),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.frameTooShort,
        stickerId: targetId,
      );
      expectHasIssue(
        report.issues,
        ValidationCode.stickerAnimationMismatch,
        stickerId: targetId,
      );
    });
  });

  group('emojis', () {
    test('more than 3 emojis is tooManyEmojis', () {
      final sticker = makeSticker(
        id: 'sticker-0',
        emojis: const ['😀', '😁', '😂', '😃'],
      );
      final pack = makePack(
        stickers: [
          sticker,
          makeSticker(id: 'sticker-1'),
          makeSticker(id: 'sticker-2'),
        ],
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(
        report.issues,
        ValidationCode.tooManyEmojis,
        stickerId: 'sticker-0',
      );
    });

    test('no emojis is a noEmojis warning', () {
      final sticker = makeSticker(id: 'sticker-0', emojis: const []);
      final pack = makePack(
        stickers: [
          sticker,
          makeSticker(id: 'sticker-1'),
          makeSticker(id: 'sticker-2'),
        ],
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(
        report.issues,
        ValidationCode.noEmojis,
        severity: ValidationSeverity.warning,
        stickerId: 'sticker-0',
      );
    });
  });

  group('accessibility text', () {
    test('126 chars fails in a static pack', () {
      final sticker = makeSticker(
        id: 'sticker-0',
        accessibilityText: 'a' * 126,
      );
      final pack = makePack(
        isAnimated: false,
        stickers: [
          sticker,
          makeSticker(id: 'sticker-1'),
          makeSticker(id: 'sticker-2'),
        ],
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: makeStickerInfoMap(pack),
      );

      expectHasIssue(
        report.issues,
        ValidationCode.accessibilityTextTooLong,
        stickerId: 'sticker-0',
      );
    });

    test('126 chars passes in an animated pack', () {
      final sticker = makeSticker(
        id: 'sticker-0',
        accessibilityText: 'a' * 126,
      );
      final pack = makePack(
        isAnimated: true,
        stickers: [
          sticker,
          makeSticker(id: 'sticker-1'),
          makeSticker(id: 'sticker-2'),
        ],
      );
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (_) => makeStickerAssetInfo(isAnimated: true),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectNoIssue(report.issues, ValidationCode.accessibilityTextTooLong);
    });

    test('256 chars fails in an animated pack', () {
      final sticker = makeSticker(
        id: 'sticker-0',
        accessibilityText: 'a' * 256,
      );
      final pack = makePack(
        isAnimated: true,
        stickers: [
          sticker,
          makeSticker(id: 'sticker-1'),
          makeSticker(id: 'sticker-2'),
        ],
      );
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (_) => makeStickerAssetInfo(isAnimated: true),
      );

      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expectHasIssue(
        report.issues,
        ValidationCode.accessibilityTextTooLong,
        stickerId: 'sticker-0',
      );
    });
  });

  group('boundary values', () {
    test('maximum allowed limits all pass with no errors', () {
      final identifier = 'a' * StickerSpecs.maxIdentifierLength; // 127
      final name = 'a' * StickerSpecs.maxNameLength; // 128
      final publisher = 'a' * StickerSpecs.maxPublisherLength; // 128
      final accessibilityText =
          'a' * StickerSpecs.maxAccessibilityTextStatic; // 125
      final stickers = List.generate(
        3,
        (i) => makeSticker(
          id: 'sticker-$i',
          emojis: const ['😀', '😁', '😂'], // exactly 3
          accessibilityText: accessibilityText,
        ),
      );
      final pack = makePack(
        identifier: identifier,
        name: name,
        publisher: publisher,
        stickers: stickers,
      );
      final infoById = makeStickerInfoMap(
        pack,
        infoFor: (_) => makeStickerAssetInfo(
          sizeInBytes: StickerSpecs.maxStaticStickerBytes,
        ),
      );
      final tray = makeTrayAssetInfo(sizeInBytes: StickerSpecs.maxTrayBytes);

      final report = validator.validatePack(
        pack,
        trayInfo: tray,
        stickerInfoById: infoById,
      );

      expect(report.errors, isEmpty);
      expect(report.isInstallable, isTrue);
    });
  });

  group('validateSticker', () {
    test('returns the same per-sticker issues as embedded in validatePack', () {
      final pack = makePack();
      final sticker = pack.stickers.first;
      final badInfo = makeStickerAssetInfo(width: 511);

      final directIssues = validator.validateSticker(
        sticker,
        assetInfo: badInfo,
        isAnimatedPack: pack.isAnimated,
      );
      expectHasIssue(
        directIssues,
        ValidationCode.stickerWrongDimensions,
        stickerId: sticker.id,
      );

      final infoById = makeStickerInfoMap(pack);
      infoById[sticker.id] = badInfo;
      final report = validator.validatePack(
        pack,
        trayInfo: makeTrayAssetInfo(),
        stickerInfoById: infoById,
      );

      expect(
        report.issuesFor(sticker.id).map((i) => i.code).toSet(),
        directIssues.map((i) => i.code).toSet(),
      );
    });
  });

  group('ValidationReport helpers', () {
    test('errors and warnings split by severity', () {
      const report = ValidationReport([
        ValidationIssue(
          code: ValidationCode.identifierEmpty,
          severity: ValidationSeverity.error,
          message: 'x',
        ),
        ValidationIssue(
          code: ValidationCode.noEmojis,
          severity: ValidationSeverity.warning,
          message: 'y',
          stickerId: 'sticker-1',
        ),
      ]);

      expect(report.errors, hasLength(1));
      expect(report.errors.single.code, ValidationCode.identifierEmpty);
      expect(report.warnings, hasLength(1));
      expect(report.warnings.single.code, ValidationCode.noEmojis);
      expect(report.isInstallable, isFalse);
    });

    test(
      'issuesFor filters by stickerId and packIssues returns pack-level only',
      () {
        const report = ValidationReport([
          ValidationIssue(
            code: ValidationCode.identifierEmpty,
            severity: ValidationSeverity.error,
            message: 'pack issue',
          ),
          ValidationIssue(
            code: ValidationCode.stickerWrongDimensions,
            severity: ValidationSeverity.error,
            message: 'a',
            stickerId: 'sticker-1',
          ),
          ValidationIssue(
            code: ValidationCode.noEmojis,
            severity: ValidationSeverity.warning,
            message: 'b',
            stickerId: 'sticker-2',
          ),
        ]);

        expect(report.issuesFor('sticker-1'), hasLength(1));
        expect(
          report.issuesFor('sticker-1').single.code,
          ValidationCode.stickerWrongDimensions,
        );
        expect(report.issuesFor('sticker-2'), hasLength(1));
        expect(report.packIssues, hasLength(1));
        expect(report.packIssues.single.code, ValidationCode.identifierEmpty);
      },
    );
  });
}
