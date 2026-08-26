/// Pure-Dart validation of packs and stickers against the WhatsApp spec.
///
/// No dart:io and no Flutter here: callers stat/read files and hand in
/// [StickerAssetInfo] (produced by AssetInspector); the validator only reasons
/// about values. This keeps it trivially unit-testable.
library;

import 'models.dart';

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

  const StickerAssetInfo({
    required this.width,
    required this.height,
    required this.sizeInBytes,
    required this.hasAlpha,
    required this.isAnimated,
    required this.format,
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
  // Reserved for Milestone 6 (animated frame parsing)
  frameTooShort, // any frame < 8 ms
  animationTooLong, // total > 10 s
  firstFrameIncomplete,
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
  final String? publisherWebsite;
  final String? privacyPolicyWebsite;
  final String? licenseAgreementWebsite;
  final String? playStoreLink;
  final String? iosAppStoreLink;

  const PackLinks({
    this.publisherWebsite,
    this.privacyPolicyWebsite,
    this.licenseAgreementWebsite,
    this.playStoreLink,
    this.iosAppStoreLink,
  });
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
    throw UnimplementedError('T1');
  }

  /// Validates a single sticker (used by the editor's export report).
  /// [isAnimatedPack] determines the size cap and accessibility-text limit.
  List<ValidationIssue> validateSticker(
    Sticker sticker, {
    required StickerAssetInfo? assetInfo,
    required bool isAnimatedPack,
  }) {
    throw UnimplementedError('T1');
  }
}
