/// FROZEN CONTRACT — the on-disk snapshot format the Android
/// StickerContentProvider reads. Mirrored byte-for-byte by
/// android/app/src/main/kotlin/com/stickerforge/sticker_forge/PublishContract.kt.
/// Change both files together or neither.
///
/// Layout under the app documents directory:
///   sticker_packs_published/
///     packs.json
///     `<identifier>`/tray.webp
///     `<identifier>`/`<stickerId>`.webp
///
/// packs.json shape:
/// {
///   "packs": [
///     {
///       "identifier": "...",
///       "name": "...",
///       "publisher": "...",
///       "tray_image_file": "tray.webp",
///       "image_data_version": 3,
///       "avoid_cache": false,
///       "animated_sticker_pack": false,
///       "publisher_email": "",
///       "publisher_website": "",
///       "privacy_policy_website": "",
///       "license_agreement_website": "",
///       "android_play_store_link": "",
///       "ios_app_download_link": "",
///       "stickers": [
///         {
///           "image_file": "stickerId.webp",
///           "emojis": ["😀"],
///           "accessibility_text": ""
///         }
///       ]
///     }
///   ]
/// }
library;

/// Directory (under the documents root) that holds the published snapshot.
const String publishedPacksDirName = 'sticker_packs_published';

/// Manifest file name inside [publishedPacksDirName].
const String publishedManifestFileName = 'packs.json';

/// Published tray file name inside each pack directory.
const String publishedTrayFileName = 'tray.webp';

/// JSON keys — provider-cursor-shaped, matching the official sample's names.
abstract final class PublishKeys {
  static const packs = 'packs';
  static const identifier = 'identifier';
  static const name = 'name';
  static const publisher = 'publisher';
  static const trayImageFile = 'tray_image_file';
  static const imageDataVersion = 'image_data_version';
  static const avoidCache = 'avoid_cache';
  static const animatedStickerPack = 'animated_sticker_pack';
  static const publisherEmail = 'publisher_email';
  static const publisherWebsite = 'publisher_website';
  static const privacyPolicyWebsite = 'privacy_policy_website';
  static const licenseAgreementWebsite = 'license_agreement_website';
  static const androidPlayStoreLink = 'android_play_store_link';
  static const iosAppDownloadLink = 'ios_app_download_link';
  static const stickers = 'stickers';
  static const imageFile = 'image_file';
  static const emojis = 'emojis';
  static const accessibilityText = 'accessibility_text';
}
