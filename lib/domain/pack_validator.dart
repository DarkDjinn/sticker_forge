/// Pure-Dart validation of packs and stickers against the WhatsApp spec.
///
/// No dart:io and no Flutter here: callers stat/read files and hand in
/// [StickerAssetInfo] (produced by AssetInspector); the validator only reasons
/// about values. This keeps it trivially unit-testable.
library;

import 'models.dart';
import 'sticker_specs.dart';

/// Frame-level facts about an animated WebP, parsed from ANMF chunk headers
/// (no bitstream decode). Produced by AssetInspector for animated files;
/// null on [StickerAssetInfo.animation] for static files or when the ANMF
/// chunks are missing/truncated (flag-only animation info).
class AnimationInfo {
  /// Per-frame durations in ms, in ANMF order. Never empty.
  final List<int> frameDurationsMs;

  /// True when the FIRST ANMF frame sits at offset (0,0) and covers the
  /// full VP8X canvas — WhatsApp rests on frame 1 after looping, so a
  /// partial first frame looks broken (the first-frame rule).
  final bool firstFrameCoversCanvas;

  const AnimationInfo({
    required this.frameDurationsMs,
    required this.firstFrameCoversCanvas,
  });

  int get frameCount => frameDurationsMs.length;

  int get totalDurationMs => frameDurationsMs.fold(0, (sum, d) => sum + d);
}

/// Facts about an encoded image file, extracted by AssetInspector.
class StickerAssetInfo {
  final int width;
  final int height;
  final int sizeInBytes;

  /// True if the container can carry transparency (VP8X/VP8L alpha flag,
  /// or PNG color type with alpha).
  final bool hasAlpha;

  /// True for animated WebP (VP8X animation flag).
  final bool isAnimated;

  final ImageFormat format;

  /// Frame-level animation facts; null for static files (and for animated
  /// files whose frame chunks could not be parsed — validators must treat
  /// that as "no frame-level findings", not as a pass or a failure).
  final AnimationInfo? animation;

  const StickerAssetInfo({
    required this.width,
    required this.height,
    required this.sizeInBytes,
    required this.hasAlpha,
    required this.isAnimated,
    required this.format,
    this.animation,
  });
}

enum ImageFormat { webp, png }

enum ValidationSeverity { error, warning }

/// Stable machine-readable codes. UI maps these to fix-it copy; tests assert
/// on them. Never reuse or renumber.
enum ValidationCode {
  // Pack-level
  identifierEmpty,
  identifierTooLong,
  identifierBadCharset,
  nameEmpty,
  nameTooLong,
  publisherEmpty,
  publisherTooLong,
  tooFewStickers, // < 3: pack not installable yet
  tooManyStickers, // > 30
  mixedAnimation, // static pack containing animated sticker or vice versa
  linkNotHttp, // optional pack link missing http/https scheme
  publisherEmailInvalid, // optional email present but not name@host.tld
  // Tray icon
  trayMissing,
  trayWrongDimensions, // != 96x96
  trayTooLarge, // > 50 KB
  trayAnimated, // tray must be static
  trayWrongFormat, // not PNG/WebP
  // Per-sticker
  stickerFileMissing, // no asset info available for the sticker
  stickerWrongDimensions, // != 512x512
  stickerTooLarge, // > 100 KB static / > 500 KB animated
  stickerWrongFormat, // not WebP
  stickerNoTransparency, // no alpha channel present (warning)
  stickerAnimationMismatch, // sticker animated flag != pack isAnimated
  tooManyEmojis, // > 3
  noEmojis, // warning: emoji drive WhatsApp search
  accessibilityTextTooLong, // > 125 static / > 255 animated
  // Animated frame checks (Milestone 6; need StickerAssetInfo.animation)
  frameTooShort, // any frame < 8 ms
  animationTooLong, // total > 10 s
  firstFrameIncomplete, // first ANMF frame does not cover the canvas
  animationUnreadable, // animated flag set but ANMF frames could not be read
}

class ValidationIssue {
  final ValidationCode code;
  final ValidationSeverity severity;

  /// User-facing, follows the copy rules: sentence case, names the fix,
  /// no jargon. Example: "Over 100 KB — simplify the image or reduce detail".
  final String message;

  /// Null for pack-level issues; the Sticker.id for per-sticker issues.
  final String? stickerId;

  const ValidationIssue({
    required this.code,
    required this.severity,
    required this.message,
    this.stickerId,
  });
}

class ValidationReport {
  final List<ValidationIssue> issues;

  const ValidationReport(this.issues);

  List<ValidationIssue> get errors =>
      issues.where((i) => i.severity == ValidationSeverity.error).toList();

  List<ValidationIssue> get warnings =>
      issues.where((i) => i.severity == ValidationSeverity.warning).toList();

  /// True when the pack meets every hard requirement to be handed to WhatsApp.
  bool get isInstallable => errors.isEmpty;

  List<ValidationIssue> issuesFor(String stickerId) =>
      issues.where((i) => i.stickerId == stickerId).toList();

  List<ValidationIssue> get packIssues =>
      issues.where((i) => i.stickerId == null).toList();
}

/// Optional pack-level links (all may be null; validated when present).
class PackLinks {
  final String? publisherEmail;
  final String? publisherWebsite;
  final String? privacyPolicyWebsite;
  final String? licenseAgreementWebsite;
  final String? playStoreLink;
  final String? iosAppStoreLink;

  const PackLinks({
    this.publisherEmail,
    this.publisherWebsite,
    this.privacyPolicyWebsite,
    this.licenseAgreementWebsite,
    this.playStoreLink,
    this.iosAppStoreLink,
  });

  factory PackLinks.fromPack(StickerPack pack) {
    return PackLinks(
      publisherEmail: pack.publisherEmail,
      publisherWebsite: pack.publisherWebsite,
      privacyPolicyWebsite: pack.privacyPolicyWebsite,
      licenseAgreementWebsite: pack.licenseAgreementWebsite,
      playStoreLink: pack.playStoreLink,
      iosAppStoreLink: pack.iosAppStoreLink,
    );
  }
}

class PackValidator {
  const PackValidator();

  /// Validates the whole pack for installability.
  ///
  /// [trayInfo] is null when the tray file is missing/unreadable.
  /// [stickerInfoById] maps Sticker.id -> asset info; a missing entry means
  /// the sticker file is missing/unreadable ([ValidationCode.stickerFileMissing]).
  ValidationReport validatePack(
    StickerPack pack, {
    required StickerAssetInfo? trayInfo,
    required Map<String, StickerAssetInfo> stickerInfoById,
    PackLinks links = const PackLinks(),
  }) {
    final issues = <ValidationIssue>[
      ..._validateIdentifier(pack.identifier),
      ..._validateName(pack.name),
      ..._validatePublisher(pack.publisher),
      ..._validateStickerCount(pack.stickers.length),
      ..._validateAnimationConsistency(pack, stickerInfoById),
      ..._validateLinks(links),
      ..._validateTray(trayInfo),
    ];
    for (final sticker in pack.stickers) {
      issues.addAll(
        validateSticker(
          sticker,
          assetInfo: stickerInfoById[sticker.id],
          isAnimatedPack: pack.isAnimated,
        ),
      );
    }
    return ValidationReport(issues);
  }

  /// Validates a single sticker (used by the editor's export report).
  /// [isAnimatedPack] determines the size cap and accessibility-text limit.
  List<ValidationIssue> validateSticker(
    Sticker sticker, {
    required StickerAssetInfo? assetInfo,
    required bool isAnimatedPack,
  }) {
    return [
      if (assetInfo == null)
        _error(
          ValidationCode.stickerFileMissing,
          'Sticker image is missing — re-export this sticker',
          stickerId: sticker.id,
        )
      else
        ..._validateStickerAsset(
          sticker.id,
          assetInfo,
          isAnimatedPack: isAnimatedPack,
        ),
      ..._validateEmojis(sticker),
      ..._validateAccessibilityText(sticker, isAnimatedPack: isAnimatedPack),
    ];
  }

  // --- Pack-level checks ----------------------------------------------------

  List<ValidationIssue> _validateIdentifier(String identifier) {
    if (identifier.isEmpty) {
      return [
        _error(
          ValidationCode.identifierEmpty,
          'Pack identifier is empty — recreate the pack to get a new one',
        ),
      ];
    }
    return [
      if (identifier.length > StickerSpecs.maxIdentifierLength)
        _error(
          ValidationCode.identifierTooLong,
          'Pack identifier is longer than '
          '${StickerSpecs.maxIdentifierLength} characters — shorten it',
        ),
      if (!StickerSpecs.identifierPattern.hasMatch(identifier))
        _error(
          ValidationCode.identifierBadCharset,
          'Pack identifier can use only letters, numbers, spaces, '
          'and the characters _ - .',
        ),
    ];
  }

  List<ValidationIssue> _validateName(String name) => _validateRequiredText(
    name,
    maxLength: StickerSpecs.maxNameLength,
    emptyCode: ValidationCode.nameEmpty,
    tooLongCode: ValidationCode.nameTooLong,
    emptyMessage: 'Add a pack name',
    tooLongMessage:
        'Pack name is longer than ${StickerSpecs.maxNameLength} '
        'characters — shorten it',
  );

  List<ValidationIssue> _validatePublisher(String publisher) =>
      _validateRequiredText(
        publisher,
        maxLength: StickerSpecs.maxPublisherLength,
        emptyCode: ValidationCode.publisherEmpty,
        tooLongCode: ValidationCode.publisherTooLong,
        emptyMessage: 'Add a publisher name',
        tooLongMessage:
            'Publisher name is longer than '
            '${StickerSpecs.maxPublisherLength} characters — shorten it',
      );

  List<ValidationIssue> _validateRequiredText(
    String value, {
    required int maxLength,
    required ValidationCode emptyCode,
    required ValidationCode tooLongCode,
    required String emptyMessage,
    required String tooLongMessage,
  }) {
    if (value.trim().isEmpty) {
      return [_error(emptyCode, emptyMessage)];
    }
    if (value.length > maxLength) {
      return [_error(tooLongCode, tooLongMessage)];
    }
    return const [];
  }

  List<ValidationIssue> _validateStickerCount(int count) => [
    if (count < StickerSpecs.minStickersToInstall)
      _error(
        ValidationCode.tooFewStickers,
        'Add at least ${StickerSpecs.minStickersToInstall} stickers '
        'to install this pack',
      ),
    if (count > StickerSpecs.maxStickersPerPack)
      _error(
        ValidationCode.tooManyStickers,
        'A pack holds ${StickerSpecs.maxStickersPerPack} stickers at most — '
        'remove ${count - StickerSpecs.maxStickersPerPack} of them',
      ),
  ];

  /// A pack is either all animated or all static. Flags every sticker that
  /// disagrees with the pack, plus one pack-level issue when the stickers
  /// themselves disagree with each other.
  List<ValidationIssue> _validateAnimationConsistency(
    StickerPack pack,
    Map<String, StickerAssetInfo> stickerInfoById,
  ) {
    final issues = <ValidationIssue>[];
    var hasAnimated = false;
    var hasStatic = false;
    for (final sticker in pack.stickers) {
      final info = stickerInfoById[sticker.id];
      if (info == null) continue;
      if (info.isAnimated) {
        hasAnimated = true;
      } else {
        hasStatic = true;
      }
      if (info.isAnimated != pack.isAnimated) {
        issues.add(
          _error(
            ValidationCode.stickerAnimationMismatch,
            pack.isAnimated
                ? 'This pack is animated — replace this still sticker '
                      'with an animated one'
                : 'This pack is static — replace this animated sticker '
                      'with a still one',
            stickerId: sticker.id,
          ),
        );
      }
    }
    if (hasAnimated && hasStatic) {
      issues.add(
        _error(
          ValidationCode.mixedAnimation,
          'This pack mixes animated and still stickers — keep every sticker '
          'the same kind',
        ),
      );
    }
    return issues;
  }

  List<ValidationIssue> _validateLinks(PackLinks links) {
    final email = links.publisherEmail;
    final linksByLabel = <String, String?>{
      'Publisher website': links.publisherWebsite,
      'Privacy policy': links.privacyPolicyWebsite,
      'License agreement': links.licenseAgreementWebsite,
      'Play Store': links.playStoreLink,
      'App Store': links.iosAppStoreLink,
    };
    return [
      if (email != null &&
          email.isNotEmpty &&
          !StickerSpecs.emailPattern.hasMatch(email))
        _error(
          ValidationCode.publisherEmailInvalid,
          'Publisher email must look like name@example.com',
        ),
      for (final entry in linksByLabel.entries)
        if (entry.value != null &&
            entry.value!.isNotEmpty &&
            !StickerSpecs.linkPattern.hasMatch(entry.value!))
          _error(
            ValidationCode.linkNotHttp,
            '${entry.key} link must start with http:// or https://',
          ),
    ];
  }

  List<ValidationIssue> _validateTray(StickerAssetInfo? trayInfo) {
    if (trayInfo == null) {
      return [
        _error(ValidationCode.trayMissing, 'Add a tray icon for this pack'),
      ];
    }
    return [
      if (trayInfo.width != StickerSpecs.traySidePx ||
          trayInfo.height != StickerSpecs.traySidePx)
        _error(
          ValidationCode.trayWrongDimensions,
          'Tray icon must be ${StickerSpecs.traySidePx} x '
          '${StickerSpecs.traySidePx} — resize it',
        ),
      if (trayInfo.sizeInBytes > StickerSpecs.maxTrayBytes)
        _error(
          ValidationCode.trayTooLarge,
          'Tray icon is over ${_asKilobytes(StickerSpecs.maxTrayBytes)} — '
          'simplify the image or reduce detail',
        ),
      if (trayInfo.isAnimated)
        _error(
          ValidationCode.trayAnimated,
          'Tray icon must be a still image — replace the animated one',
        ),
      if (trayInfo.format != ImageFormat.png &&
          trayInfo.format != ImageFormat.webp)
        _error(
          ValidationCode.trayWrongFormat,
          'Tray icon must be a PNG or WebP image — replace it',
        ),
    ];
  }

  // --- Per-sticker checks ---------------------------------------------------

  List<ValidationIssue> _validateStickerAsset(
    String stickerId,
    StickerAssetInfo info, {
    required bool isAnimatedPack,
  }) {
    final maxBytes = isAnimatedPack
        ? StickerSpecs.maxAnimatedStickerBytes
        : StickerSpecs.maxStaticStickerBytes;
    return [
      if (info.format != ImageFormat.webp)
        _error(
          ValidationCode.stickerWrongFormat,
          'Sticker must be a WebP image — re-export it',
          stickerId: stickerId,
        ),
      if (info.width != StickerSpecs.stickerSidePx ||
          info.height != StickerSpecs.stickerSidePx)
        _error(
          ValidationCode.stickerWrongDimensions,
          'Sticker must be ${StickerSpecs.stickerSidePx} x '
          '${StickerSpecs.stickerSidePx} — resize it',
          stickerId: stickerId,
        ),
      if (info.sizeInBytes > maxBytes)
        _error(
          ValidationCode.stickerTooLarge,
          'Over ${_asKilobytes(maxBytes)} — simplify the image or '
          'reduce detail',
          stickerId: stickerId,
        ),
      if (!info.hasAlpha)
        _warning(
          ValidationCode.stickerNoTransparency,
          'Background is not transparent — erase it so the sticker blends '
          'into the chat',
          stickerId: stickerId,
        ),
      ..._validateAnimationFrames(stickerId, info),
    ];
  }

  /// Frame-level checks for animated stickers. Keys off [info.animation]
  /// being present, not the pack's animation flag — [stickerAnimationMismatch]
  /// already flags an animated sticker in a static pack, but these frame
  /// checks still apply so the fix-it list is complete. Null (flag-only)
  /// animation info on a static sticker yields no findings here; null
  /// animation info on an animated sticker means the ANMF frames could not
  /// be parsed and is reported as [ValidationCode.animationUnreadable] —
  /// WhatsApp would reject the file, so the pack must not be installable.
  List<ValidationIssue> _validateAnimationFrames(
    String stickerId,
    StickerAssetInfo info,
  ) {
    final animation = info.animation;
    if (animation == null) {
      return [
        if (info.isAnimated)
          _error(
            ValidationCode.animationUnreadable,
            "Couldn't read this animation's frames — re-export the sticker",
            stickerId: stickerId,
          ),
      ];
    }
    return [
      if (animation.frameDurationsMs.any(
        (durationMs) => durationMs < StickerSpecs.minAnimationFrameMs,
      ))
        _error(
          ValidationCode.frameTooShort,
          'A frame is shorter than ${StickerSpecs.minAnimationFrameMs} ms — '
          'slow the animation down',
          stickerId: stickerId,
        ),
      if (animation.totalDurationMs > StickerSpecs.maxAnimationTotalMs)
        _error(
          ValidationCode.animationTooLong,
          'Animation is longer than '
          '${StickerSpecs.maxAnimationTotalMs ~/ 1000} seconds — trim it',
          stickerId: stickerId,
        ),
      if (!animation.firstFrameCoversCanvas)
        _error(
          ValidationCode.firstFrameIncomplete,
          'The first frame must be the complete image — re-export this '
          'sticker',
          stickerId: stickerId,
        ),
    ];
  }

  List<ValidationIssue> _validateEmojis(Sticker sticker) => [
    if (sticker.emojis.length > StickerSpecs.maxEmojisPerSticker)
      _error(
        ValidationCode.tooManyEmojis,
        'Keep ${StickerSpecs.maxEmojisPerSticker} emoji at most — '
        'remove the rest',
        stickerId: sticker.id,
      ),
    if (sticker.emojis.isEmpty)
      _warning(
        ValidationCode.noEmojis,
        'Add an emoji so this sticker turns up in search',
        stickerId: sticker.id,
      ),
  ];

  List<ValidationIssue> _validateAccessibilityText(
    Sticker sticker, {
    required bool isAnimatedPack,
  }) {
    final text = sticker.accessibilityText;
    final maxLength = isAnimatedPack
        ? StickerSpecs.maxAccessibilityTextAnimated
        : StickerSpecs.maxAccessibilityTextStatic;
    if (text == null || text.length <= maxLength) return const [];
    return [
      _error(
        ValidationCode.accessibilityTextTooLong,
        'Description is longer than $maxLength characters — shorten it',
        stickerId: sticker.id,
      ),
    ];
  }

  // --- Issue helpers -------------------------------------------------------

  ValidationIssue _error(
    ValidationCode code,
    String message, {
    String? stickerId,
  }) => ValidationIssue(
    code: code,
    severity: ValidationSeverity.error,
    message: message,
    stickerId: stickerId,
  );

  ValidationIssue _warning(
    ValidationCode code,
    String message, {
    String? stickerId,
  }) => ValidationIssue(
    code: code,
    severity: ValidationSeverity.warning,
    message: message,
    stickerId: stickerId,
  );

  String _asKilobytes(int bytes) => '${bytes ~/ 1024} KB';
}
