/// Every numeric/charset constraint from the official WhatsApp sticker spec,
/// in one place. Source of truth:
/// https://github.com/WhatsApp/stickers/blob/main/Android/README.md
/// https://github.com/WhatsApp/stickers/blob/main/iOS/README.md
///
/// A spec change should be a one-line edit here.
library;

abstract final class StickerSpecs {
  // --- Sticker image ---
  static const int stickerSidePx = 512; // exactly 512 x 512
  static const int maxStaticStickerBytes = 100 * 1024; // <= 100 KB
  static const int maxAnimatedStickerBytes = 500 * 1024; // <= 500 KB
  static const int minAnimationFrameMs = 8; // each frame >= 8 ms
  static const int maxAnimationTotalMs = 10 * 1000; // total <= 10 s

  // --- Tray icon ---
  static const int traySidePx = 96; // exactly 96 x 96, static
  static const int maxTrayBytes = 50 * 1024; // <= 50 KB

  // --- Pack ---
  static const int minStickersToInstall = 3;
  static const int maxStickersPerPack = 30;

  /// Official guideline is 1-10 packs per app; user-created packs are not
  /// hard-blocked, but surface a soft warning past this count.
  static const int softMaxPacksPerApp = 10;

  static const int maxIdentifierLength = 127; // spec says < 128
  static const int maxNameLength = 128;
  static const int maxPublisherLength = 128;

  /// Allowed identifier charset: a-z A-Z 0-9 _ - . and space.
  static final RegExp identifierPattern = RegExp(r'^[a-zA-Z0-9_\-. ]+$');

  // --- Per-sticker metadata ---
  static const int maxEmojisPerSticker = 3;
  static const int maxAccessibilityTextStatic = 125;
  static const int maxAccessibilityTextAnimated = 255;

  /// Optional pack links must start with http:// or https://.
  static final RegExp linkPattern = RegExp(r'^https?://');

  /// Optional publisher email: one @, no spaces, a dot in the domain.
  static final RegExp emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
}
