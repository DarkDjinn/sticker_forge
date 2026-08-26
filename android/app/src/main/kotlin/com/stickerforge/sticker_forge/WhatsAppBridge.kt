package com.stickerforge.sticker_forge

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.content.pm.PackageManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Registers the platform channel WhatsApp app detection, whitelist queries,
 * and the ENABLE_STICKER_PACK intent round-trip.
 *
 * Contract frozen in lib/features/whatsapp/whatsapp_service.dart — keep the
 * channel name, method names, argument keys, and error codes below in sync
 * with that file.
 */
class WhatsAppBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val authority = "${activity.packageName}.stickercontentprovider"

    /** The [MethodChannel.Result] for an in-flight addStickerPack call, if any. */
    private var pendingAddResult: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                METHOD_IS_INSTALLED -> handleIsInstalled(call, result)
                METHOD_IS_PACK_WHITELISTED -> handleIsPackWhitelisted(call, result)
                METHOD_ADD_STICKER_PACK -> handleAddStickerPack(call, result)
                METHOD_NOTIFY_CONTENT_CHANGED -> handleNotifyContentChanged(result)
                else -> result.notImplemented()
            }
        }
    }

    private fun handleIsInstalled(call: MethodCall, result: MethodChannel.Result) {
        val pkg = packageForTarget(call.argument<String>(ARG_TARGET))
        if (pkg == null) {
            result.error(ERROR_BRIDGE_ERROR, "Unknown target: ${call.argument<String>(ARG_TARGET)}", null)
            return
        }
        val installed = try {
            activity.packageManager.getPackageInfo(pkg, 0)
            true
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }
        result.success(installed)
    }

    /**
     * Never throws: a null cursor, a missing row, a missing "result" column,
     * or any exception all resolve to `null` (unknown — WhatsApp too old, or
     * the query is otherwise invalid on this device).
     */
    private fun handleIsPackWhitelisted(call: MethodCall, result: MethodChannel.Result) {
        val pkg = packageForTarget(call.argument<String>(ARG_TARGET))
        val identifier = call.argument<String>(ARG_IDENTIFIER)
        if (pkg == null || identifier == null) {
            result.success(null)
            return
        }
        try {
            val uri = Uri.parse("content://$pkg.provider.sticker_whitelist_check/is_whitelisted")
                .buildUpon()
                .appendQueryParameter(QUERY_PARAM_AUTHORITY, authority)
                .appendQueryParameter(QUERY_PARAM_IDENTIFIER, identifier)
                .build()
            val cursor = activity.contentResolver.query(uri, null, null, null, null)
            if (cursor == null) {
                result.success(null)
                return
            }
            cursor.use {
                if (!it.moveToFirst()) {
                    result.success(null)
                    return
                }
                val columnIndex = it.getColumnIndex(COLUMN_RESULT)
                if (columnIndex < 0) {
                    result.success(null)
                    return
                }
                result.success(it.getInt(columnIndex) == 1)
            }
        } catch (e: Exception) {
            result.success(null)
        }
    }

    private fun handleAddStickerPack(call: MethodCall, result: MethodChannel.Result) {
        if (pendingAddResult != null) {
            result.error(ERROR_BRIDGE_ERROR, "An addStickerPack call is already in progress", null)
            return
        }
        val target = call.argument<String>(ARG_TARGET)
        val pkg = packageForTarget(target)
        if (pkg == null) {
            result.error(ERROR_BRIDGE_ERROR, "Unknown target: $target", null)
            return
        }
        val identifier = call.argument<String>(ARG_IDENTIFIER)
        val name = call.argument<String>(ARG_NAME)

        val intent = Intent(ACTION_ENABLE_STICKER_PACK).apply {
            putExtra(EXTRA_STICKER_PACK_ID, identifier)
            putExtra(EXTRA_STICKER_PACK_AUTHORITY, authority)
            putExtra(EXTRA_STICKER_PACK_NAME, name)
            setPackage(pkg)
        }

        pendingAddResult = result
        try {
            activity.startActivityForResult(intent, REQUEST_CODE_ADD_STICKER_PACK)
        } catch (e: ActivityNotFoundException) {
            pendingAddResult = null
            result.error(
                ERROR_ACTIVITY_NOT_FOUND,
                "WhatsApp can't add stickers on this device — update WhatsApp",
                null,
            )
        }
    }

    private fun handleNotifyContentChanged(result: MethodChannel.Result) {
        val uri = Uri.parse("content://$authority/metadata")
        activity.contentResolver.notifyChange(uri, null)
        result.success(null)
    }

    /** Delegate from [Activity.onActivityResult]; only acts on our own request code. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST_CODE_ADD_STICKER_PACK) return
        val result = pendingAddResult ?: return
        pendingAddResult = null

        when (resultCode) {
            Activity.RESULT_OK -> result.success(mapOf(KEY_STATUS to STATUS_ADDED))
            else -> result.success(
                mapOf(
                    KEY_STATUS to STATUS_CANCELLED,
                    KEY_MESSAGE to data?.getStringExtra(EXTRA_VALIDATION_ERROR),
                ),
            )
        }
    }

    /**
     * Fails any in-flight add request so its [MethodChannel.Result] is never
     * leaked when the hosting activity is destroyed mid-flow.
     */
    fun release() {
        pendingAddResult?.error(
            ERROR_BRIDGE_ERROR,
            "Activity was destroyed while an addStickerPack call was pending",
            null,
        )
        pendingAddResult = null
    }

    private fun packageForTarget(target: String?): String? = when (target) {
        TARGET_WHATSAPP -> PACKAGE_WHATSAPP
        TARGET_WHATSAPP_BUSINESS -> PACKAGE_WHATSAPP_BUSINESS
        else -> null
    }

    companion object {
        private const val CHANNEL_NAME = "com.stickerforge/whatsapp"

        private const val METHOD_IS_INSTALLED = "isInstalled"
        private const val METHOD_IS_PACK_WHITELISTED = "isPackWhitelisted"
        private const val METHOD_ADD_STICKER_PACK = "addStickerPack"
        private const val METHOD_NOTIFY_CONTENT_CHANGED = "notifyContentChanged"

        private const val ARG_TARGET = "target"
        private const val ARG_IDENTIFIER = "identifier"
        private const val ARG_NAME = "name"

        private const val TARGET_WHATSAPP = "whatsapp"
        private const val TARGET_WHATSAPP_BUSINESS = "whatsapp_business"
        private const val PACKAGE_WHATSAPP = "com.whatsapp"
        private const val PACKAGE_WHATSAPP_BUSINESS = "com.whatsapp.w4b"

        private const val QUERY_PARAM_AUTHORITY = "authority"
        private const val QUERY_PARAM_IDENTIFIER = "identifier"
        private const val COLUMN_RESULT = "result"

        private const val ACTION_ENABLE_STICKER_PACK = "com.whatsapp.intent.action.ENABLE_STICKER_PACK"
        private const val EXTRA_STICKER_PACK_ID = "sticker_pack_id"
        private const val EXTRA_STICKER_PACK_AUTHORITY = "sticker_pack_authority"
        private const val EXTRA_STICKER_PACK_NAME = "sticker_pack_name"
        private const val EXTRA_VALIDATION_ERROR = "validation_error"
        private const val REQUEST_CODE_ADD_STICKER_PACK = 9182

        private const val KEY_STATUS = "status"
        private const val KEY_MESSAGE = "message"
        private const val STATUS_ADDED = "added"
        private const val STATUS_CANCELLED = "cancelled"

        private const val ERROR_ACTIVITY_NOT_FOUND = "activity_not_found"
        private const val ERROR_BRIDGE_ERROR = "bridge_error"
    }
}
