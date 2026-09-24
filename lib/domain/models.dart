/// Pure-Dart domain models. No Flutter, no dart:io imports here.
///
/// Spec source of truth: https://github.com/WhatsApp/stickers
library;

/// A user-created sticker pack, stored entirely on-device.
class StickerPack {
  /// UUID, unique, immutable for the pack's lifetime. Charset restricted to
  /// `a-z A-Z 0-9 _ - .` and space, < 128 chars (enforced by PackValidator).
  final String identifier;

  /// Display name shown in WhatsApp. <= 128 chars.
  final String name;

  /// Publisher shown in WhatsApp. <= 128 chars.
  final String publisher;

  /// Absolute path to the tray icon file on disk (96x96 PNG or WebP, <= 50 KB).
  final String trayImagePath;

  /// A pack is entirely animated or entirely static — never mixed.
  final bool isAnimated;

  /// Bumped on EVERY content mutation (add/edit/delete sticker, tray change).
  /// WhatsApp's only cache-refresh mechanism on Android.
  final int imageDataVersion;

  final DateTime createdAt;
  final DateTime updatedAt;

  /// 0..30 while drafting; >= 3 required to install into WhatsApp.
  final List<Sticker> stickers;

  /// Optional publisher contact. Null when unset; empty string is stored as
  /// null at the DAO boundary.
  final String? publisherEmail;

  /// Optional http(s) publisher site. Null when unset.
  final String? publisherWebsite;

  /// Optional http(s) privacy policy. Null when unset.
  final String? privacyPolicyWebsite;

  /// Optional http(s) license agreement. Null when unset.
  final String? licenseAgreementWebsite;

  /// Optional http(s) Play Store listing. Null when unset.
  final String? playStoreLink;

  /// Optional http(s) App Store listing. Null when unset.
  final String? iosAppStoreLink;

  const StickerPack({
    required this.identifier,
    required this.name,
    required this.publisher,
    required this.trayImagePath,
    required this.isAnimated,
    required this.imageDataVersion,
    required this.createdAt,
    required this.updatedAt,
    required this.stickers,
    this.publisherEmail,
    this.publisherWebsite,
    this.privacyPolicyWebsite,
    this.licenseAgreementWebsite,
    this.playStoreLink,
    this.iosAppStoreLink,
  });

  StickerPack copyWith({
    String? name,
    String? publisher,
    String? trayImagePath,
    bool? isAnimated,
    int? imageDataVersion,
    DateTime? updatedAt,
    List<Sticker>? stickers,
    String? publisherEmail,
    String? publisherWebsite,
    String? privacyPolicyWebsite,
    String? licenseAgreementWebsite,
    String? playStoreLink,
    String? iosAppStoreLink,
  }) {
    return StickerPack(
      identifier: identifier,
      name: name ?? this.name,
      publisher: publisher ?? this.publisher,
      trayImagePath: trayImagePath ?? this.trayImagePath,
      isAnimated: isAnimated ?? this.isAnimated,
      imageDataVersion: imageDataVersion ?? this.imageDataVersion,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      stickers: stickers ?? this.stickers,
      publisherEmail: publisherEmail ?? this.publisherEmail,
      publisherWebsite: publisherWebsite ?? this.publisherWebsite,
      privacyPolicyWebsite: privacyPolicyWebsite ?? this.privacyPolicyWebsite,
      licenseAgreementWebsite:
          licenseAgreementWebsite ?? this.licenseAgreementWebsite,
      playStoreLink: playStoreLink ?? this.playStoreLink,
      iosAppStoreLink: iosAppStoreLink ?? this.iosAppStoreLink,
    );
  }
}

/// A single sticker inside a pack.
class Sticker {
  final String id;

  /// Absolute path to the encoded .webp file on disk.
  final String filePath;

  /// Up to 3 emoji; drives WhatsApp sticker search. Always set at least one.
  final List<String> emojis;

  /// US-English present-tense description.
  /// <= 125 chars static / <= 255 animated.
  final String? accessibilityText;

  final int sortOrder;

  /// Serialized editor layers so the sticker stays re-editable. Opaque to the
  /// domain layer; owned by the editor feature.
  final String? projectJson;

  /// UTC instant the sticker row was last written. Stamped by the DAO on
  /// every insert/upsert (the caller's value is ignored); null only for rows
  /// created before schema v4. Sticker files are overwritten in place at a
  /// stable path, so UI image caches use this as the cache-busting version.
  final DateTime? updatedAt;

  const Sticker({
    required this.id,
    required this.filePath,
    required this.emojis,
    this.accessibilityText,
    required this.sortOrder,
    this.projectJson,
    this.updatedAt,
  });

  Sticker copyWith({
    String? filePath,
    List<String>? emojis,
    String? accessibilityText,
    int? sortOrder,
    String? projectJson,
    DateTime? updatedAt,
  }) {
    return Sticker(
      id: id,
      filePath: filePath ?? this.filePath,
      emojis: emojis ?? this.emojis,
      accessibilityText: accessibilityText ?? this.accessibilityText,
      sortOrder: sortOrder ?? this.sortOrder,
      projectJson: projectJson ?? this.projectJson,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
