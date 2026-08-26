package com.stickerforge.sticker_forge

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.UriMatcher
import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException

/**
 * Serves the published sticker snapshot to WhatsApp, modeled on the official
 * WhatsApp/stickers sample provider but reading dynamic packs from internal
 * storage instead of assets.
 *
 * The on-disk layout is frozen in [PublishContract] (mirrored by
 * lib/features/whatsapp/publish_contract.dart). This provider only reads it;
 * the Dart side owns every write.
 */
class StickerContentProvider : ContentProvider() {

    private lateinit var authority: String
    private lateinit var uriMatcher: UriMatcher

    @Volatile
    private var cachedSnapshot: Snapshot? = null

    override fun onCreate(): Boolean {
        val context = context ?: return false
        authority = context.packageName + AUTHORITY_SUFFIX
        uriMatcher = UriMatcher(UriMatcher.NO_MATCH).apply {
            addURI(authority, PATH_METADATA, MATCH_METADATA_ALL)
            addURI(authority, "$PATH_METADATA/*", MATCH_METADATA_SINGLE)
            addURI(authority, "$PATH_STICKERS/*", MATCH_STICKERS)
            addURI(authority, "$PATH_STICKERS_ASSET/*/*", MATCH_STICKER_ASSET)
        }
        return true
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? {
        val context = context ?: return null
        val packs = loadPacks(context)
        val cursor = when (uriMatcher.match(uri)) {
            MATCH_METADATA_ALL -> metadataCursor(packs)
            MATCH_METADATA_SINGLE -> metadataCursor(packs.filter { it.identifier == uri.lastPathSegment })
            MATCH_STICKERS -> stickerCursor(packs.firstOrNull { it.identifier == uri.lastPathSegment })
            else -> throw IllegalArgumentException("Unknown URI: $uri")
        }
        cursor.setNotificationUri(context.contentResolver, uri)
        return cursor
    }

    override fun getType(uri: Uri): String = when (uriMatcher.match(uri)) {
        MATCH_METADATA_ALL -> "vnd.android.cursor.dir/vnd.$authority.$PATH_METADATA"
        MATCH_METADATA_SINGLE -> "vnd.android.cursor.item/vnd.$authority.$PATH_METADATA"
        MATCH_STICKERS -> "vnd.android.cursor.dir/vnd.$authority.$PATH_STICKERS"
        MATCH_STICKER_ASSET -> MIME_TYPE_WEBP
        else -> throw IllegalArgumentException("Unknown URI: $uri")
    }

    override fun openAssetFile(uri: Uri, mode: String): AssetFileDescriptor? {
        val context = context ?: return null
        if (uriMatcher.match(uri) != MATCH_STICKER_ASSET) {
            throw FileNotFoundException("URI does not address a sticker asset: $uri")
        }

        val segments = uri.pathSegments
        if (segments.size != STICKER_ASSET_SEGMENT_COUNT) {
            throw FileNotFoundException("Malformed sticker asset URI: $uri")
        }
        val identifier = segments[1]
        val fileName = segments[2]
        if (!isSafePathSegment(identifier) || !isSafePathSegment(fileName)) {
            throw FileNotFoundException("Rejected unsafe sticker asset URI: $uri")
        }

        val pack = loadPacks(context).firstOrNull { it.identifier == identifier }
            ?: throw FileNotFoundException("Unknown sticker pack '$identifier'")
        if (!pack.declaresFile(fileName)) {
            throw FileNotFoundException("File '$fileName' is not part of pack '$identifier'")
        }

        val packDirectory = File(PublishContract.publishRoot(context), identifier)
        val file = resolveInsideDirectory(packDirectory, fileName)
            ?: throw FileNotFoundException("Missing sticker file '$fileName' for pack '$identifier'")

        return AssetFileDescriptor(
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY),
            0,
            AssetFileDescriptor.UNKNOWN_LENGTH,
        )
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri =
        throw UnsupportedOperationException("StickerContentProvider is read-only")

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = throw UnsupportedOperationException("StickerContentProvider is read-only")

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException("StickerContentProvider is read-only")

    private fun metadataCursor(packs: List<PublishedPack>): MatrixCursor {
        val cursor = MatrixCursor(METADATA_COLUMNS)
        for (pack in packs) {
            cursor.addRow(
                arrayOf<Any?>(
                    pack.identifier,
                    pack.name,
                    pack.publisher,
                    pack.trayImageFile,
                    pack.playStoreLink,
                    pack.iosAppDownloadLink,
                    pack.publisherEmail,
                    pack.publisherWebsite,
                    pack.privacyPolicyWebsite,
                    pack.licenseAgreementWebsite,
                    pack.imageDataVersion,
                    WHITELIST_VALUE,
                    if (pack.animated) 1 else 0,
                )
            )
        }
        return cursor
    }

    private fun stickerCursor(pack: PublishedPack?): MatrixCursor {
        val cursor = MatrixCursor(STICKER_COLUMNS)
        pack?.stickers?.forEach { sticker ->
            cursor.addRow(arrayOf(sticker.fileName, sticker.emojis, sticker.accessibilityText))
        }
        return cursor
    }

    /**
     * Returns the published packs, re-parsing the manifest only when its
     * lastModified/length stamp changed since the cached parse.
     */
    private fun loadPacks(context: Context): List<PublishedPack> {
        val manifestFile = manifestFile(context)
        val stamp = ManifestStamp(manifestFile.lastModified(), manifestFile.length())
        cachedSnapshot?.let { snapshot ->
            if (snapshot.stamp == stamp) return snapshot.packs
        }
        return reparseManifest(manifestFile, stamp)
    }

    @Synchronized
    private fun reparseManifest(manifestFile: File, stamp: ManifestStamp): List<PublishedPack> {
        cachedSnapshot?.let { snapshot ->
            if (snapshot.stamp == stamp) return snapshot.packs
        }
        val packs = parseManifest(manifestFile)
        cachedSnapshot = Snapshot(stamp, packs)
        return packs
    }

    private fun manifestFile(context: Context): File =
        File(PublishContract.publishRoot(context), PublishContract.MANIFEST_FILE_NAME)

    private companion object {
        const val AUTHORITY_SUFFIX = ".stickercontentprovider"

        const val PATH_METADATA = "metadata"
        const val PATH_STICKERS = "stickers"
        const val PATH_STICKERS_ASSET = "stickers_asset"

        const val MATCH_METADATA_ALL = 1
        const val MATCH_METADATA_SINGLE = 2
        const val MATCH_STICKERS = 3
        const val MATCH_STICKER_ASSET = 4

        const val MIME_TYPE_WEBP = "image/webp"
        const val STICKER_ASSET_SEGMENT_COUNT = 3

        /** Deprecated by WhatsApp, but older clients still read it; always "added". */
        const val WHITELIST_VALUE = 1

        val METADATA_COLUMNS = arrayOf(
            "sticker_pack_identifier",
            "sticker_pack_name",
            "sticker_pack_publisher",
            "sticker_pack_icon",
            "android_play_store_link",
            "ios_app_download_link",
            "sticker_pack_publisher_email",
            "sticker_pack_publisher_website",
            "sticker_pack_privacy_policy_website",
            "sticker_pack_license_agreement_website",
            "image_data_version",
            "whitelist",
            "animated_sticker_pack",
        )

        val STICKER_COLUMNS = arrayOf(
            "sticker_file_name",
            "sticker_emoji",
            "sticker_accessibility_text",
        )
    }
}

private data class ManifestStamp(val lastModified: Long, val length: Long)

private class Snapshot(val stamp: ManifestStamp, val packs: List<PublishedPack>)

private class PublishedSticker(
    val fileName: String,
    val emojis: String,
    val accessibilityText: String,
)

private class PublishedPack(
    val identifier: String,
    val name: String,
    val publisher: String,
    val trayImageFile: String,
    val imageDataVersion: String,
    val animated: Boolean,
    val publisherEmail: String,
    val publisherWebsite: String,
    val privacyPolicyWebsite: String,
    val licenseAgreementWebsite: String,
    val playStoreLink: String,
    val iosAppDownloadLink: String,
    val stickers: List<PublishedSticker>,
) {
    /** Only the tray image and the manifest's own stickers may be served. */
    fun declaresFile(fileName: String): Boolean =
        fileName == trayImageFile || stickers.any { it.fileName == fileName }
}

/** A corrupt or absent manifest yields no packs rather than an error. */
private fun parseManifest(manifestFile: File): List<PublishedPack> {
    if (!manifestFile.isFile) return emptyList()
    return try {
        val packsArray = JSONObject(manifestFile.readText())
            .optJSONArray(PublishContract.KEY_PACKS)
            ?: return emptyList()
        (0 until packsArray.length()).mapNotNull { index ->
            packsArray.optJSONObject(index)?.let(::parsePack)
        }
    } catch (e: JSONException) {
        emptyList()
    } catch (e: IOException) {
        emptyList()
    }
}

private fun parsePack(json: JSONObject): PublishedPack? {
    val identifier = json.optString(PublishContract.KEY_IDENTIFIER)
    if (!isSafePathSegment(identifier)) return null

    val trayImageFile = json.optString(PublishContract.KEY_TRAY_IMAGE_FILE)
        .ifBlank { PublishContract.TRAY_FILE_NAME }
    if (!isSafePathSegment(trayImageFile)) return null

    return PublishedPack(
        identifier = identifier,
        name = json.optString(PublishContract.KEY_NAME),
        publisher = json.optString(PublishContract.KEY_PUBLISHER),
        trayImageFile = trayImageFile,
        imageDataVersion = json.optString(PublishContract.KEY_IMAGE_DATA_VERSION)
            .ifBlank { ManifestDefaults.IMAGE_DATA_VERSION },
        animated = json.optBoolean(PublishContract.KEY_ANIMATED, false),
        publisherEmail = json.optString(PublishContract.KEY_PUBLISHER_EMAIL),
        publisherWebsite = json.optString(PublishContract.KEY_PUBLISHER_WEBSITE),
        privacyPolicyWebsite = json.optString(PublishContract.KEY_PRIVACY_POLICY_WEBSITE),
        licenseAgreementWebsite = json.optString(PublishContract.KEY_LICENSE_AGREEMENT_WEBSITE),
        playStoreLink = json.optString(PublishContract.KEY_PLAY_STORE_LINK),
        iosAppDownloadLink = json.optString(PublishContract.KEY_IOS_APP_DOWNLOAD_LINK),
        stickers = parseStickers(json.optJSONArray(PublishContract.KEY_STICKERS)),
    )
}

private fun parseStickers(stickersArray: JSONArray?): List<PublishedSticker> {
    if (stickersArray == null) return emptyList()
    return (0 until stickersArray.length()).mapNotNull { index ->
        val json = stickersArray.optJSONObject(index) ?: return@mapNotNull null
        val fileName = json.optString(PublishContract.KEY_IMAGE_FILE)
        if (!isSafePathSegment(fileName)) return@mapNotNull null
        PublishedSticker(
            fileName = fileName,
            emojis = joinEmojis(json.optJSONArray(PublishContract.KEY_EMOJIS)),
            accessibilityText = json.optString(PublishContract.KEY_ACCESSIBILITY_TEXT),
        )
    }
}

private fun joinEmojis(emojisArray: JSONArray?): String {
    if (emojisArray == null) return ""
    return (0 until emojisArray.length())
        .map { emojisArray.optString(it) }
        .filter { it.isNotEmpty() }
        .joinToString(ManifestDefaults.EMOJI_SEPARATOR)
}

/** Rejects anything that could escape the pack directory when used as a path segment. */
private fun isSafePathSegment(segment: String): Boolean =
    segment.isNotEmpty() &&
        !segment.contains('/') &&
        !segment.contains('\\') &&
        !segment.contains("..")

/** Resolves [fileName] under [directory], or null when it escapes or does not exist. */
private fun resolveInsideDirectory(directory: File, fileName: String): File? = try {
    val file = File(directory, fileName)
    val directoryPrefix = directory.canonicalPath + File.separator
    if (file.canonicalPath.startsWith(directoryPrefix) && file.isFile) file else null
} catch (e: IOException) {
    null
}

private object ManifestDefaults {
    const val IMAGE_DATA_VERSION = "1"
    const val EMOJI_SEPARATOR = ","
}
