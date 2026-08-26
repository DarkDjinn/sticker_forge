package com.stickerforge.sticker_forge

/**
 * FROZEN CONTRACT — mirror of lib/features/whatsapp/publish_contract.dart.
 * The Dart PackPublisher writes this layout; StickerContentProvider reads it.
 * Change both files together or neither.
 *
 * The Dart side writes under path_provider's
 * getApplicationDocumentsDirectory, which on Android resolves to
 * Context.getDir("flutter", MODE_PRIVATE) — i.e. <dataDir>/app_flutter.
 * [publishRoot] is the single Kotlin-side source of truth for that path.
 */
object PublishContract {
    const val PUBLISHED_DIR_NAME = "sticker_packs_published"
    const val MANIFEST_FILE_NAME = "packs.json"
    const val TRAY_FILE_NAME = "tray.webp"

    const val KEY_PACKS = "packs"
    const val KEY_IDENTIFIER = "identifier"
    const val KEY_NAME = "name"
    const val KEY_PUBLISHER = "publisher"
    const val KEY_TRAY_IMAGE_FILE = "tray_image_file"
    const val KEY_IMAGE_DATA_VERSION = "image_data_version"
    const val KEY_AVOID_CACHE = "avoid_cache"
    const val KEY_ANIMATED = "animated_sticker_pack"
    const val KEY_PUBLISHER_EMAIL = "publisher_email"
    const val KEY_PUBLISHER_WEBSITE = "publisher_website"
    const val KEY_PRIVACY_POLICY_WEBSITE = "privacy_policy_website"
    const val KEY_LICENSE_AGREEMENT_WEBSITE = "license_agreement_website"
    const val KEY_PLAY_STORE_LINK = "android_play_store_link"
    const val KEY_IOS_APP_DOWNLOAD_LINK = "ios_app_download_link"
    const val KEY_STICKERS = "stickers"
    const val KEY_IMAGE_FILE = "image_file"
    const val KEY_EMOJIS = "emojis"
    const val KEY_ACCESSIBILITY_TEXT = "accessibility_text"

    /** Root directory of the published snapshot. */
    fun publishRoot(context: android.content.Context): java.io.File =
        java.io.File(
            context.getDir("flutter", android.content.Context.MODE_PRIVATE),
            PUBLISHED_DIR_NAME,
        )
}
